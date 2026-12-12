import XCTest
import SINotchCore
import Foundation
@testable import SINotch

final class CodexLocalSessionsTests: XCTestCase {
    private final class Server: CodexLocalRPC {
        let id = UUID().uuidString, turn = UUID().uuidString
        var activeTurn = ""
        var offered = true
        var sent = 0
        var accepted: [[String: Any]] = []
        var hint: CodexLocalHint { .init(sessionID: id, turnID: turn, questions: ["call": Date()]) }
        func call(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
            XCTAssertEqual(params["threadId"] as? String, id)
            switch method {
            case "thread/read":
                XCTAssertEqual(params["includeTurns"] as? Bool, false)
                return ["thread": ["id": id, "status": ["type": "active"], "model": "model", "reasoningEffort": "max"]]
            case "thread/turns/list":
                var items: [[String: Any]] = []
                if offered {
                    items.append(["type": "agentMessage", "id": "call", "questions": [["title": "Choose", "options": ["A", "B"]]]])
                }
                items += accepted
                return ["data": [["id": activeTurn.isEmpty ? turn : activeTurn, "status": "inProgress", "items": items]]]
            case "turn/steer":
                sent += 1
                XCTAssertEqual(params["expectedTurnId"] as? String, turn)
                let input = try XCTUnwrap(params["input"] as? [[String: Any]])
                let text = try XCTUnwrap(input.first?["text"] as? String)
                XCTAssertEqual(CodexDesktopState.replyQuestionIDs(text), [#"["request_user_input_async","call",0]"#])
                XCTAssertTrue(text.contains("B with changes"))
                accepted = [["type": "userMessage", "content": input]]
                return ["turnId": turn]
            default: XCTFail(method); return [:]
            }
        }
    }

    func testUserAnswerRechecksQuestionAndRequiresMatchingReceipt() throws {
        let rpc = Server()
        let snapshot = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: rpc.hint, previous: nil))
        XCTAssertEqual(snapshot.effort, "max")
        let request = try XCTUnwrap(snapshot.requests.first)
        let answers = [request.questions[0].id: "B with changes"]
        XCTAssertFalse(try CodexLocalSessions.answer(rpc, request: request, answers: [:]))
        rpc.offered = false
        XCTAssertFalse(try CodexLocalSessions.answer(rpc, request: request, answers: answers))
        rpc.offered = true
        rpc.activeTurn = UUID().uuidString
        XCTAssertThrowsError(try CodexLocalSessions.answer(rpc, request: request, answers: answers))
        rpc.activeTurn = ""
        var expired = request
        expired.expiresAt = 0
        XCTAssertFalse(try CodexLocalSessions.answer(rpc, request: expired, answers: answers))
        XCTAssertEqual(rpc.sent, 0)
        XCTAssertTrue(try CodexLocalSessions.answer(rpc, request: request, answers: answers))
        XCTAssertFalse(try CodexLocalSessions.answer(rpc, request: request, answers: answers))
        XCTAssertEqual(rpc.sent, 1)
        XCTAssertEqual(try CodexLocalSessions.read(rpc, hint: rpc.hint, previous: snapshot)?.requests, [])
    }

    @MainActor
    func testOlderUnansweredQuestionRemainsVisibleWithNoReplyChannel() throws {
        let rpc = Server()
        let hint = CodexLocalHint(sessionID: rpc.id, turnID: rpc.turn, questions: ["call": Date().addingTimeInterval(-610)])
        let snapshot = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: nil))
        let request = try XCTUnwrap(snapshot.requests.first)
        XCTAssertLessThan(request.expiresAt, ProcessInfo.processInfo.systemUptime)
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        model.receiveLocalSessions([rpc.id: snapshot], bootstrap: true)
        XCTAssertEqual(model.attentionCount, 1)
        XCTAssertEqual(model.attentionItems.first?.expired?.id, request.id)
        XCTAssertTrue(model.interactions(for: rpc.id).isEmpty)
        XCTAssertFalse(try CodexLocalSessions.answer(rpc, request: request, answers: [request.questions[0].id: "A"]))
        XCTAssertEqual(rpc.sent, 0)
        model.receive(try JSONEncoder().encode(AgentEvent(sessionID: rpc.id, provider: "codex", kind: .toolStarted,
            turnID: rpc.turn))) { _ in }
        XCTAssertEqual(model.attentionCount, 1)
        rpc.offered = false
        let resolved = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: snapshot))
        model.receiveLocalSessions([rpc.id: resolved], bootstrap: false)
        XCTAssertEqual(model.attentionCount, 0)
        XCTAssertEqual(model.workingCount, 1)
    }

    func testLiveMetadataReadOnly() throws {
        guard ProcessInfo.processInfo.environment["SI_NOTCH_VERIFY_LOCAL"] == "1" else { throw XCTSkip("Opt-in local daemon") }
        var scanner = CodexRolloutScanner(includeContent: true)
        _ = scanner.poll()
        let rpc = try CodexLocalClient()
        let loaded = try XCTUnwrap(rpc.call("thread/loaded/list", ["limit": 256])["data"] as? [String])
        var count = 0
        for hint in scanner.localHints() where loaded.contains(hint.sessionID) {
            if let snapshot = try CodexLocalSessions.read(rpc, hint: hint, previous: nil) {
                print("SI_LOCAL", hint.sessionID.suffix(8), snapshot.effort ?? "-", snapshot.requests.count)
                count += 1
            }
        }
        XCTAssertGreaterThan(count, 0)
    }
}
