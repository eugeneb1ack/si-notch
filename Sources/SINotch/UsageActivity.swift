import Darwin
import Foundation
import SINotchCore

/// Membership comes from the same explicit turn links as token totals.
struct ActivityScope: Equatable, Sendable {
    let sessions: Set<String>
    let members: Set<String>?
    private(set) var quotaSource: String?

    init(session: String) { sessions = [session]; members = nil }
    init(sessions: Set<String>) { self.sessions = sessions; members = nil }
    init(task: UsageTask) {
        if task.provider == "codex", !task.unassigned { quotaSource = task.sessionKey }
        members = task.memberIDs
        sessions = Set(task.memberIDs.compactMap { id -> String? in
            guard let range = id.range(of: ":turn:") else { return nil }
            return String(id[..<range.lowerBound])
        })
    }
    func includes(_ key: String, turn: String?) -> Bool {
        guard sessions.contains(key) else { return false }
        guard let members else { return true }
        guard let turn else { return false }
        return members.contains(UsageTask.key(session: key, turn: turn))
    }
}

struct UsageActivity: Equatable, Sendable {
    var coveredSessions: Set<String> = []
    var limits = TaskLimitReadings()
    var calls = 0
    var replies = 0
    var fileEdits: [String: Int] = [:]
    var tools: [String: Int] = [:]
    var tests: [String: Int] = [:]
    var mcp: [String: Int] = [:]
    var skills: Set<String> = []
    var partial = false
    var liveOnly = false
    var observed = false

    static func label(_ value: Any?) -> String? {
        guard let value = value as? String, value.utf8.count <= 128,
              value.range(of: #"^[a-zA-Z0-9_.:-]+$"#, options: .regularExpression) != nil else { return nil }
        return value
    }
    mutating func tool(_ name: String, server: String? = nil) {
        observed = true
        calls += 1
        if let server {
            mcp[server + " · " + name, default: 0] += 1
        } else if name.hasPrefix("mcp__"), name.components(separatedBy: "__").count >= 3 {
            mcp[String(name.dropFirst(5)).replacingOccurrences(of: "__", with: " · "), default: 0] += 1
        } else {
            tools[name, default: 0] += 1
        }
    }
    // Count recognizable launch commands. Never evaluate a shell string or inspect stdout.
    mutating func command(_ text: String?) {
        guard let text, text.utf8.count <= 16384 else { return }
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:cd [^;&|\n]+ &&\s*)?(?:env\s+)?(?:\w+=[\w./:@+,-]+\s+)*(?:(?:[\w.-]+)?/)*"#,
                                  with: "", options: .regularExpression)
        let words = command.split(maxSplits: 4, whereSeparator: \.isWhitespace)
        guard let first = words.first else { return }
        let runner: String
        switch first {
        case "swift", "npm", "pnpm", "yarn", "bun", "cargo", "go", "make":
            if words.dropFirst().first == "test" { runner = String(first) + " test" }
            else if ["npm", "pnpm", "bun"].contains(first), words.dropFirst().starts(with: ["run", "test"]) {
                runner = String(first) + " run test"
            } else { return }
        case "pytest", "jest", "vitest", "test.sh": runner = String(first)
        case "python", "python3":
            guard words.count >= 3, words[1] == "-m", ["pytest", "unittest"].contains(words[2]) else { return }
            runner = String(words[2])
        case "node" where words.dropFirst().first == "--test": runner = "node --test"
        case "xcodebuild" where command.split(whereSeparator: \.isWhitespace).contains("test"): runner = "xcodebuild test"
        default: return
        }
        tests[runner, default: 0] += 1
    }
    mutating func readSkills(_ command: String?) {
        guard let command, command.utf8.count < 16384, command.contains("/SKILL.md"),
              !command.contains("<<") else { return }
        for part in command.components(separatedBy: CharacterSet(charactersIn: ";\n")) {
            let words = part.split(whereSeparator: \.isWhitespace)
            guard let first = words.first, ["cat", "head", "tail", "sed"].contains(first),
                  !words.contains(where: { ["&&", "||", "|"].contains($0) }) else { continue }
            for word in words.dropFirst() {
                skill(String(word).trimmingCharacters(in: CharacterSet(charactersIn: "'\"")))
            }
        }
    }
    mutating func skill(_ path: String?) {
        guard let path, path.utf8.count <= 4096, path.hasSuffix("/SKILL.md"),
              let name = path.split(separator: "/").dropLast().last,
              let safe = Self.label(String(name)), safe != ".", safe != ".." else { return }
        skills.insert(safe)
    }
}

