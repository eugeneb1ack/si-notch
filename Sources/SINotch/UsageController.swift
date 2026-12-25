import Foundation
import Combine
import AppKit
import SINotchCore

/// All mutable SQLite state is confined to the reader queue. Cancellation
/// only sets the thread-safe Progress flag, including during an archive scan.
private final class RoamReader: @unchecked Sendable {
    private let source: PiRoamSource
    private let queue: DispatchQueue
    init(filter: SessionFilter, queue: DispatchQueue) {
        self.queue = queue
        source = PiRoamSource(filter: filter)
    }
    func read(_ body: @escaping @Sendable (PiRoamSource) -> Void) {
        queue.async { [self] in body(source) }
    }
    func cancel() { source.cancel() }
}

@MainActor
final class UsageController: ObservableObject {
    @Published private(set) var sessions: [UsageSession] = []
    @Published private(set) var tasks: [UsageTask] = []
    @Published private(set) var projectionReady = false
    @Published private(set) var catchingUp = false
    @Published private(set) var error = false
    @Published var selectedID: String?
    // Persistent data stays with the worker. These summaries have the same lifetime as the visible rows.
    private(set) var taskTotals: [String: TokenCounts] = [:]
    private(set) var sessionTotals: [String: TokenCounts] = [:]
    @Published private(set) var costs = APICostIndex()
    private let worker = UsageWorker()
    private var started = false
    // Roam scans must not queue behind, or delay, durable IPC acknowledgments.
    // Only roamQueue touches the source; its identity invalidates in-flight reads.
    private let roamQueue = DispatchQueue(label: "si-notch.roam", qos: .utility)
    private var roam: RoamReader?
    private var roamFilter = SessionFilter()
    private var roamClients: Set<UUID> = []
    private var pollingRoam = false
    private var rescanRoam = false
    var onRoamUpdate: ((PiRoamUpdate) -> Void)?
    private var presentationClients: Set<UUID> = []
    private var presentationGeneration: UInt64 = 0
    init() {
        worker.onChange = { [weak self] projection, incomplete, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let projection, projection.generation == self.presentationGeneration,
                   !self.presentationClients.isEmpty {
                    self.costs = projection.costs
                    self.taskTotals = projection.taskTotals
                    self.sessionTotals = projection.sessionTotals
                    if self.sessions != projection.sessions { self.sessions = projection.sessions }
                    if self.tasks != projection.tasks { self.tasks = projection.tasks }
                    if !self.projectionReady { self.projectionReady = true }
                }
                if self.catchingUp != incomplete { self.catchingUp = incomplete }
                if self.error != error { self.error = error }
            }
        }
    }
    func start(directory: URL? = nil, roots: [(String, URL)]? = nil) {
        guard !started else { return }; started = true
        let home = FileManager.default.homeDirectoryForCurrentUser
        let env = ProcessInfo.processInfo.environment
        let codex = env["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
        let pi = env["PI_CODING_AGENT_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".pi/agent")
        let piSessions = env["PI_CODING_AGENT_SESSION_DIR"].map { URL(fileURLWithPath: $0) } ?? pi.appendingPathComponent("sessions")
        worker.start(directory: directory ?? HistoryController.defaultDirectory.deletingLastPathComponent().appendingPathComponent("Usage"),
                     roots: roots ?? [("codex", codex.appendingPathComponent("sessions")), ("codex", codex.appendingPathComponent("archived_sessions")), ("pi", piSessions)])
    }
    // The store must still acknowledge durable usage in the background.
    // Only the large in-memory presentation is scoped to visible consumers.
    func setPresentationVisible(_ visible: Bool, client: UUID, includeRoam: Bool = true) {
        let wasReadingRoam = !roamClients.isEmpty
        if visible && includeRoam { roamClients.insert(client) } else { roamClients.remove(client) }
        // Clear a closing screen's generation before retiring its Roam rows.
        // Otherwise the worker can rebuild the whole projection solely to discard it.
        defer {
            if wasReadingRoam != !roamClients.isEmpty {
                if roamClients.isEmpty { worker.setRoamSessions([]) }
                requestRoamScan(force: true)
            }
        }
        let wasVisible = !presentationClients.isEmpty
        if visible { presentationClients.insert(client) }
        else { presentationClients.remove(client) }
        let isVisible = !presentationClients.isEmpty
        guard isVisible != wasVisible else { return }
        presentationGeneration &+= 1
        if !isVisible {
            taskTotals = [:]
            sessionTotals = [:]
            costs = APICostIndex()
            if !sessions.isEmpty { sessions = [] }
            if !tasks.isEmpty { tasks = [] }
            if projectionReady { projectionReady = false }
        }
        worker.setPresentationGeneration(isVisible ? presentationGeneration : nil)
    }
    func pollRoam(enabled: Bool, filter: SessionFilter = SessionFilter()) {
        guard started else { return }
        if let previous = roam, !enabled || filter.directories != roamFilter.directories || filter.promptPrefixes != roamFilter.promptPrefixes {
            previous.cancel()
            roam = nil
            pollingRoam = false
            rescanRoam = false
            onRoamUpdate?(PiRoamUpdate(state: .disabled))
            worker.setRoamSessions([])
            if !presentationClients.isEmpty {
                presentationGeneration &+= 1
                worker.setPresentationGeneration(presentationGeneration)
            }
        }
        guard enabled else { return }
        if roam == nil {
            roamFilter = filter
            roam = RoamReader(filter: filter, queue: roamQueue)
        }
        requestRoamScan()
    }

    private func requestRoamScan(force: Bool = false) {
        guard let reader = roam else { return }
        guard !pollingRoam else { rescanRoam = rescanRoam || force; return }
        pollingRoam = true
        let includeUsage = !roamClients.isEmpty
        reader.read { [weak self] source in
            let update = source.poll(includeUsage: includeUsage)
            let rows = includeUsage && (force || update.usageChanged) ? source.sessions : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.roam === reader else { return }
                self.pollingRoam = false
                if let rows, !self.roamClients.isEmpty { self.worker.setRoamSessions(rows) }
                self.onRoamUpdate?(update)
                if self.rescanRoam { self.rescanRoam = false; self.requestRoamScan(force: true) }
            }
        }
    }
    func record(_ event: AgentEvent) { if started { worker.record(event) } }
    func commit(_ event: AgentEvent, completion: @escaping (Bool) -> Void) {
        guard started else { completion(false); return }
        worker.record(event, completion: completion)
    }
    func task(session: String, turn: String?) -> UsageTask? {
        guard let turn else { return nil }
        let id = UsageTask.key(session: session, turn: turn)
        return tasks.first { $0.memberIDs.contains(id) }
    }
    func activity(_ scope: ActivityScope) async -> UsageActivity {
        let (sources, live) = await withCheckedContinuation { continuation in
            worker.activityInputs(scope) { continuation.resume(returning: $0) }
        }
        var combined = live
        if let reader = roam, sessions.contains(where: { $0.provider == "pi-roam" && scope.sessions.contains($0.id) }) {
            let initial = live
            let merged = await withCheckedContinuation { continuation in
                reader.read { source in
                    var activity = initial
                    source.addActivity(scope, to: &activity)
                    continuation.resume(returning: activity)
                }
            }
            if roam === reader { combined = merged }
        }
        guard !Task.isCancelled else { return live }
        let snapshot = combined
        let scan = Task.detached(priority: .utility) {
            var reader = ActivityReader(scope: scope, live: snapshot)
            return (reader.read(sources), reader.replays)
        }
        let (activity, replays) = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        if !replays.isEmpty, !Task.isCancelled { worker.acceptReplays(replays) }
        return activity
    }
    func mergeTasks(_ ids: [String]) { worker.changeGroups(ids: ids) }
    func ungroup(_ id: String) { worker.changeGroups(remove: id) }
    func refresh(includeRoam: Bool = true) {
        guard started else { return }
        if includeRoam { requestRoamScan(force: true) }
        worker.refresh()
    }
    func shutdown() { started = false; roam?.cancel(); roam = nil; worker.shutdown() }
    func session(_ session: AgentSession) -> UsageSession? {
        let key = UsageSession.key(provider: session.provider, connection: session.connectionID, session: session.id)
        return sessions.first { $0.id == key }
    }
    func family(_ id: String) -> [UsageSession] {
        var ids: Set<String> = [id]
        for _ in 0..<32 {
            let children = sessions.filter { $0.parentID.map(ids.contains) == true }.map(\.id)
            let before = ids.count; ids.formUnion(children)
            if before == ids.count { break }
        }
        return sessions.filter { ids.contains($0.id) }
    }
    func total(_ rows: [UsageSession]) -> TokenCounts? {
        let counts = rows.compactMap { sessionTotals[$0.id] }
        return counts.isEmpty ? nil : counts.reduce(.zero) { $0.adding($1) }
    }
}

