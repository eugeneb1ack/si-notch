import XCTest
import SINotchCore
@testable import SINotch

final class UsageActivityTests: XCTestCase {
    private let session = UsageSession.key(provider: "codex", session: "test")
    private var task: UsageTask {
        UsageTask(id: "root", memberIDs: [UsageTask.key(session: session, turn: "a:1")],
                  sessionKey: session, turnID: "a:1", provider: "codex",
                  startedAt: .distantPast, updatedAt: .distantPast)
    }

    func testQuotaStaysWithinMainTurnAndSameReset() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: url) }
        let records = [
            #"{"type":"session_meta","payload":{"id":"test"}}"#,
            #"{"type":"turn_context","payload":{"turn_id":"other"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"window_minutes":300,"used_percent":1,"resets_at":123}}}}"#,
            #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"a:1"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"window_minutes":300,"used_percent":24,"resets_at":123},"secondary":{"window_minutes":10080,"used_percent":51,"resets_at":456}}}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"secondary":{"window_minutes":300,"used_percent":27,"resets_at":123},"primary":{"window_minutes":10080,"used_percent":52,"resets_at":456}}}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"a:1"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"window_minutes":300,"used_percent":72,"resets_at":123}}}}"#
        ]
        let data = Data((records.joined(separator: "\n") + "\n").utf8)
        try data.write(to: url)
        let source = ActivitySource(url: url, key: session, sessionID: "test", provider: "codex",
                                    inode: try XCTUnwrap(SessionFileMetadata(url)).inode, offset: UInt64(data.count), messageTurns: nil)
        var reader = ActivityReader(scope: ActivityScope(task: task))
        var limits = reader.read([source]).limits
        XCTAssertEqual(limits.windows[300]?.change, 3)
        XCTAssertEqual(limits.windows[10080]?.change, 1)
        limits.observe(["primary": ["window_minutes": 10080, "used_percent": 53, "resets_at": 457]])
        limits.observe(["primary": ["window_minutes": 10080, "used_percent": 54, "resets_at": 456]])
        XCTAssertEqual(limits.windows[10080]?.change, 3)
        limits.observe(["primary": ["window_minutes": 300, "used_percent": 2, "resets_at": 800]])
        XCTAssertNil(limits.windows[300]?.change)
        XCTAssertEqual(limits.windows[300]?.restarted, true)
        limits.observe(["limit_id": "other", "primary": ["window_minutes": 300, "used_percent": 99, "resets_at": 800]])
        XCTAssertNil(limits.windows[300]?.change)
        limits.observe(["secondary": ["window_minutes": 300, "used_percent": 2, "resets_at": 800]])
        XCTAssertEqual(limits.windows[300]?.change, 0)
        var all = ActivityReader(scope: ActivityScope(session: session))
        XCTAssertTrue(all.read([source]).limits.windows.isEmpty)
    }

    func testInlineMediaPreservesUsageAndCountsTheToolOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = root.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let file = logs.appendingPathComponent("media.jsonl")
        let stamp = "2026-12-24T01:00:00Z"
        let body = String(repeating: "a", count: 4 * 1024 * 1024 + 700)
        let media = #"{"timestamp":"\#(stamp)","ordinal":17,"type":"event_msg","payload":{"type":"item_completed","thread_id":"test","turn_id":"a:1","item":{"type":"Extension","kind":"image_gen.generation","id":"img","result":"\#(body)"}}}"#
        let records = [
            #"{"timestamp":"\#(stamp)","type":"session_meta","payload":{"id":"test"}}"#,
            media, media,
            #"{"timestamp":"\#(stamp)","ordinal":18,"type":"response_item","payload":{"type":"message","id":"user","role":"user","content":[{"type":"input_image","image_url":"data:image/png;base64,\#(body)"}]}}"#,
            #"{"timestamp":"\#(stamp)","type":"response_item","payload":{"type":"function_call_output","output":"\#(body)"}}"#,
            #"{"timestamp":"\#(stamp)","ordinal":20,"type":"compacted","payload":{"message":"summary","replacement_history":[{"type":"message","content":"\#(body)"}]}}"#,
            #"{"timestamp":"\#(stamp)","type":"token_usage_record","payload":{"thread_id":"test","session_id":"test","turn_id":"a:1","response_id":"r","usage":{"input_tokens":10,"output_tokens":2}}}"#
        ]
        try Data((records.joined(separator: "\n") + "\n").utf8).write(to: file)
        let store = try UsageStore(directory: root.appendingPathComponent("store"), roots: [("codex", logs)])
        for _ in 0..<16 { store.scan(timeBudget: 5); if !store.incomplete { break } }
        let row = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(row.counts?.total, 12)
        XCTAssertFalse(row.partial)
        let scope = ActivityScope(task: task)
        let path = try XCTUnwrap(store.state.files.keys.first)
        var old = store.state
        old.files[path]?.parser.session?.partial = true
        old.files[path]?.parser.session?.title = "Renamed from the session index"
        let oldDir = root.appendingPathComponent("old")
        try FileManager.default.createDirectory(at: oldDir, withIntermediateDirectories: true)
        try JSONEncoder().encode(old).write(to: oldDir.appendingPathComponent("tokens.json"))
        let reopened = try UsageStore(directory: oldDir, roots: [("codex", logs)])
        let sources = reopened.activitySources(for: scope)
        XCTAssertEqual(sources.count, 1)
        var reader = ActivityReader(scope: scope)
        let result = reader.read(sources)
        XCTAssertEqual(result.tools["image_gen.generation"], 1)
        XCTAssertFalse(result.partial)
        XCTAssertEqual(reader.replays[path], store.state.files[path])
        var stale = reader.replays
        stale[path]?.offset = 0
        reopened.acceptReplays(stale)
        XCTAssertTrue(try XCTUnwrap(reopened.sessions.first).partial)
        reopened.acceptReplays(reader.replays)
        XCTAssertFalse(try XCTUnwrap(reopened.sessions.first).partial)
        XCTAssertEqual(reopened.sessions.first?.title, "Renamed from the session index")
        XCTAssertEqual(reopened.sessions.first?.counts, row.counts)
        XCTAssertNil(CodexRecordHeader.parse(Data(#"{"type":"token_usage_record","payload":{"type":"function_call_output"}}"#.utf8)))
        XCTAssertNil(CodexRecordHeader.parse(Data(#"{"type":"token_usage_record","payload":{"type":"compacted","payload":{"message":"summary"}}}"#.utf8)))
    }

    func testTaskAndSessionCountCompletedItemsOnlyAndSkipForeignMirrors() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = "2026-10-22T08:00:00Z"
        func item(_ id: String, _ kind: String, _ fields: [String: Any] = [:], turn: String = "a:1", sid: String = "test") -> [String: Any] {
            let data = fields.merging(["type": kind, "id": id]) { _, new in new }
            return ["type": "event_msg", "timestamp": stamp, "payload": ["type": "item_completed",
                "thread_id": sid, "turn_id": turn, "item": data]]
        }
        let tool = item("call", "McpToolCall", ["tool": "search", "server": "docs", "arguments": "SECRET"])
        let rows: [[String: Any]] = [
            ["type": "session_meta", "timestamp": stamp, "payload": ["id": "test"]],
            ["type": "response_item", "payload": ["type": "function_call", "name": "search"]],
            tool, tool, item("text", "AgentMessage", ["content": String(repeating: "a", count: 535000)]),
            item("invoke", "CommandExecution", ["command": ["/bin/zsh", "-lc", "swift test --filter SECRET"], "status": "failed"]),
            item("read", "CommandExecution", ["status": "completed", "command": ["cat", "/SECRET/skills/lint/SKILL.md"],
                "parsed_cmd": [["type": "read", "path": "/SECRET/skills/lint/SKILL.md"]]]),
            item("write", "FileChange", ["status": "completed", "changes": ["SECRET": ["type": "add"]]]),
            item("failed", "FileChange", ["status": "failed", "changes": ["SECRET": ["type": "delete"]]]),
            item("other", "CommandExecution", ["command": ["npm", "test"]], turn: "b"),
            item("old", "McpToolCall", sid: "parent"), item("hidden", "Reasoning")
        ]
        let log = folder.appendingPathComponent("example.jsonl")
        var bytes = Data()
        for row in rows { bytes.append(try JSONSerialization.data(withJSONObject: row)); bytes.append(10) }
        try bytes.write(to: log)
        let store = try UsageStore(directory: dir.appendingPathComponent("store"), roots: [("codex", folder)])
        XCTAssertTrue(store.scan(timeBudget: 4))
        XCTAssertEqual(store.sessions.first?.id, session)
        XCTAssertEqual(store.roots.first?.1.path, log.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path)
        let query = ActivityScope(task: task)
        let sources = store.activitySources(for: query)
        XCTAssertEqual(sources.count, 1)
        var reader = ActivityReader(scope: query)
        let facts = reader.read(sources + sources)
        XCTAssertEqual(facts.calls, 5)
        XCTAssertEqual(facts.fileEdits, ["add": 1])
        XCTAssertEqual(facts.replies, 1)
        XCTAssertEqual(facts.skills, ["lint"])
        XCTAssertEqual(facts.mcp, ["docs · search": 1])
        XCTAssertEqual(facts.tests, ["swift test": 1])
        XCTAssertFalse(facts.partial)
        XCTAssertFalse(String(describing: facts).contains("SECRET"))
        var all = ActivityReader(scope: .init(session: session))
        XCTAssertEqual(all.read(sources).calls, 6)
        XCTAssertEqual(all.result.tests["npm test"], 1)
        try Data().write(to: log, options: .atomic)
        var stale = ActivityReader(scope: query)
        XCTAssertTrue(stale.read(sources).partial)
        XCTAssertFalse(stale.result.observed)
    }

    func testConservativeLaunchAndSkillRecognition() {
        var facts = UsageActivity()
        for command in ["echo swift test", "rg 'pytest'", "npm run build", "swift testable", "cat tests/file.swift",
                        "env A=1 swift test --scratch-path /tmp", "./scripts/test.sh", "python3 -m unittest discover",
                        "npm run test", "cd app && /usr/bin/pytest", "node --test Tests"] {
            facts.command(command)
        }
        XCTAssertEqual(facts.tests, ["swift test": 1, "test.sh": 1, "unittest": 1, "npm run test": 1, "pytest": 1, "node --test": 1])
        facts.readSkills("echo /skills/no/SKILL.md; head -55 '/skills/example/SKILL.md'")
        XCTAssertEqual(facts.skills, ["example"])
    }

    func testLiveToolStartsAreBoundToTheirOriginAndTurn() {
        var hooks = LiveToolWindow()
        for kind in [AgentEventKind.toolStarted, .toolFinished, .toolFailed] {
            hooks.record(AgentEvent(sessionID: "test", provider: "hermes", kind: kind, toolName: "mcp__docs__search",
                                    turnID: "a:1", connectionID: "remote"))
        }
        hooks.record(AgentEvent(sessionID: "test", provider: "hermes", kind: .toolStarted, toolName: "terminal", connectionID: "remote"))
        hooks.record(AgentEvent(sessionID: "test", provider: "codex", kind: .toolStarted, toolName: "terminal"))
        XCTAssertEqual(hooks.snapshot(.init(session: session)).calls, 0)
        let remote = UsageSession.key(provider: "hermes", connection: "remote", session: "test")
        var group = task
        group.memberIDs.insert(UsageTask.key(session: remote, turn: "a:1"))
        let facts = hooks.snapshot(.init(task: group))
        XCTAssertTrue(facts.liveOnly)
        XCTAssertEqual(facts.calls, 1)
        XCTAssertEqual(facts.mcp, ["docs · search": 1])
        XCTAssertEqual(hooks.snapshot(.init(session: remote)).calls, 2)
    }

    func testPiUsesMessageAncestryAndOnlyAssistantCalls() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: file) }
        let lines = """
        {"type":"session","id":"test"}
        {"type":"message","id":"p1","message":{"role":"assistant","content":[{"type":"toolCall","name":"bash","arguments":{"command":"go test ./..."}}]}}
        {"type":"message","id":"p2","message":{"role":"assistant","content":[{"type":"text","text":"answer"}]}}
        {"type":"message","id":"p3","message":{"role":"toolResult","content":[{"type":"text"}]}}
        """
        try (lines + "\n").write(to: file, atomically: true, encoding: .utf8)
        let meta = try XCTUnwrap(SessionFileMetadata(file))
        let source = ActivitySource(url: file, key: session, sessionID: "test", provider: "pi",
                                    inode: meta.inode, offset: meta.size, messageTurns: ["p1": "a:1", "p2": "other", "p3": "a:1"])
        var reader = ActivityReader(scope: .init(task: task))
        let facts = reader.read([source])
        XCTAssertEqual(facts.calls, 1)
        XCTAssertEqual(facts.replies, 0)
        XCTAssertEqual(facts.tests, ["go test": 1])
    }
}
