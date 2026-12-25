import Foundation
import SINotchCore

struct PiRoamConversation: Equatable {
    enum Run: String { case busy, idle, failed, stopped }
    let number: Int64
    let name: String
    let subagent: Bool
    let archived: Bool
    let run: Run
    let activity: Date?
    let started: Date?
    let step: String?
    let tool: String?
    let model: String?
    let thinking: String?
    let folder: String?
}

struct PiRoamWorkspace: Equatable {
    let id: String
    let directory: URL
    let title: String
    let created: Date
    let answered: Date?
    let archived: Bool
    let main: Int64
    var conversations: [Int64: PiRoamConversation] = [:]
    struct Request: Equatable {
        let id: String
        let expires: Date
        let approval: Bool
    }
    var request: Request?

    func sessionID(_ number: Int64) -> String { "\(id):\(number)" }
    var root: PiRoamConversation? { conversations[main] }
    var busy: Bool { conversations.values.contains { !$0.archived && $0.run == .busy } }

    func isBlocked(by filter: SessionFilter) -> Bool {
        guard !filter.directories.isEmpty || !filter.promptPrefixes.isEmpty else { return false }
        // Child activity contributes to the parent's card and usage totals. Do
        // not expose a partial family when a child is in a blocked location.
        return filter.hides(path: root?.folder, firstPrompt: title) || conversations.values.contains {
            $0.number != main && filter.hides(path: $0.folder, firstPrompt: $0.name)
        }
    }

    static func load(_ db: PiRoamDatabase, profile: URL, now: Date) throws -> [String: Self] {
        // "pending" also includes sleeps and scheduled background work. Only
        // the per-conversation run describes a generation or a tool in flight.
        let sql = """
            SELECT a.session, a.createdAt, a.main, a.answeredAt, substr(w.name,1,120), w.archived,
                   c.conversation, c.subagent, c.archived, substr(c.name,1,120), c.lastActivityAt,
                   json_extract(c.run,'$.kind'), json_extract(c.run,'$.work.startedAt'),
                   json_extract(c.run,'$.work.step.names[0]'), json_extract(c.model,'$.model'),
                   json_extract(c.model,'$.thinking'), json_extract(c.location,'$.folder'),
                   json_extract(c.run,'$.work.step.kind')
            FROM "pi.sessions.store:pi.sessions.agents" a
            JOIN "pi.things.store:pi.things.workspaces" w ON w.workspace=a.session
            JOIN "pi.sessions.store:pi.sessions.conversations" c ON c.agentThing=a.agentThing
            WHERE w.kind='pi.sessions.session'
            """
        var result: [String: Self] = [:]
        try db.read(sql) { row in
            guard let uuid = row.text(0), UUID(uuidString: uuid) != nil,
                  let created = row.date(1), let main = row.text(2).flatMap(Int64.init), main > 0,
                  let number = row.text(6).flatMap(Int64.init), number > 0,
                  let run = row.text(11).flatMap(PiRoamConversation.Run.init) else { return }
            let id = "pi-roam:\(profile.lastPathComponent):\(uuid)"
            if result[id] == nil {
                result[id] = Self(id: id, directory: profile.appendingPathComponent("workers/\(uuid)"),
                    title: SessionSnippet.text(row.text(4, max: 512), limit: 120) ?? "Pi Roam",
                    created: created, answered: row.date(3),
                    archived: row.number(5) != 0, main: main)
            }
            let path = row.text(16, max: 4096).flatMap { path in
                path.hasPrefix("/") && !path.hasSuffix("/Pi/scratch/\(uuid)") ? path : nil
            }
            result[id]?.conversations[number] = PiRoamConversation(
                number: number, name: SessionSnippet.text(row.text(9, max: 512), limit: 120) ?? "Pi Roam · \(number)",
                subagent: row.number(7) == 1, archived: row.number(8) != 0,
                run: run, activity: row.date(10), started: row.date(12),
                step: UsageActivity.label(row.text(17)), tool: UsageActivity.label(row.text(13)),
                model: row.text(14), thinking: row.text(15, max: 128), folder: path)
        }
        // Requests are optional in older stores. Only signal the local owner's
        // unanswered inbox. Never read forms, answers, permission data or tokens.
        let inbox = """
            SELECT r.session, r.request, r.expiresAt, r.type
            FROM "pi.things.store:pi.things.requests" r
            JOIN "pi.things.store:pi.things.request-addressees" d ON d.request=r.request
            JOIN "pi.things.store:pi.things.owner" o ON o.person=d.person
            WHERE r.closedAt=0 AND r.expiresAt>? AND r.attentionAt=r.session
              AND d.eligible=1 AND d.closed=0 AND d.respondedAt IS NULL
              AND (d.reply IS NULL OR d.reply='null') AND (r.outcome IS NULL OR r.outcome='null')
            ORDER BY r.expiresAt, r.request
            """
        try? db.read(inbox, after: Int64(now.timeIntervalSince1970 * 1000)) { row in
            guard let session = row.text(0), let request = row.text(1), UUID(uuidString: request) != nil,
                  let expires = row.date(2) else { return }
            let key = "pi-roam:\(profile.lastPathComponent):\(session)"
            guard result[key]?.request == nil else { return }
            result[key]?.request = Request(id: request, expires: expires,
                approval: ["pi.things.elevation", "pi.things.role"].contains(row.text(3) ?? ""))
        }
        return result
    }
}

