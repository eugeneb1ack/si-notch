import XCTest
import SINotchCore
@testable import SINotch

final class ToolActivityTests: XCTestCase {
    func testActionsUseOnlyKnownCommandLabelsAndCleanIdentifiers() throws {
        let tests = try XCTUnwrap(ToolActivity("Bash", command: "swift test --filter PrivateTest"))
        XCTAssertEqual(tests.actionKey, "tool.tests")
        XCTAssertEqual(tests.detail, "swift test")
        XCTAssertFalse(tests.explanation.contains("Private"))
        XCTAssertEqual(ToolActivity("Bash", command: "unknown --token secret")?.detail, "Bash")
        XCTAssertEqual(ToolActivity("functions.exec_command", command: "git diff")?.actionKey, "tool.changes")
        XCTAssertEqual(ToolActivity("Read", command: "git diff")?.actionKey, "tool.read")
        XCTAssertEqual(ToolActivity("apply_patch")?.detail, "apply_patch")
        XCTAssertEqual(ToolActivity("mcp__cua_repl__js")?.actionKey, "tool.interface")
        XCTAssertEqual(ToolActivity("mcp__catalog__get_item")?.detail, "catalog · get item")
        XCTAssertNil(ToolActivity("bash --token SECRET"))
        XCTAssertNil(ToolActivity("sk-abcdefghijklmnop"))
        XCTAssertNil(ToolActivity("read\nPRIVATE"))
    }

    func testParallelToolsAndNewTurnDoNotLeaveStaleLabels() throws {
        var store = SessionStore()
        func send(_ kind: AgentEventKind, _ id: String, command: String? = nil, turn: String = "one") {
            var event = AgentEvent(sessionID: "s", kind: kind, id: id,
                                   toolName: kind == .usageUpdated ? nil : "exec_command", turnID: turn)
            event.toolCommand = command
            XCTAssertEqual(store.apply(event), .applied)
        }
        send(.toolStarted, "rollout:first:tool-start", command: "swift test")
        send(.toolStarted, "rollout:second:tool-start", command: "git status")
        XCTAssertEqual(store.runningTools["s"]?.count, 2)
        send(.toolFinished, "rollout:second:tool-finish")
        XCTAssertEqual(store.runningTools["s"]?.last?.command, "swift test")
        XCTAssertEqual(store.sessions["s"]?.currentTool, "exec_command")
        send(.toolStarted, "rollout:third:tool-start", command: "git diff")
        send(.toolFinished, "rollout:first:tool-finish")
        XCTAssertEqual(store.runningTools["s"]?.last?.command, "git diff")
        send(.usageUpdated, "other-turn", turn: "two")
        XCTAssertNil(store.sessions["s"]?.currentTool)
        XCTAssertNil(store.runningTools["s"])
        store.removeSession(id: "s")
        XCTAssertNil(store.phaseDates["s"])
    }

    @MainActor
    func testCommandAndPermissionPreviewStaySeparate() throws {
        let suite = "si-notch.tools." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let model = AppModel(defaults: defaults)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.inject(["event": "tool.start", "tool_name": "Bash", "session_id": "s",
                      "tool_command": "git diff -- /private/file", "provider": "codex"])
        XCTAssertEqual(model.activity["s"]?.last?.tool?.detail, "git diff")
        XCTAssertEqual(model.store.runningTools["s"]?.last?.command, "git diff")
        let request: [String: Any] = ["event": "approval.request", "provider": "codex", "session_id": "s",
            "request_id": "one", "await_response": true, "tool_name": "Bash", "message": "PRIVATE PREVIEW"]
        model.receive(try JSONSerialization.data(withJSONObject: request)) { _ in }
        XCTAssertEqual(model.pending["s"]?.message, "PRIVATE PREVIEW")
        XCTAssertNil(model.store.runningTools["s"])
        model.inject(["event": "tool.start", "provider": "codex", "session_id": "s", "tool_name": "edit"])
        XCTAssertEqual(model.store.sessions["s"]?.currentTool, "Bash")
        XCTAssertNil(model.store.sessions["s"]?.lastMessage)
        XCTAssertFalse(model.activity["s"]!.contains { $0.message == "PRIVATE PREVIEW" })
    }
}