/// Other adapters only send live hook metadata. Keep a bounded window, without
/// arguments or results. Do not mix it with rollouts that mirror the same calls.
struct LiveToolWindow {
    private struct Call {
        let key: String, turn: String?, name: String, command: String?
    }
    private var calls: [Call] = []
    mutating func record(_ event: AgentEvent) {
        guard event.kind == .toolStarted,
              event.connectionID != nil || !["codex", "pi"].contains(event.provider.lowercased()) else { return }
        if calls.count >= 2048 { calls.removeFirst(256) }
        calls.append(Call(key: UsageSession.key(provider: event.provider, connection: event.connectionID, session: event.sessionID),
                          turn: event.turnID, name: UsageActivity.label(event.toolName) ?? "tool",
                          command: ToolCommand.label(event.toolCommand)))
    }
    func snapshot(_ scope: ActivityScope) -> UsageActivity {
        var result = UsageActivity()
        for call in calls where scope.includes(call.key, turn: call.turn) {
            result.liveOnly = true
            result.tool(call.name)
            result.command(call.command)
        }
        return result
    }
}

struct ActivitySource: Sendable {
    let url: URL
    let key: String
    let sessionID: String
    let provider: String
    let inode: UInt64
    let offset: UInt64
    let messageTurns: [String: String]?
    var recheck = false
    var checkpointPath: String?
}

extension UsageStore {
    func activitySources(for scope: ActivityScope) -> [ActivitySource] {
        state.files.compactMap { path, cursor in
            guard let row = cursor.parser.session, scope.sessions.contains(row.id), row.connectionID == nil else { return nil }
            // Directory enumeration can return /private/var for a root Foundation stores as /var.
            let raw = URL(fileURLWithPath: path)
            let url = raw.standardizedFileURL.resolvingSymlinksInPath()
            guard roots.contains(where: { $0.0 == row.provider && url.path.hasPrefix($0.1.path + "/") }),
                  SessionFileMetadata(raw)?.isRegularFile == true else { return nil }
            return ActivitySource(url: url, key: row.id, sessionID: row.sessionID,
                                  provider: row.provider, inode: cursor.inode, offset: cursor.offset,
                                  messageTurns: cursor.parser.messageTurns,
                                  recheck: row.partial && row.provider == "codex" && !cursor.discarding, checkpointPath: path)
        }
    }
}

/// Scan only selected, already indexed logs, off both the UI and ingest queues.
/// The result holds counts and short labels only. No transcript cache or second journal.
struct ActivityReader {
    let scope: ActivityScope
    var result = UsageActivity()
    private var seen = Set<String>()
    private var remaining = 128 * 1024 * 1024
    private var mediaAllowance = 384 * 1024 * 1024
    private(set) var replays: [String: UsageStore.Cursor] = [:]

    init(scope: ActivityScope, live: UsageActivity = UsageActivity()) {
        self.scope = scope
        result = live
    }
    mutating func read(_ sources: [ActivitySource]) -> UsageActivity {
        var covered = result.coveredSessions
        for source in sources where remaining > 0 && !Task.isCancelled {
            do {
                try scan(source)
                covered.insert(source.key)
            } catch { result.partial = true }
        }
        if !scope.sessions.isSubset(of: covered) { result.partial = true }
        if sources.filter({ $0.key == scope.quotaSource }).count != 1 { result.limits = TaskLimitReadings() }
        return result
    }

    private mutating func scan(_ source: ActivitySource) throws {
        let url = source.url
        guard url.path == url.standardizedFileURL.resolvingSymlinksInPath().path,
              let meta = SessionFileMetadata(url), meta.isRegularFile, meta.owner == geteuid(),
              meta.inode == source.inode, meta.size >= source.offset else { throw CocoaError(.fileReadUnknown) }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, UInt64(info.st_ino) == source.inode,
              info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
        var left = source.offset
        var pending = Data()
        var skipping = false
        var media: CodexRecordHeader?
        var replay: UsageLogParser? = source.recheck ? UsageLogParser() : nil
        var header = false
        var quotaTurn: String?
        var readings = TaskLimitReadings()
        let trackLimits = source.provider == "codex" && source.key == scope.quotaSource
        while left > 0, remaining > 0 {
            try Task.checkCancellation()
            let count = min(remaining, Int(min(left, 512 * 1024)))
            guard let bytes = try file.read(upToCount: count), !bytes.isEmpty else { throw CocoaError(.fileReadUnknown) }
            remaining -= bytes.count
            left -= UInt64(bytes.count)
            var start = bytes.startIndex
            while start < bytes.endIndex {
                let end = bytes[start...].firstIndex(of: 10) ?? bytes.endIndex
                if !skipping && media == nil {
                    pending.append(bytes[start..<end])
                    if header && source.provider == "codex" && pending.count > 65_536 {
                        media = CodexRecordHeader.parse(pending)
                    }
                    if media == nil && pending.count > 2 * 1024 * 1024 {
                        skipping = true
                        result.partial = true
                        replay = nil
                    }
                }
                if media != nil {
                    // Inline images may dwarf the metadata. Keep separate, bounded I/O
                    // and decoding budgets, and never materialize the full attachment.
                    let refund = min(mediaAllowance, end - start)
                    mediaAllowance -= refund
                    remaining += refund
                }
                if end < bytes.endIndex {
                    if let media {
                        if case let .tool(thread, turn, kind, id) = media, thread == source.sessionID,
                           scope.includes(source.key, turn: turn), seen.insert(source.key + id).inserted {
                            result.tool(kind)
                        }
                    } else if !skipping && !pending.isEmpty {
                        try autoreleasepool {
                            guard let row = try? JSONSerialization.jsonObject(with: pending) as? [String: Any] else {
                                result.partial = true
                                replay = nil
                                return
                            }
                            replay?.consume(row, provider: source.provider)
                            if !header {
                                let codex = source.provider == "codex"
                                let meta = codex ? row["payload"] as? [String: Any] : row
                                guard row["type"] as? String == (codex ? "session_meta" : "session"),
                                      meta?["id"] as? String == source.sessionID else { throw CocoaError(.fileReadCorruptFile) }
                                header = true
                            } else {
                                if trackLimits, let payload = row["payload"] as? [String: Any] {
                                    switch (row["type"] as? String, payload["type"] as? String) {
                                    case ("turn_context", _), ("event_msg", "task_started"):
                                        quotaTurn = UsageLogParser.identifier(payload["turn_id"])
                                    case ("token_usage_record", _):
                                        quotaTurn = payload["thread_id"] as? String == source.sessionID
                                            ? UsageLogParser.identifier(payload["turn_id"]) : nil
                                    case ("event_msg", "task_complete"), ("event_msg", "turn_aborted"), ("event_msg", "turn_cancelled"):
                                        quotaTurn = nil
                                    case ("event_msg", "token_count"):
                                        if scope.includes(source.key, turn: quotaTurn),
                                           let limits = payload["rate_limits"] as? [String: Any] {
                                            readings.observe(limits)
                                        }
                                    default: break
                                    }
                                }
                                consume(row, source)
                            }
                        }
                    }
                    pending.removeAll(keepingCapacity: true)
                    skipping = false
                    media = nil
                }
                start = end + 1
            }
        }
        if trackLimits && header && left == 0 && pending.isEmpty { result.limits = readings }
        if left > 0 || !header || !pending.isEmpty { result.partial = true }
        else if let replay, replay.session?.partial == false {
            replays[source.checkpointPath ?? url.path] = UsageStore.Cursor(inode: source.inode, offset: source.offset, parser: replay)
        }
    }