/// A live display hint, never a transcript entry or an actionable request.
struct PiRoamWork: Equatable {
    let task: String?
    let step: String?
    let lastTool: String?
    let child: String?

    var actionKey: String {
        switch step {
        case "thinking": return "roam.generating"
        case "compacting": return "roam.compacting"
        case "tools": return "roam.tools"
        default: return child == nil ? "roam.processing" : "roam.delegating"
        }
    }
}

struct PiRoamUpdate {
    enum State { case disabled, missing, ready, unavailable }
    var state: State = .missing
    var events: [AgentEvent] = []
    var work: [String: PiRoamWork] = [:]
    var childReplies: [String: [String: String]] = [:]
    var requestDeadlines: [String: Date] = [:]
    var dismissed: [String] = []
    var bootstrap = false
    var usageChanged = false
}

/// Confined to a dedicated utility queue. Older workers are only opened while the
/// usage UI is visible. Live changes come from the server's small catalog.
final class PiRoamSource {
    static let bundleID = "com.earendil.pi-roam"
    private let root: URL
    private var servers: [URL: PiRoamDatabase] = [:]
    private var workspaces: [String: PiRoamWorkspace] = [:]
    private var workers: [String: PiRoamUsage] = [:]
    private let filter: SessionFilter
    private let cancellation = Progress(totalUnitCount: 1)
    private struct CompletionGrace {
        let started: Date?
        let ended: Date
        let until: Date
    }
    private var grace: [String: CompletionGrace] = [:]
    private var suppressed: Set<String> = []
    private var blocked: Set<String> = []
    private var initialized = false
    private var nextExpiry: Date?
    private var incompleteCatalog = false
    private var lastRead: [URL: Date] = [:]

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Pi/pis"),
         filter: SessionFilter = SessionFilter()) {
        self.filter = filter
        self.root = root
    }

    func cancel() { cancellation.cancel() }

    var sessions: [UsageSession] {
        workers.lazy.filter { !self.blocked.contains($0.key) }
            .flatMap { $0.value.sessions.values }.sorted { $0.id < $1.id }
    }

    func addActivity(_ scope: ActivityScope, to activity: inout UsageActivity) {
        for (id, worker) in workers where !blocked.contains(id) { worker.addActivity(scope, to: &activity) }
    }

    func poll(includeUsage: Bool, now: Date = Date()) -> PiRoamUpdate {
        let pollStartedAt = Date()
        var update = PiRoamUpdate(bootstrap: !initialized)
        guard !cancellation.isCancelled else { return update }
        let previous = workspaces
        let catalogChanged: Bool
        do {
            catalogChanged = try refreshServers(now: now)
            if incompleteCatalog { update.state = .unavailable }
            else if !servers.isEmpty { update.state = .ready }
            initialized = true
        } catch {
            update.state = .unavailable
            // A transient WAL rotation must not manufacture a completion.
            // Retire an unconfirmed card if the store stays inaccessible.
            for (id, cached) in workspaces where cached.busy || cached.request != nil {
                let profile = cached.directory.deletingLastPathComponent().deletingLastPathComponent()
                if (cached.request?.expires ?? .distantFuture) <= now || now.timeIntervalSince(lastRead[profile] ?? .distantPast) >= 45 {
                    update.dismissed.append(cached.sessionID(cached.main))
                    workspaces[id] = nil
                    workers[id] = nil
                    blocked.remove(id)
                    suppressed.remove(id)
                    grace[id] = nil
                    servers.removeAll()
                    update.usageChanged = true
                }
            }
            return update
        }

        if catalogChanged {
            for (id, old) in previous where workspaces[id]?.archived != false || workspaces[id]?.main != old.main {
                if !old.archived { update.dismissed.append(old.sessionID(old.main)) }
                grace[id] = nil
                suppressed.remove(id)
                if workspaces[id] == nil || workspaces[id]?.main != old.main { blocked.remove(id) }
            }
            for id in workers.keys where workspaces[id] == nil {
                workers[id] = nil
                update.usageChanged = true
            }
        }
        // Between catalog writes only tracked workers can change a live card.
        // Snapshot their keys so a poll can also release newly idle workers.
        let candidates = catalogChanged || includeUsage ? Array(workspaces.keys) : Array(workers.keys)
        for id in candidates {
            guard !cancellation.isCancelled else { break }
            guard let workspace = workspaces[id] else { continue }
            let old = previous[id]
            if workspace.isBlocked(by: filter) {
                if blocked.insert(id).inserted, let old, !old.archived { update.dismissed.append(old.sessionID(old.main)) }
                if workers.removeValue(forKey: id) != nil { update.usageChanged = true }
                grace[id] = nil
                continue
            }
            if workspace.busy && workspace.request == nil {
                let latest = workspace.conversations.values.lazy.filter { $0.run == .busy && !$0.archived }
                    .map { max($0.activity ?? .distantPast, $0.started ?? workspace.created) }.max() ?? workspace.created
                if now.timeIntervalSince(latest) > 86400, suppressed.contains(id) || old?.busy != true {
                    suppressed.insert(id)
                } else { suppressed.remove(id) }
            } else if workspace.request != nil { suppressed.remove(id) }
            let previousReplies = workers[id]?.replies ?? [:]
            let previousTurn = workers[id]?.turns[workspace.main]
            let previousTool = workers[id]?.lastTool(for: workspace.main)
            let previousTask = workers[id]?.currentTask(for: workspace.main)
            let freshAnswer = workspace.answered.map { $0 > (old?.answered ?? .distantPast) && now.timeIntervalSince($0) < 60 } ?? false
            // Match the quiet ten-minute restore window of the local Pi observer.
            let restoreAnswer = update.bootstrap && !workspace.busy && workspace.request == nil && workspace.root?.run == .idle &&
                workspace.answered.map { (0...600).contains(now.timeIntervalSince($0)) } == true
            let newFailure = workspace.root?.run == .failed && (old?.root?.run != .failed || old?.root?.activity != workspace.root?.activity)
            let freshFailure = newFailure && now.timeIntervalSince(workspace.root?.activity ?? workspace.created) < 60
            // The catalog and the final worker entry commit independently. Recheck
            // only recent completions; never restore an unrelated older reply.
            if workspace.busy || workspace.request != nil || workspace.archived || workspace.root?.run != .idle || suppressed.contains(id) {
                grace[id] = nil
            } else if !update.bootstrap && (freshAnswer || old?.busy == true) {
                // Idle snapshots omit work.startedAt. Carry the original boundary
                // across every retry, including a later answeredAt-only update.
                let started = workspace.root?.started ?? old?.root?.started ?? grace[id]?.started
                let ended = freshAnswer ? workspace.answered ?? now : now
                grace[id] = CompletionGrace(started: started, ended: ended, until: now.addingTimeInterval(10))
            } else if let deadline = grace[id]?.until, deadline <= now { grace[id] = nil }
            let live = !workspace.archived && !suppressed.contains(id) && (workspace.busy || old?.busy == true || workspace.request != nil ||
                old?.request != nil || grace[id] != nil || restoreAnswer || (!update.bootstrap && (freshAnswer || freshFailure)))
            if !workspace.busy { suppressed.remove(id) }
            guard includeUsage || live else {
                if workers.removeValue(forKey: id) != nil { update.usageChanged = true }
                continue
            }
            var worker = workers.removeValue(forKey: id) ?? PiRoamUsage()
            var hidden: Bool
            do {
                let changed = try worker.refresh(workspace)
                hidden = worker.isBlocked(by: filter)
                let started = workspace.root?.started ?? old?.root?.started ?? grace[id]?.started
                try worker.refreshReplies(live: live && !hidden, started: started)
                if changed && !hidden { update.usageChanged = true }
            } catch {
                // A worker can rotate independently of the catalog. Never pair
                // the new run with the old turn, task, tool or reply on failure.
                update.state = .unavailable
                if !worker.sessions.isEmpty { update.usageChanged = true }
                worker = PiRoamUsage()
                hidden = !filter.promptPrefixes.isEmpty
            }
            workers[id] = worker
            if hidden {
                if blocked.insert(id).inserted {
                    if let old, !old.archived { update.dismissed.append(old.sessionID(old.main)) }
                    update.usageChanged = true
                }
                continue
            }
            let unblocked = blocked.remove(id) != nil
            if unblocked { update.usageChanged = true }
            guard live, let root = workspace.root else { continue }
            let turn = worker.turns[root.number]
            if let window = grace[id], let turn, let input = worker.sessions[root.number]?.turnInfo?[turn]?.startedAt,
               input > window.ended {
                // The worker has moved on before the catalog. Its new input
                // cannot be the answer to the turn we were waiting for.
                grace[id] = nil
                continue
            }
            let replies = worker.replies
            if restoreAnswer && replies[root.number] == nil {
                if !includeUsage { workers[id] = nil }
                continue
            }
            let lastTool = worker.lastTool(for: root.number)
            let task = worker.currentTask(for: root.number)
            guard unblocked || old != workspace || replies != previousReplies || turn != previousTurn ||
                  lastTool != previousTool || task != previousTask else { continue }
            if !workspace.busy, workspace.request == nil,
               root.run == .stopped || (old?.request != nil && !freshAnswer && root.run == .idle) {
                if old?.busy == true || old?.request != nil { update.dismissed.append(workspace.sessionID(root.number)) }
                continue
            }
            let session = workspace.sessionID(root.number)
            let children = workspace.conversations.values.filter(\.subagent)
            if workspace.busy && workspace.request == nil {
                let child = children.filter { !$0.archived && $0.run == .busy }.min { $0.number < $1.number }
                update.work[session] = PiRoamWork(task: task, step: root.run == .busy ? root.step : nil,
                    lastTool: lastTool, child: child?.name)
            }
            let kind: AgentEventKind
            if let request = workspace.request {
                kind = request.approval ? .approvalRequested : .waiting
                update.requestDeadlines[request.id] = pollStartedAt.addingTimeInterval(request.expires.timeIntervalSince(now))
            } else if workspace.busy { kind = .working }
            else { kind = root.run == .failed ? .failed : .completed }
            let counts = worker.sessions[root.number]?.counts
            // An empty snapshot clears the previous turn in SessionStore.
            let message = replies[root.number] ?? ""
            let event = AgentEvent(sessionID: session, provider: "pi-roam", kind: kind,
                timestamp: restoreAnswer ? workspace.answered ?? now : now,
                id: "pi-roam:\(UUID().uuidString)", title: workspace.title, projectPath: root.folder,
                message: message, toolName: root.run == .busy ? root.tool : nil,
                usage: counts.map { AgentUsage(inputTokens: $0.input, outputTokens: $0.output,
                    cachedInputTokens: $0.cached, cacheWriteInputTokens: $0.cacheWrite, reasoningOutputTokens: $0.reasoning) },
                terminalBundleID: Self.bundleID, modelName: root.model, reasoningEffort: root.thinking, turnID: turn,
                attentionRequestID: workspace.request?.id)
            var childReplies: [String: String] = [:]
            for child in children {
                let prior = old?.conversations[child.number]
                let reply = replies[child.number]
                childReplies[String(child.number)] = reply
                let changed = child.run != prior?.run || child.archived != prior?.archived || child.name != prior?.name
                guard (changed && (child.run == .busy || prior?.run == .busy)) ||
                      (reply != nil && reply != previousReplies[child.number]) else { continue }
                let status: AgentStatus = child.archived || child.run == .stopped ? .ended :
                    child.run == .busy ? .working : child.run == .failed ? .failed : .completed
                var childEvent = event
                childEvent.message = nil
                childEvent.id = "pi-roam:\(UUID().uuidString)"
                childEvent.kind = status == .working ? .subagentStarted : .subagentEnded
                childEvent.attentionRequestID = nil
                childEvent.subagent = AgentSubagent(id: String(child.number), name: child.name, status: status,
                    sessionID: workspace.sessionID(child.number), parentTurnID: turn)
                update.events.append(childEvent)
            }
            update.childReplies[session] = childReplies
            update.events.append(event)
        }
        return update
    }

    private func refreshServers(now: Date) throws -> Bool {
        guard PiRoamDatabase.directory(root) else {
            let changed = !workspaces.isEmpty
            workspaces.removeAll()
            servers.removeAll()
            lastRead.removeAll()
            incompleteCatalog = false
            nextExpiry = nil
            return changed
        }
        let profiles = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        var next: [URL: PiRoamDatabase] = [:]
        var failed: Set<URL> = []
        for profile in profiles where profile.lastPathComponent.range(of: "^[A-Za-z0-9_-][A-Za-z0-9_.-]{0,63}$", options: .regularExpression) != nil {
            guard PiRoamDatabase.directory(profile) else { continue }
            let directory = profile.appendingPathComponent("server")
            guard PiRoamDatabase.directory(directory), SessionFileMetadata(directory.appendingPathComponent("store.sqlite")) != nil else { continue }
            guard let db = PiRoamDatabase(directory: directory) else { failed.insert(profile); continue }
            next[profile] = db
        }
        guard next != servers || incompleteCatalog || !failed.isEmpty || nextExpiry.map({ $0 <= now }) == true else {
            for profile in next.keys { lastRead[profile] = now }
            return false
        }
        var result: [String: PiRoamWorkspace] = [:]
        for (profile, database) in next {
            do {
                result.merge(try PiRoamWorkspace.load(database, profile: profile, now: now)) { _, fresh in fresh }
                lastRead[profile] = now
            } catch { failed.insert(profile) }
        }
        // One incompatible profile must not hide all the other profiles. Keep
        // its live cards briefly during WAL rotation, never past a request expiry.
        incompleteCatalog = !failed.isEmpty
        lastRead = lastRead.filter { next[$0.key] != nil || failed.contains($0.key) }
        for profile in failed {
            guard let observed = lastRead[profile], now.timeIntervalSince(observed) < 45 else { continue }
            let prefix = "pi-roam:\(profile.lastPathComponent):"
            for (id, cached) in workspaces where id.hasPrefix(prefix) && (cached.request?.expires ?? .distantFuture) > now {
                result[id] = cached
            }
        }
        servers = next
        workspaces = result
        nextExpiry = result.values.compactMap { $0.request?.expires }.min()
        return true
    }
}
