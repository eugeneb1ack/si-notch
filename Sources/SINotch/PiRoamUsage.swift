import Foundation
import SINotchCore

/// Durable entry IDs are allocated across all conversations of one worker.
/// Keep the cursor in memory only. Roam remains the source of saved usage.
struct PiRoamUsage {
    private var database: PiRoamDatabase?
    private var lastID: Int64 = 0
    private var unmapped: Set<Int64> = []
    private var workspace: PiRoamWorkspace?
    private(set) var sessions: [Int64: UsageSession] = [:]
    private(set) var turns: [Int64: String] = [:]
    private var parentTurns: [Int64: String] = [:]
    private var tools: [Int64: String] = [:]
    private var outcomes: [Int64: AgentStatus] = [:]
    private var firstPersonInput: Int64?
    private var personInput: Int64?
    private var checkedPrefixes: [String] = []
    private var blockedInputs: [Int64: Bool] = [:]
    private var task: (entry: Int64, text: String?)?
    private var latestText: [Int64: (entry: Int64, date: Date)] = [:]
    private var previewIDs: [Int64: Int64] = [:]
    private(set) var replies: [Int64: String] = [:]
    private struct Activity {
        let number: Int64
        let turn: String?
        let tool: String?
    }
    private var activity: [Activity] = []

    // Project only counters, identifiers, labels and timestamps. Do not select
    // messages, tool arguments, outputs, hidden reasoning or error details.
    private static let entries = """
        SELECT id, conversation_id, json_extract(record,'$.model[0].role'),
               json_extract(record,'$.model[0].timestamp'), json_extract(record,'$.data.author.conversation'),
               json_extract(record,'$.model[0].usage'), json_extract(record,'$.model[0].model'),
               json_extract(record,'$.model[0].stopReason'), json_extract(record,'$.model[0].toolName'),
               CASE WHEN json_extract(record,'$.model[0].role')='toolResult' THEN
                 (SELECT json_group_array(json_extract(value,'$.name'))
                  FROM json_each(record,'$.model[0].details.calls') WHERE type='object') END,
               CASE WHEN json_extract(record,'$.model[0].role')='assistant' THEN
                 EXISTS (SELECT 1 FROM json_each(record,'$.model[0].content')
                         WHERE type='object' AND json_extract(value,'$.type')='text'
                           AND length(trim(json_extract(value,'$.text')))>0) END,
               record IS NULL, json_extract(record,'$.kind'), json_extract(record,'$.data.author.kind')
        FROM (
          SELECT id, conversation_id, CASE WHEN json_valid(record) THEN record ELSE NULL END AS record
          FROM "pi.harness.durable:entries" WHERE id > ?
        ) ORDER BY id
        """

