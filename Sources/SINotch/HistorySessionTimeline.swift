import Combine
import Foundation

/// Group identity is the existing private archive key, not a display name,
/// raw remote identifier, or a title that can change between requests.
struct HistorySessionGroup: Identifiable, Equatable {
    let id: String
    let latest: HistorySummary
    let turnCount: Int
    let partialCount: Int
    let updatedAt: Date
}

enum HistorySessionProjection {
    static func matches(_ record: HistorySummary, query: String) -> Bool {
        query.isEmpty || "\(record.title) \(record.historyTitle) \(record.project ?? "") \(record.provider)"
            .localizedCaseInsensitiveContains(query)
    }

    static func groups(_ records: [HistorySummary], matching query: String) -> [HistorySessionGroup] {
        let buckets = Dictionary(grouping: records, by: \.sessionKey)
        return buckets.compactMap { key, records -> HistorySessionGroup? in
            guard records.contains(where: { matches($0, query: query) }),
                  let latest = records.min(by: newerFirst),
                  let updatedAt = records.lazy.map(\.updatedAt).max() else { return nil }
            let known = records.compactMap(turnIdentity)
            return .init(id: key, latest: latest, turnCount: Set(known).count,
                         partialCount: records.count - known.count, updatedAt: updatedAt)
        }.sorted {
            $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt
        }
    }

    static func turns(_ records: [HistorySummary], sessionKey: String) -> [HistorySummary] {
        let scoped = records.filter { $0.sessionKey == sessionKey }
        // Stable archive UUID for each identified turn, including an old
        // Codex archive that contains differently cased copies of a UUID.
        // Do not coalesce two unidentified entries based on their text.
        var identified: [String: HistorySummary] = [:]
        var unidentified: [HistorySummary] = []
        for row in scoped {
            guard let turn = turnIdentity(row) else { unidentified.append(row); continue }
            if let previous = identified[turn], !newerFirst(previous, row) { continue }
            // In a legacy duplicate, choose the earlier retained source. A
            // fresh line appended to another copy won't replace an open row.
            identified[turn] = row
        }
        return (Array(identified.values) + unidentified).sorted(by: newerFirst)
    }

    private static func newerFirst(_ lhs: HistorySummary, _ rhs: HistorySummary) -> Bool {
        if lhs.startedAt != rhs.startedAt { return lhs.startedAt > rhs.startedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    static func turnIdentity(_ summary: HistorySummary) -> String? {
        guard let turn = summary.turnID, !turn.isEmpty else { return nil }
        return canonical(turn, provider: summary.provider)
    }

    static func canonical(_ turn: String, provider: String?) -> String {
        if provider?.lowercased() == "codex", let uuid = UUID(uuidString: turn) {
            return uuid.uuidString.lowercased()
        }
        return turn
    }
}

/// One visible selected session observes the existing summary index. It
/// holds at most one bounded archived body and does no polling or backfill.
@MainActor
final class HistorySessionTimeline: ObservableObject {
    private struct Snapshot: Equatable {
        var rows: [HistorySummary] = []
        var totalCount = 0
        var hasMore = false
        var expandedID: UUID?
        var detail: HistoryEntry?
        var loading = false
        var error = false
    }

    @Published private var snapshot = Snapshot()
    private weak var history: HistoryController?
    private var observation: AnyCancellable?
    private var key = ""
    private var query = ""
    private var limit = 3
    private var oldestKnownStart: Date?
    private var scopedProvider: String?
    private var knownTurns: Set<String> = []
    private var readGeneration = 0

    var rows: [HistorySummary] { snapshot.rows }
    var totalCount: Int { snapshot.totalCount }
    var expandedID: UUID? { snapshot.expandedID }
    var detail: HistoryEntry? { snapshot.detail }
    var loading: Bool { snapshot.loading }
    var error: Bool { snapshot.error }
    var available: Bool { history != nil }
    var hasMore: Bool { snapshot.hasMore }

    func activate(_ history: HistoryController, sessionKey: String, matching query: String = "") {
        if self.history === history, key == sessionKey, self.query == query { return }
        deactivate()
        guard !sessionKey.isEmpty else { return }
        self.history = history
        key = sessionKey
        self.query = query
        observation = history.$records.sink { [weak self] records in self?.refresh(records) }
    }

    func deactivate() {
        observation?.cancel(); observation = nil
        history = nil
        key = ""; query = ""; limit = 3
        oldestKnownStart = nil; scopedProvider = nil; knownTurns.removeAll()
        readGeneration &+= 1
        if snapshot != Snapshot() { snapshot = Snapshot() }
    }

    func showMore() {
        guard hasMore, let history else { return }
        limit = min(totalCount, limit + 12)
        refresh(history.records)
    }

    /// Metadata only, including turns outside the current page and query.
    func containsTurn(_ turnID: String) -> Bool {
        knownTurns.contains(HistorySessionProjection.canonical(turnID, provider: scopedProvider))
    }

    /// The earliest retained turn is not necessarily the first turn ever.
    /// A continuation needs a distinct retained identified turn before it.
    func isContinuation(_ summary: HistorySummary) -> Bool {
        summary.sessionKey == key && summary.turnID != nil
            && oldestKnownStart.map { summary.startedAt > $0 } == true
    }

    func toggle(_ id: UUID) {
        guard let history, rows.contains(where: { $0.id == id }) else { return }
        var next = snapshot
        next.expandedID = next.expandedID == id ? nil : id
        next.detail = nil; next.loading = next.expandedID != nil; next.error = false
        readGeneration &+= 1
        snapshot = next
        if next.expandedID == nil { refresh(history.records) }
        else { read(id) }
    }

    private func refresh(_ records: [HistorySummary]) {
        let known = HistorySessionProjection.turns(records, sessionKey: key)
        let previousOldest = oldestKnownStart
        oldestKnownStart = known.last(where: { $0.turnID != nil })?.startedAt
        scopedProvider = known.first?.provider
        let observedTurns = Set(known.compactMap(HistorySessionProjection.turnIdentity))
        let knownTurnsChanged = observedTurns != knownTurns
        if knownTurnsChanged { knownTurns = observedTurns }
        let matches = query.isEmpty ? known : known.filter { HistorySessionProjection.matches($0, query: query) }
        var next = snapshot
        next.totalCount = matches.count
        next.hasMore = matches.count > limit
        next.rows = Array(matches.prefix(limit))
        let open = matches.first { $0.id == next.expandedID }
        if let open, !next.rows.contains(where: { $0.id == open.id }) {
            // Do not collapse #3 under someone who is reading it when a
            // fresh question enters at #1. Keep at most one extra row.
            next.rows.append(open)
        }
        let shouldRead = open.map { summary in
            snapshot.rows.first { $0.id == summary.id } != summary
        } ?? false
        if open == nil, next.expandedID != nil {
            next.expandedID = nil; next.detail = nil; next.loading = false; next.error = false
            readGeneration &+= 1
        }
        if next != snapshot || previousOldest != oldestKnownStart || knownTurnsChanged { snapshot = next }
        if shouldRead, let open { read(open.id) }
    }

    private func read(_ id: UUID) {
        guard let history else { return }
        readGeneration &+= 1
        let generation = readGeneration, key = key
        history.readSessionTurn(id, sessionKey: key) { [weak self] entry, error in
            guard let self, self.readGeneration == generation, self.key == key,
                  self.expandedID == id else { return }
            var next = self.snapshot
            next.detail = entry
            next.loading = false
            next.error = error
            if next != self.snapshot { self.snapshot = next }
        }
    }
}
