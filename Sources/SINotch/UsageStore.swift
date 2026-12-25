import Foundation
import Darwin
import SINotchCore

/// Utility-queue confined, incremental, private journal. File offsets and numeric
/// aggregates commit together; reopening cannot replay an already counted tail.
final class UsageStore {
    struct Cursor: Codable, Equatable {
        var inode: UInt64
        var offset: UInt64 = 0
        var parser = UsageLogParser()
        var discarding = false
    }
    struct State: Codable {
        var version = 2
        var files: [String: Cursor] = [:]
        var events: [String: UsageSession] = [:]
        var requestIDs: [String: Set<String>] = [:]
        var groups: [String: [String]]?
        var legacyFiles: [String: Cursor]?
    }
    /// Session/group subscribers need to rebuild only after the journal or titles change.
    private(set) var presentationRevision: UInt64 = 0
    // Roam already has its own durable store. This projection is never journaled.
    var roamSessions: [UsageSession] = []
    private(set) var state = State()
    private let directory: URL
    private var directories = SessionDirectoryCache()
    private var pending: ArraySlice<URL> = []
    private var discoveredProviders: [String: String] = [:]
    private var dirty = false {
        didSet { if dirty { presentationRevision &+= 1 } }
    }
    private var titles: [String: String] = [:]
    private var titleMetadata: [URL: SessionFileMetadata] = [:]
    private(set) var incomplete = false
    private(set) var sourceUnavailable = false
    private var lastDiscovery = Date.distantPast
    let roots: [(String, URL)]
    private let maxLine = 2 * 1024 * 1024
    private let maxState: Int
    private var savedState = State()
    // Only byte ranges of our last successful write. Never index an unknown
    // journal on startup or retain another full copy of the encoded journal.
    private var checkpoint: SessionFileMetadata?
    private var cursorRanges: [String: Range<Int>] = [:]