    mutating func refresh(_ source: PiRoamWorkspace) throws -> Bool {
        guard PiRoamDatabase.directory(source.directory.deletingLastPathComponent()),
              let db = PiRoamDatabase(directory: source.directory) else {
            if database != nil { throw PiRoamDatabase.ReadError.unavailable }
            return false
        }
        guard database != db || workspace != source else { return false }
        // Adding a child normally needs only the tail. If the worker wrote its
        // first entries before the catalog knew it, replay to recover the links
        // to the parent turns that were current at the time of those entries.
        if database?.file.inode != db.file.inode || workspace?.main != source.main ||
            workspace?.conversations.contains(where: { source.conversations[$0.key]?.subagent != $0.value.subagent }) == true ||
            unmapped.contains(where: { source.conversations[$0] != nil }) {
            self = PiRoamUsage()
        }
        // A progress timestamp, tool change or request must not invalidate the
        // app's entire usage and cost projection.
        var changed = false
        for (number, conversation) in source.conversations {
            if sessions[number] == nil {
                var session = UsageSession(sessionID: source.sessionID(number), provider: "pi-roam", date: source.created)
                session.requests = [:]
                session.turnInfo = [:]
                if conversation.subagent {
                    session.parentID = UsageSession.key(provider: "pi-roam", session: source.sessionID(source.main))
                }
                sessions[number] = session
                changed = true
            }
            let title = number == source.main ? source.title : conversation.name
            let project = conversation.folder ?? source.root?.folder
            if sessions[number]?.title != title || sessions[number]?.project != project || sessions[number]?.model != conversation.model {
                sessions[number]?.title = title
                sessions[number]?.project = project
                sessions[number]?.model = conversation.model
                changed = true
            }
        }
        if db != database {
            try db.read(Self.entries, after: lastID) { row in
                guard let id = row.number(0), id > lastID, let number = row.number(1) else { return }
                lastID = id
                guard sessions[number] != nil else { unmapped.insert(number); return }
                if row.number(11) == 1 { sessions[number]?.partial = true; changed = true; return }
                guard let role = row.text(2), role == "user" || role == "assistant" || role == "toolResult" else { return }
                if role == "user" {
                    // Context management and reports are model inputs, not new
                    // tasks. A message *to* a child still establishes its owner.
                    let kind = row.text(12), author = row.text(13)
                    if kind == "pi.compaction" || kind == "pi.reset" || kind == "pi.user" ||
                        (kind == "pi.harness.input" && (author == "subagent" || (author == "conversation" && number == source.main))) {
                        if let date = row.date(3) { latestText[number]?.date = date }
                        return
                    }
                    if number == source.main {
                        if let old = personInput, old != firstPersonInput { blockedInputs[old] = nil }
                        personInput = kind == "pi.harness.input" && author == "person" ? id : nil
                        if firstPersonInput == nil { firstPersonInput = personInput }
                        task = nil
                    }
                }
                guard var session = sessions.removeValue(forKey: number) else { return }
                defer { sessions[number] = session }
                changed = true
                guard let date = row.date(3) else { session.partial = true; return }
                session.updatedAt = max(date, session.updatedAt)
                let key = String(id)
                let turn = turns[number]
                if role == "user" {
                    if let turn, session.turnInfo?[turn]?.status == .working {
                        session.turnInfo?[turn]?.status = outcomes[number] ?? .ended
                    }
                    outcomes[number] = nil
                    var info = UsageTurnInfo(startedAt: date)
                    parentTurns[number] = nil
                    // The input explicitly names the sending conversation.
                    // A reused child can receive turns from different parent tasks.
                    if source.conversations[number]?.subagent == true,
                       let parent = row.text(4).flatMap(Int64.init), let sender = sessions[parent], let owner = turns[parent] {
                        session.parentID = sender.id
                        info.parentSessionKey = sender.id
                        info.parentTurnID = owner
                        parentTurns[number] = parent == source.main ? owner : parentTurns[parent]
                    }
                    turns[number] = key
                    tools[number] = nil
                    latestText[number] = nil
                    session.turnInfo?[key] = info
                } else if role == "assistant" {
                    if let turn {
                        // The worker can commit a final answer before the server
                        // goes idle. Keep it separate from the busy UI override.
                        switch row.text(7) {
                        case "stop": outcomes[number] = .completed
                        case "error": outcomes[number] = .failed
                        case "aborted": outcomes[number] = .ended
                        default: outcomes[number] = nil
                        }
                        session.turnInfo?[turn]?.status = outcomes[number] ?? .working
                    }
                    if row.number(10) == 1 {
                        latestText[number] = (id, date)
                        activity.append(Activity(number: number, turn: turn, tool: nil))
                    }
                    guard let raw = row.text(5, max: 8192),
                          let usage = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                          let counts = TokenCounts.pi(usage) else { session.partial = true; return }
                    if counts.cached == nil || counts.cacheWrite == nil ||
                        TokenCounts.count(usage["totalTokens"]).map({ $0 != counts.total }) == true { session.partial = true }
                    let model = row.text(6)
                    session.requests?[key] = UsageRequest(id: key, aggregateID: key, turnID: turn, counts: counts, date: date, model: model)
                    session.turns[key] = UsageTurn(counts: counts, date: date, model: model)
                } else {
                    var last = UsageActivity.label(row.text(8))
                    if let name = last {
                        activity.append(Activity(number: number, turn: turn, tool: name))
                    } else { session.partial = true }
                    if let raw = row.text(9, max: 65536), raw != "[]",
                       let names = try? JSONDecoder().decode([String?].self, from: Data(raw.utf8)) {
                        for name in names.compactMap({ UsageActivity.label($0) }) {
                            last = name
                            activity.append(Activity(number: number, turn: turn, tool: name))
                        }
                    }
                    tools[number] = turn == nil ? nil : last
                }
            }
        }
        for (number, turn) in turns {
            guard let conversation = source.conversations[number], let current = sessions[number]?.turnInfo?[turn]?.status else { continue }
            let status: AgentStatus
            switch conversation.run {
            case .busy: status = .working
            case .stopped: status = .ended
            case .failed: status = .failed
            case .idle: status = outcomes[number] ?? (current == .working ? .ended : current)
            }
            if status != current {
                sessions[number]?.turnInfo?[turn]?.status = status
                changed = true
            }
        }
        database = db
        workspace = source
        return changed
    }

