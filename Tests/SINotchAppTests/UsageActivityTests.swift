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