    init(directory: URL, roots: [(String, URL)], maximumBytes: Int = 128 * 1024 * 1024) throws {
        self.maxState = maximumBytes
        self.directory = directory
        self.roots = roots.map { ($0.0, $0.1.standardizedFileURL.resolvingSymlinksInPath()) }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let meta = SessionFileMetadata(directory), meta.isDirectory, meta.owner == geteuid() else { throw CocoaError(.fileReadNoPermission) }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let url = directory.appendingPathComponent("tokens.json")
        if fm.fileExists(atPath: url.path) {
            guard let meta = SessionFileMetadata(url), meta.isRegularFile, meta.owner == geteuid(), meta.size <= maxState else { throw CocoaError(.fileReadNoPermission) }
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
            guard (1...2).contains(state.version) else { throw CocoaError(.fileReadCorruptFile) }
            if state.version == 1 {
                let backup = directory.appendingPathComponent("tokens-v1-" + UUID().uuidString + ".backup")
                try fm.copyItem(at: url, to: backup)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
                // Retain the old aggregates until their primary sources have been rebuilt.
                state.legacyFiles = state.files
                state.files = [:]; state.version = 2; dirty = true
                try flush()
            }
            savedState = state
        }
    }
    var sessions: [UsageSession] {
        var values = state.events
        for row in roamSessions { values[row.id] = row }
        for cursor in (state.legacyFiles ?? [:]).values {
            guard var row = cursor.parser.session else { continue }
            row.partial = true
            values[row.id] = Self.merge(values[row.id], row)
        }
        for cursor in state.files.values {
            guard let row = cursor.parser.session else { continue }
            values[row.id] = Self.merge(values[row.id], row)
        }
        for (key, title) in titles where values[key] != nil { values[key]?.title = title }
        return values.values.sorted { $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt }
    }
    static func merge(_ existing: UsageSession?, _ row: UsageSession) -> UsageSession {
        var result = existing ?? row
        // A single source already owns these dictionaries. Only reconcile
        // their contents when there is a second source for the same session.
        if existing != nil {
            for (id, turn) in row.turns where result.turns[id] == nil || turn.counts.total > result.turns[id]!.counts.total {
                result.turns[id] = turn
            }
            if let requests = row.requests, !requests.isEmpty {
                if result.requests == nil { result.requests = [:] }
                for (id, request) in requests {
                    if let prior = result.requests?[id] {
                        if !prior.matchesMeasurement(request) { result.partial = true }
                    } else { result.requests?[id] = request }
                }
            }
            if let info = row.turnInfo, !info.isEmpty {
                if result.turnInfo == nil { result.turnInfo = [:] }
                for (id, turn) in info where result.turnInfo?[id] == nil || turn.status != .working {
                    result.turnInfo?[id] = turn
                }
            }
        }
        result.updatedAt = max(result.updatedAt, row.updatedAt); result.partial = result.partial || row.partial
        if result.title == String(result.sessionID.prefix(12)) { result.title = row.title }
        result.parentID = result.parentID ?? row.parentID; result.project = result.project ?? row.project
        result.model = row.model ?? result.model; result.connectionName = row.connectionName ?? result.connectionName
        // Rotated/duplicated files may contain disjoint requests in the same turn.
        // The union of request identities is the minimum known total, component by component.
        var sums: [String: (counts: TokenCounts, latest: Date, lastModel: String?)] = [:]
        for request in (result.requests ?? [:]).values {
            let prior = sums[request.aggregateID]
            sums[request.aggregateID] = ((prior?.counts ?? .zero).adding(request.counts),
                                         max(prior?.latest ?? request.date, request.date), request.model)
        }
        for (id, aggregate) in sums {
            let sum = aggregate.counts
            let previous = result.turns[id]
            let prior = previous?.counts ?? .zero
            let input = max(prior.input, sum.input), output = max(prior.output, sum.output)
            let counts = input == sum.input && output == sum.output ? sum : TokenCounts(input: input, output: output,
                cached: prior.cached, cacheWrite: prior.cacheWrite, reasoning: prior.reasoning)
            result.turns[id] = UsageTurn(counts: counts, date: max(previous?.date ?? .distantPast, aggregate.latest),
                                        model: previous?.model ?? aggregate.lastModel, authoritative: previous?.authoritative ?? true)
        }
        return result
    }
    func group(_ ids: [String], id: String = "group:" + UUID().uuidString) throws {
        let valid = Set(TaskUsageIndex(sessions: sessions).tasks.filter { !$0.unassigned }.map(\.id))
        let selected = Set(ids)
        guard selected.count > 1, selected.isSubset(of: valid),
              !(state.groups ?? [:]).values.contains(where: { !Set($0).isDisjoint(with: selected) }) else { throw CocoaError(.validationMissingMandatoryProperty) }
        state.groups = state.groups ?? [:]; state.groups?[id] = selected.sorted(); dirty = true
        try flush()
    }
    func ungroup(_ id: String) throws { state.groups?.removeValue(forKey: id); dirty = true; try flush() }
    func restoreLastSaved() {
        state = savedState; dirty = false; pending = []; lastDiscovery = .distantPast
        presentationRevision &+= 1
    }
    /// Keeps lifecycle metadata and request identity even after the live card ends.
    func accept(_ event: AgentEvent) {
        guard event.kind != .agentPresence else { return }
        let key = UsageSession.key(provider: event.provider, connection: event.connectionID, session: event.sessionID)
        var row = state.events[key] ?? UsageSession(sessionID: event.sessionID, provider: event.provider,
            connectionID: event.connectionID, title: event.title, date: event.timestamp)
        let old = row
        // Some hooks send the current turn as their title. Only fill an unnamed
        // session here. Explicit renames from the session index still take precedence.
        if row.title == String(row.sessionID.prefix(12)) || row.title.isEmpty || row.title == row.provider,
           let title = event.title, !title.isEmpty { row.title = String(title.prefix(160)) }
        row.project = event.projectPath ?? row.project
        row.model = event.modelName ?? row.model
        row.connectionName = event.connectionName ?? row.connectionName
        row.partial = row.partial || event.usage?.incomplete == true
        if let turn = event.turnID {
            row.turnInfo = row.turnInfo ?? [:]
            if row.turnInfo?[turn] == nil { row.turnInfo?[turn] = UsageTurnInfo(startedAt: event.timestamp) }
            if let status = event.kind.historyTerminalStatus { row.turnInfo?[turn]?.status = status }
        }
        // Native Codex/Pi logs are authoritative. Hook snapshots never add to them.
        if let usage = event.usage, let counts = TokenCounts(usage), !["codex", "pi"].contains(event.provider.lowercased()) {
            if let request = usage.requestID {
                if state.requestIDs[key]?.contains(request) != true {
                    state.requestIDs[key, default: []].insert(request)
                    let turn = event.turnID ?? request
                    row.requests = row.requests ?? [:]
                    row.requests?[request] = UsageRequest(id: request, aggregateID: turn, turnID: event.turnID,
                        counts: counts, date: usage.endedAt.map { Date(timeIntervalSince1970: $0) } ?? event.timestamp,
                        startedAt: usage.startedAt.map { Date(timeIntervalSince1970: $0) }, model: row.model, kind: usage.callKind)
                    if let ownTurn = event.turnID, let parent = usage.parentSessionID, let parentTurn = usage.parentTurnID {
                        row.parentID = UsageSession.key(provider: event.provider, connection: event.connectionID, session: parent)
                        row.turnInfo?[ownTurn]?.parentSessionKey = row.parentID
                        row.turnInfo?[ownTurn]?.parentTurnID = parentTurn
                    }
                    row.partial = row.partial || usage.incomplete == true
                    row.turns[turn] = UsageTurn(counts: (row.turns[turn]?.counts ?? .zero).adding(counts), date: event.timestamp, model: row.model)
                } else if let prior = row.requests?[request], prior.counts != counts || prior.turnID != event.turnID { row.partial = true }
            } else {
                // Cumulative snapshots replace rather than add across refreshes.
                row.turns["snapshot"] = UsageTurn(counts: counts, date: event.timestamp, model: row.model)
            }
        }
        if let child = event.subagent, let sid = child.sessionID {
            let childKey = UsageSession.key(provider: event.provider, connection: event.connectionID, session: sid)
            if let parentTurn = child.parentTurnID ?? event.turnID {
                row.turnInfo = row.turnInfo ?? [:]
                if row.turnInfo?[parentTurn] == nil { row.turnInfo?[parentTurn] = UsageTurnInfo(startedAt: event.timestamp) }
                let children = (row.turnInfo?[parentTurn]?.childSessionKeys ?? []).union([childKey])
                row.turnInfo?[parentTurn]?.childSessionKeys = children
            }
            var childRow = state.events[childKey] ?? UsageSession(sessionID: sid, provider: event.provider,
                connectionID: event.connectionID, title: child.name, date: event.timestamp)
            childRow.parentID = key; childRow.title = child.name; childRow.connectionName = event.connectionName
            if childRow != state.events[childKey] { state.events[childKey] = childRow; dirty = true }
        }
        if row != old || state.events[key] == nil { row.updatedAt = max(row.updatedAt, event.timestamp); state.events[key] = row; dirty = true }
    }
    @discardableResult
    func scan(now: Date = Date(), byteBudget: Int = 8 * 1024 * 1024, timeBudget: TimeInterval = 0.4) -> Bool {
        let started = Date()
        refreshTitles()
        if pending.isEmpty || now.timeIntervalSince(lastDiscovery) >= 60 {
            var found: [URL: Date] = [:]
            func discover(_ url: URL, _ meta: SessionFileMetadata, _ provider: String) {
                // A fully consumed file needs neither a sort nor a second stat.
                // Revalidate before reading any new, rotated or truncated file.
                let path = url.path
                if meta.owner == geteuid(), let cursor = state.files[path],
                   cursor.inode == meta.inode, cursor.offset == meta.size { return }
                found[url] = meta.modified
                discoveredProviders[path] = provider
            }
            sourceUnavailable = false
            for (provider, root) in roots {
                guard let metadata = SessionFileMetadata(root) else { continue } // optional agent not installed
                guard metadata.isDirectory, metadata.owner == geteuid() else { sourceUnavailable = true; continue }
                var folders = [root]
                for _ in 0..<(provider == "codex" ? 3 : 2) {
                    var next: [URL] = []
                    for folder in folders {
                        for child in directories.contents(of: folder) {
                            guard let meta = SessionFileMetadata(child), meta.owner == geteuid() else { continue }
                            if meta.isDirectory { next.append(child) }
                            else if meta.isRegularFile, child.pathExtension == "jsonl" { discover(child, meta, provider) }
                        }
                    }
                    folders = next
                }
                for folder in folders {
                    for child in directories.contents(of: folder) where child.pathExtension == "jsonl" {
                        if let meta = SessionFileMetadata(child), meta.isRegularFile { discover(child, meta, provider) }
                    }
                }
            }
            let known = Set(pending)
            // Sorting uses the discovery snapshot, not repeated filesystem calls
            // from inside the comparator. Validate the live file again before reading.
            let added = found.filter { !known.contains($0.key) }.sorted {
                $0.value == $1.value ? $0.key.path < $1.key.path : $0.value > $1.value
            }
            pending += added.map(\.key)
            lastDiscovery = now
        }
        var budget = max(1, byteBudget)
        var deferred: [URL] = []
        var changed = false
        while !pending.isEmpty, budget > 0, Date().timeIntervalSince(started) < timeBudget {
            let url = pending.removeFirst()
            guard let meta = SessionFileMetadata(url), meta.isRegularFile, meta.owner == geteuid(),
                  let provider = discoveredProviders[url.path] else { sourceUnavailable = true; continue }
            let checkpoint = state.files[url.path]
            var cursor = checkpoint ?? Cursor(inode: meta.inode)
            if cursor.inode != meta.inode || meta.size < cursor.offset {
                if let previous = cursor.parser.session {
                    state.events[previous.id] = Self.merge(state.events[previous.id], previous); dirty = true
                }
                cursor = Cursor(inode: meta.inode)
            }
            guard cursor.offset < meta.size else { continue }
            do {
                let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
                try handle.seek(toOffset: cursor.offset)
                // Leave incomplete trailing lines on disk, including across app restarts.
                let data = try handle.read(upToCount: min(budget, maxLine)) ?? Data()
                budget -= data.count
                var consumed = 0
                for index in data.indices where data[index] == 10 {
                    let line = data.subdata(in: consumed..<index)
                    if !cursor.discarding, !line.isEmpty,
                       !(provider == "codex" && line.count > 65_536 && CodexRecordHeader.parse(line) != nil),
                       let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                        cursor.parser.consume(row, provider: provider)
                    }
                    cursor.discarding = false
                    consumed = index + 1
                }
                if consumed == 0, data.count == maxLine {
                    if !cursor.discarding && (provider != "codex" || CodexRecordHeader.parse(data) == nil) {
                        cursor.parser.session?.partial = true
                    }
                    cursor.discarding = true; consumed = data.count
                }
                cursor.offset += UInt64(consumed)
                if let legacy = state.legacyFiles?[url.path], cursor.inode == legacy.inode, cursor.offset >= legacy.offset {
                    // Rebuilt the exact old prefix. Prefer the source over the migration fallback,
                    // including when rebuilding corrects an older parser's overcount.
                    state.legacyFiles?.removeValue(forKey: url.path); dirty = true
                }
                if consumed > 0 {
                    state.files[url.path] = cursor
                    changed = true
                    // A pure offset advance over ignored/duplicate lines is
                    // safe to replay after a crash. Keep it in memory; the
                    // next real checkpoint includes it along with all counters.
                    // Never defer parser state, inode, truncation, or line mode
                    // transitions: those affect correct incremental replay.
                    if checkpoint?.inode != cursor.inode || cursor.offset < (checkpoint?.offset ?? 0) ||
                       checkpoint?.discarding != cursor.discarding || checkpoint?.parser != cursor.parser {
                        dirty = true
                    }
                }
                if consumed > 0, cursor.offset < meta.size { deferred.append(url) }
            } catch { sourceUnavailable = true; deferred.append(url) }
        }
        pending += deferred
        incomplete = !pending.isEmpty || sourceUnavailable
        return changed
    }
    /// Only retire an old warning if a complete replay reproduces the parser state of
    /// the same checkpoint. A concurrently advanced cursor must be checked again.
    func acceptReplays(_ replays: [String: Cursor]) {
        for (path, verified) in replays {
            guard verified.parser.session?.partial == false, var current = state.files[path],
                  current.parser.session?.partial == true else { continue }
            current.parser.session?.partial = false
            // The separate session index can rename a conversation after its log was written.
            var replay = verified
            if let title = current.parser.session?.title { replay.parser.session?.title = title }
            guard current == replay else { continue }
            state.files[path] = current
            dirty = true
        }
    }

    private func refreshTitles() {
        for (provider, root) in roots where provider == "codex" && root.lastPathComponent == "sessions" {
            let index = root.deletingLastPathComponent().appendingPathComponent("session_index.jsonl")
            guard let meta = SessionFileMetadata(index), meta.isRegularFile, meta.owner == geteuid(),
                  meta.size <= 8 * 1024 * 1024, titleMetadata[index] != meta,
                  let data = try? Data(contentsOf: index) else { continue }
            var pathsBySession: [String: [String]] = [:]
            for (path, cursor) in state.files {
                if let id = cursor.parser.session?.id { pathsBySession[id, default: []].append(path) }
            }
            for line in data.split(separator: 10) {
                guard let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let sid = UsageLogParser.identifier(row["id"]),
                      let title = UsageLogParser.text(row["thread_name"], max: 160) else { continue }
                let key = UsageSession.key(provider: "codex", session: sid)
                if titles[key] != title {
                    titles[key] = title
                    presentationRevision &+= 1
                }
                // Retain known names when the native index later disappears.
                for path in pathsBySession[key] ?? [] {
                    if state.files[path]?.parser.session?.title != title { state.files[path]?.parser.session?.title = title; dirty = true }
                }
            }
            titleMetadata[index] = meta
        }
    }
    func flush() throws {
        guard dirty else { return }
        let destination = directory.appendingPathComponent("tokens.json")
        let temporary = directory.appendingPathComponent(".tokens-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: temporary)
        defer { try? handle.close() }
        let ranges = try writeJournal(to: handle, previous: destination)
        try handle.synchronize()
        guard rename(temporary.path, directory.appendingPathComponent("tokens.json").path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        let fd = open(directory.path, O_RDONLY)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw CocoaError(.fileWriteUnknown) }
        checkpoint = SessionFileMetadata(destination)
        cursorRanges = ranges
        dirty = false; savedState = state
    }

    // Preserve the v2 JSON object and atomic commit. Stream one file entry at
    // a time so peak encoding memory depends on the largest changed session.
    private func writeJournal(to handle: FileHandle, previous: URL) throws -> [String: Range<Int>] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var offset = 0
        var buffer = Data()
        func append(_ data: Data) throws {
            guard data.count <= maxState - offset else { throw CocoaError(.fileWriteOutOfSpace) }
            offset += data.count
            buffer.append(data)
            if buffer.count >= 256 * 1024 {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }

        // Reuse only intact entries committed by this process. A replaced
        // journal or failed read simply falls back to the in-memory cursor.
        let input = checkpoint != nil && checkpoint == SessionFileMetadata(previous)
            ? try? FileHandle(forReadingFrom: previous) : nil
        defer { try? input?.close() }
        var ranges: [String: Range<Int>] = [:]
        try append(Data(#"{"files":{"#.utf8))
        for (path, cursor) in state.files {
            if !ranges.isEmpty { try append(Data([44])) }
            let start = offset
            if let input, let range = cursorRanges[path], cursor == savedState.files[path],
               (try? input.seek(toOffset: UInt64(range.lowerBound))) != nil,
               let bytes = try? input.read(upToCount: range.count), bytes.count == range.count {
                try append(bytes)
            } else {
                let entry = try encoder.encode([path: cursor])
                try append(entry.dropFirst().dropLast())
            }
            ranges[path] = start..<offset
        }
        if input != nil && checkpoint != SessionFileMetadata(previous) { throw CocoaError(.fileReadCorruptFile) }
        try append(Data("}".utf8))
        func field<T: Encodable>(_ key: String, _ value: T) throws {
            try append(Data(",".utf8))
            try append(encoder.encode([key: value]).dropFirst().dropLast())
        }
        try field("version", state.version)
        try field("events", state.events)
        try field("requestIDs", state.requestIDs)
        if let groups = state.groups { try field("groups", groups) }
        if let legacy = state.legacyFiles { try field("legacyFiles", legacy) }
        try append(Data("}".utf8))
        try handle.write(contentsOf: buffer)
        return ranges
    }
}