    func lastTool(for number: Int64) -> String? { tools[number] }

    func currentTask(for number: Int64) -> String? {
        guard number == workspace?.main, let task, turns[number] == String(task.entry) else { return nil }
        return task.text
    }

    // Store only the two decisions, never the full prompts. Missing entries or
    // unfamiliar shapes must not bypass a configured prefix filter.
    mutating func isBlocked(by filter: SessionFilter) -> Bool {
        guard !filter.promptPrefixes.isEmpty else { return false }
        guard let database, let main = workspace?.main, let first = firstPersonInput,
              let current = personInput, turns[main] == String(current) else { return true }
        if checkedPrefixes != filter.promptPrefixes {
            checkedPrefixes = filter.promptPrefixes
            blockedInputs.removeAll()
        }
        for entry in [first, current] {
            if let blocked = blockedInputs[entry] {
                if blocked { return true }
                continue
            }
            var blocked = true
            do {
                // Filters accept up to 4096 characters, much longer than the
                // card. Never truncate or redact before checking the raw prefix.
                try Self.readInput(database, main: main, entry: entry, limit: 8192) { raw in
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty,
                          raw.unicodeScalars.count < 8192 || trimmed.count >= (checkedPrefixes.map(\.count).max() ?? 0) else { return }
                    blocked = filter.hides(path: nil, firstPrompt: trimmed)
                }
            } catch { return true }
            blockedInputs[entry] = blocked
            if blocked { return true }
        }
        return false
    }

    // A typed input is exactly [sender, optional chat digest, said text,
    // mention expansions...]. Check positions and counts inside SQLite and
    // project only a bounded prefix of the person's own text. Fail closed on
    // unknown shapes; never fall back to scanning the other blocks.
    private static func readInput(_ db: PiRoamDatabase, main: Int64, entry: Int64, limit: Int,
                                  consume: (String) -> Void) throws {
        let sql = """
            WITH input AS (
              SELECT record,
                     CASE WHEN json_type(record,'$.data.chat') IS NULL THEN 1
                          WHEN json_type(record,'$.data.chat.messages')='integer'
                           AND json_extract(record,'$.model[0].content[1].type')='text'
                           AND json_extract(record,'$.model[0].content[1].text') GLOB '<chat>*</chat>' THEN 2 END AS slot
              FROM "pi.harness.durable:entries"
              WHERE id=? AND conversation_id=\(main) AND json_valid(record)
                AND json_extract(record,'$.kind')='pi.harness.input'
                AND json_extract(record,'$.data.author.kind')='person'
                AND json_extract(record,'$.model[0].role')='user'
                AND json_extract(record,'$.model[0].content[0].type')='text'
                AND json_extract(record,'$.model[0].content[0].text') GLOB '<sender kind="person" person="*" name="*"/>'
                AND (json_type(record,'$.data.mentions') IS NULL OR json_type(record,'$.data.mentions')='array')
            ), said AS (
              SELECT record, '$.model[0].content[' || slot || ']' AS path
              FROM input
              WHERE json_array_length(record,'$.model[0].content') = slot + 1 + (
                SELECT CASE WHEN count(*)=count(blocks) THEN total(blocks) END FROM (
                  SELECT CASE WHEN type='object' AND json_type(value,'$.blocks')='integer'
                               AND json_extract(value,'$.blocks')>=0 THEN json_extract(value,'$.blocks') END AS blocks
                  FROM json_each(input.record,'$.data.mentions')
                )
              )
            )
            SELECT substr(json_extract(record,path || '.text'),1,\(limit)) FROM said
            WHERE json_extract(record,path || '.type')='text' AND json_type(record,path || '.text')='text'
            """
        try db.read(sql, after: entry) { row in
            guard let text = row.string(0, max: limit * 4),
                  !text.contains("<sender"), !text.contains("<chat"), !text.contains("<mention") else { return }
            consume(text)
        }
    }