private final class UsageWorker {
    struct Projection {
        let generation: UInt64
        let sessions: [UsageSession]
        let tasks: [UsageTask]
        let costs: APICostIndex
        let taskTotals: [String: TokenCounts]
        let sessionTotals: [String: TokenCounts]
    }
    var onChange: ((Projection?, Bool, Bool) -> Void)?
    private let queue = DispatchQueue(label: "si-notch.usage", qos: .utility)
    private var store: UsageStore?
    private var tools = LiveToolWindow()

    func activityInputs(_ scope: ActivityScope, completion: @escaping (([ActivitySource], UsageActivity)) -> Void) {
        queue.async { [self] in
            completion((store?.activitySources(for: scope) ?? [], tools.snapshot(scope)))
        }
    }

    func acceptReplays(_ replays: [String: UsageStore.Cursor]) {
        queue.async { [self] in
            guard !stopped, let store else { return }
            store.acceptReplays(replays)
            publish()
        }
    }

    private var scheduled: DispatchWorkItem?
    private var stopped = false
    private var presentGeneration: UInt64?
    private var projectedRevision: UInt64?
    private var projectedDay: Date?
    private var initialized = false
    private var failed = false
    private var writeError = false
    private var lastStatus: (incomplete: Bool, error: Bool)?
    func start(directory: URL, roots: [(String, URL)]) {
        queue.async { [self] in
            do {
                store = try UsageStore(directory: directory, roots: roots)
                initialized = true
                publish()
                run()
            } catch {
                initialized = true
                failed = true
                publish()
            }
        }
    }
    func setRoamSessions(_ rows: [UsageSession]) {
        queue.async { [self] in
            guard !stopped, let store, !rows.isEmpty || !store.roamSessions.isEmpty else { return }
            store.roamSessions = rows
            projectedRevision = nil
            if presentGeneration != nil { publish() }
        }
    }
    func setPresentationGeneration(_ generation: UInt64?) {
        queue.async { [self] in
            guard !stopped else { return }
            presentGeneration = generation
            projectedRevision = nil
            if initialized { publish() }
        }
    }
    func record(_ event: AgentEvent, completion: ((Bool) -> Void)? = nil) {
        queue.async { [self] in
            guard let store else { DispatchQueue.main.async { completion?(false) }; return }
            tools.record(event)
            store.accept(event)
            guard let completion else { return }
            do {
                try store.flush()
                writeError = false
                // Preserve the scan cadence for large display snapshots.
                // Acknowledging a live event doesn't trigger UI rebuilds.
                DispatchQueue.main.async { completion(true) }
            } catch {
                store.restoreLastSaved()
                writeError = true
                publish()
                DispatchQueue.main.async { completion(false) }
            }
        }
    }
    func changeGroups(ids: [String]? = nil, remove: String? = nil) {
        queue.async { [self] in
            guard let store else { return }
            do {
                if let ids { try store.group(ids) }
                if let remove { try store.ungroup(remove) }
                writeError = false
                publish()
            } catch { store.restoreLastSaved(); writeError = true; publish() }
        }
    }
    func refresh() { queue.async { [self] in scheduled?.cancel(); run() } }
    private func run() {
        guard !stopped, let store else { return }
        store.scan()
        do { try store.flush(); writeError = false; publish() }
        catch { store.restoreLastSaved(); writeError = true; publish() }
        let next = DispatchWorkItem { [weak self] in self?.run() }
        scheduled = next
        queue.asyncAfter(deadline: .now() + (store.incomplete ? 2 : 15), execute: next)
    }
    func shutdown() {
        queue.sync { [self] in stopped = true; scheduled?.cancel(); try? store?.flush() }
    }
    private func publish() {
        let revision = store?.presentationRevision ?? 0
        let incomplete = store?.incomplete ?? false
        let reportedError = failed || writeError || (store?.sourceUnavailable ?? false)
        let today = presentGeneration == nil ? nil : Calendar.current.startOfDay(for: Date())
        let dataChanged = presentGeneration != nil && (projectedRevision != revision || today != projectedDay)
        guard dataChanged || lastStatus?.incomplete != incomplete || lastStatus?.error != reportedError else { return }
        lastStatus = (incomplete, reportedError)
        if dataChanged, let generation = presentGeneration {
            projectedRevision = revision
            projectedDay = today
            let rows = store?.sessions ?? []
            let tasks = TaskUsageIndex(sessions: rows, groups: store?.state.groups ?? [:]).tasks
            onChange?(Projection(generation: generation, sessions: rows, tasks: tasks,
                                 costs: APICostIndex(tasks, sources: rows),
                                 taskTotals: tasks.reduce(into: [:]) { $0[$1.id] = $1.counts },
                                 sessionTotals: rows.reduce(into: [:]) { $0[$1.id] = $1.counts }), incomplete, reportedError)
        } else {
            onChange?(nil, incomplete, reportedError)
        }
    }
}