    private mutating func consume(_ row: [String: Any], _ source: ActivitySource) {
        if source.provider == "pi" {
            guard row["type"] as? String == "message", let id = UsageLogParser.identifier(row["id"]),
                  scope.includes(source.key, turn: source.messageTurns?[id]),
                  let message = row["message"] as? [String: Any], message["role"] as? String == "assistant",
                  seen.insert(source.key + id).inserted else { return }
            result.observed = true
            var hasText = false
            for part in message["content"] as? [[String: Any]] ?? [] {
                if part["type"] as? String == "text" { hasText = true }
                guard part["type"] as? String == "toolCall", let name = UsageActivity.label(part["name"]) else { continue }
                result.tool(name)
                let args = part["arguments"] as? [String: Any]
                if name == "bash" { result.command(args?["command"] as? String) }
                if name == "read" { result.skill(args?["path"] as? String) }
            }
            if hasText { result.replies += 1 }
            return
        }
        guard row["type"] as? String == "event_msg", let event = row["payload"] as? [String: Any],
              event["type"] as? String == "item_completed", event["thread_id"] as? String == source.sessionID,
              let turn = event["turn_id"] as? String, scope.includes(source.key, turn: turn),
              let item = event["item"] as? [String: Any], let kind = item["type"] as? String else { return }
        guard ["CommandExecution", "McpToolCall", "FileChange", "ImageView", "WebSearch", "AgentMessage",
               "CollabAgentToolCall", "DynamicToolCall", "Extension"].contains(kind) else { return }
        guard let id = UsageLogParser.identifier(item["id"]) else { result.partial = true; return }
        guard seen.insert(source.key + id).inserted else { return }
        switch kind {
        case "AgentMessage": result.replies += 1; result.observed = true
        case "CommandExecution":
            result.tool("shell")
            let command: String?
            if let argv = item["command"] as? [String] {
                command = argv.count == 3 && ["-c", "-lc"].contains(argv[1]) ? argv[2] : argv.joined(separator: " ")
            } else { command = item["command"] as? String }
            result.command(command)
            if item["status"] as? String == "completed" {
                result.readSkills(command)
                for action in item["parsed_cmd"] as? [[String: Any]] ?? [] where action["type"] as? String == "read" {
                    result.skill(action["path"] as? String)
                }
            }
        case "FileChange":
            result.tool("FileChange")
            if item["status"] as? String == "completed", let changes = item["changes"] as? [String: Any] {
                for change in changes.values {
                    guard let action = (change as? [String: Any])?["type"] as? String,
                          ["add", "update", "delete"].contains(action) else { continue }
                    result.fileEdits[action, default: 0] += 1
                }
            }
        case "McpToolCall":
            result.tool(UsageActivity.label(item["tool"]) ?? "tool", server: UsageActivity.label(item["server"]) ?? "MCP")
        case "Extension": result.tool(UsageActivity.label(item["kind"]) ?? "Extension")
        case "DynamicToolCall": result.tool(UsageActivity.label(item["tool"]) ?? "tool")
        default: result.tool(kind)
        }
    }
}