    // Keep excerpts only while the card is live, never in usage sessions.
    mutating func refreshReplies(live: Bool, started: Date?) throws {
        guard live, let workspace, let database else {
            replies.removeAll()
            previewIDs.removeAll()
            task = nil
            return
        }
        let main = workspace.main
        if let entry = personInput, turns[main] == String(entry), task?.entry != entry {
            var preview: String?
            try Self.readInput(database, main: main, entry: entry, limit: 512) { text in
                preview = SessionSnippet.text(text, limit: 240).map { String($0.unicodeScalars.prefix(240)) }
            }
            task = (entry, preview)
        }
        var wanted: [Int64: Int64] = [:]
        for (number, text) in latestText {
            guard let conversation = workspace.conversations[number], !conversation.archived else { continue }
            if let started, started.timeIntervalSince(text.date) > 1 { continue }
            if number != main {
                // The worker can begin a new main turn before the server updates
                // startedAt. Only the explicit parent chain establishes ownership.
                guard conversation.subagent, let owner = parentTurns[number], owner == turns[main] else { continue }
            }
            wanted[number] = text.entry
        }
        guard wanted != previewIDs else { return }
        var next = replies.filter { wanted[$0.key] == previewIDs[$0.key] }
        let changed = wanted.filter { previewIDs[$0.key] != $0.value }
        if !changed.isEmpty {
            // These are Int64 row IDs, never strings from the transcript.
            let ids = changed.values.map(String.init).joined(separator: ",")
            let sql = """
                SELECT e.conversation_id, substr(json_extract(b.value,'$.text'),1,8192)
                FROM "pi.harness.durable:entries" e, json_each(e.record,'$.model[0].content') b
                WHERE e.id IN (\(ids)) AND json_extract(e.record,'$.kind')='pi.assistant'
                  AND json_extract(e.record,'$.model[0].role')='assistant'
                  AND b.type='object' AND json_extract(b.value,'$.type')='text'
                  AND json_type(b.value,'$.text')='text'
                ORDER BY e.id, b.key
                """
            var blocks: [Int64: [String]] = [:]
            try database.read(sql) { row in
                guard let number = row.number(0), changed[number] != nil, (blocks[number]?.count ?? 0) < 16,
                      let text = row.string(1, max: 32768) else { return }
                blocks[number, default: []].append(text)
            }
            for (number, parts) in blocks {
                let limit = number == main ? 4000 : 1200
                next[number] = SessionSnippet.text(parts.joined(separator: "\n"), limit: limit)
                    .map { String($0.unicodeScalars.prefix(limit)) }
            }
        }
        replies = next
        previewIDs = wanted
    }

    func addActivity(_ scope: ActivityScope, to result: inout UsageActivity) {
        for session in sessions.values where scope.sessions.contains(session.id) {
            result.coveredSessions.insert(session.id)
            result.observed = true
            result.partial = result.partial || session.partial
        }
        guard sessions.values.contains(where: { scope.sessions.contains($0.id) }) else { return }
        for item in activity {
            guard let key = sessions[item.number]?.id, scope.includes(key, turn: item.turn) else { continue }
            if let tool = item.tool { result.tool(tool) } else { result.replies += 1 }
        }
    }
}
