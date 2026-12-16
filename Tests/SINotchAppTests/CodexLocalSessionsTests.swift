import XCTest
import SINotchCore
import Foundation
@testable import SINotch

final class CodexLocalSessionsTests: XCTestCase {
    private final class Server: CodexLocalRPC {
        let id = UUID().uuidString, turn = UUID().uuidString
        var activeTurn = ""
        var status = "inProgress"
        var offered = true
        var sent = 0
        var pendingReads = 0
        var confirmationReads = 0
        var failedReads = Set<Int>()
        var accepted: [[String: Any]] = []
        var hint: CodexLocalHint { .init(sessionID: id, turnID: turn, questions: ["call": Date()]) }
        func call(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
            if method == "thread/loaded/list" { return ["data": [id]] }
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
                if sent > 0 {
                    confirmationReads += 1
                    if failedReads.contains(confirmationReads) { throw CocoaError(.fileReadUnknown) }
                }
                if sent > 0, confirmationReads <= pendingReads {
                    items.append(["type": "steeringUserMessage", "status": "pending",
                                  "input": accepted[0]["content"]!])
                } else {
                    items += accepted
                }
                return ["data": [["id": activeTurn.isEmpty ? turn : activeTurn, "status": status, "items": items]]]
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

    func testRolloutFreeReplyRetiresOldQuestionOnNextToolStartOnly() {
        var hints = CodexQuestionHints()
        let now = Date()
        let accept = #"{"accepted":true}"#
        func observe(_ item: [String: Any]) { _ = hints.observe(item, at: now) }
        observe(["type": "function_call", "name": "request_user_input_async", "call_id": "old",
                 "arguments": #"{"questions":[{"question":"A"},{"question":"B"}]}"#])
        observe(["type": "function_call_output", "call_id": "old", "output": accept])
        let partial = #"<send_user_message_question_reply>[{"questionItemId":"[\"request_user_input_async\",\"old\",0]","question":"A","answer":"Yes"}]</send_user_message_question_reply>"#
        observe(["type": "message", "role": "user", "content": [["type": "input_text", "text": partial]]])
        observe(["type": "function_call", "namespace": "functions", "name": "exec_command", "call_id": "running"])
        XCTAssertEqual(hints.partialAnswers, [#"["request_user_input_async","old",0]"#])
        observe(["type": "message", "role": "user", "content": [["type": "input_text", "text": "Go ahead"]]])
        observe(["type": "reasoning"])
        observe(["type": "function_call_output", "call_id": "running", "output": "done"])
        XCTAssertEqual(hints.accepted, ["old": now])
        let replied = hints
        observe(["type": "function_call", "namespace": "functions", "name": "exec_command", "call_id": "next"])
        XCTAssertTrue(hints.accepted.isEmpty)
        hints = replied
        observe(["type": "custom_tool_call", "name": "apply_patch", "call_id": "edit"])
        XCTAssertTrue(hints.accepted.isEmpty)
        hints = replied
        observe(["type": "function_call", "name": "request_user_input_async", "call_id": "new"])
        observe(["type": "function_call_output", "call_id": "new", "output": accept])
        XCTAssertEqual(hints.accepted, ["new": now])
    }

    func testLocalSnapshotUsesOnlyToolTypeAfterFreeReply() throws {
        let rpc = Server()
        rpc.accepted = [
            ["type": "userMessage", "content": [["type": "text", "text": "Go ahead"]]],
            ["type": "reasoning"],
            ["type": "commandExecution", "id": "private", "status": "completed",
             "command": "private", "aggregatedOutput": "private"]
        ]
        let (_, state) = try CodexLocalSessions.snapshot(rpc, id: rpc.id, turnID: rpc.turn)
        XCTAssertTrue(state.requests(sessionID: rpc.id).isEmpty)
        let turns = try XCTUnwrap(state.root["turns"] as? [[String: Any]])
        let items = try XCTUnwrap(turns.first?["items"] as? [[String: Any]])
        XCTAssertEqual(items.last as? [String: String], ["type": "commandExecution"])
    }

    @MainActor
    func testOutsideReplyAndNewCommandDismissAutomaticPanelWithoutWaitingForText() async throws {
        let rpc = Server(), hint = rpc.hint
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        model.activeFilter = "В работе"
        let waiting = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: nil))
        model.receiveLocalSessions([rpc.id: waiting], bootstrap: false)
        XCTAssertTrue(model.expanded && model.showingAttention)
        rpc.accepted = [["type": "userMessage", "content": [["type": "text", "text": "Go ahead"]]],
                        ["type": "reasoning"], ["type": "commandExecution", "status": "inProgress"]]
        let resumed = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: waiting))
        let closed = expectation(description: "auto-opened panel closed")
        model.onLayout = { [weak model] in
            if model?.expanded == false { closed.fulfill() }
        }
        model.receiveLocalSessions([rpc.id: resumed], bootstrap: false)
        XCTAssertEqual(model.attentionCount, 0)
        XCTAssertEqual(model.activeFilter, "В работе")
        XCTAssertEqual(model.store.sessions[rpc.id]?.status, .working)
        await fulfillment(of: [closed], timeout: 1.5)
        XCTAssertFalse(model.expanded)
        XCTAssertEqual(rpc.sent, 0)
    }

    func testAnswerDuringPollDiscardsStaleSnapshotBeforePublication() {
        let rpc = Server(), queue = DispatchQueue(label: "test.local.questions")
        let published = expectation(description: "published latest state")
        let monitor = CodexLocalMonitor(queue: queue, readClient: { rpc }) { sessions, _ in
            XCTAssertEqual(sessions[rpc.id]?.turn, rpc.turn)
            XCTAssertNil(sessions[rpc.id]?.attention)
            XCTAssertEqual(sessions[rpc.id]?.requests, [])
            published.fulfill()
        }
        queue.sync {
            monitor.poll([rpc.hint])
            monitor.poll([.init(sessionID: rpc.id, turnID: rpc.turn, questions: [:])])
        }
        withExtendedLifetime(monitor) { wait(for: [published], timeout: 3) }
    }

    func testOfflineFallbackUsesRemainingCallAfterVerifiedReply() throws {
        let rpc = Server()
        rpc.accepted = [["type": "agentMessage", "id": "next", "questions": [["title": "Next"]]]]
        let both = CodexLocalHint(sessionID: rpc.id, turnID: rpc.turn, questions: ["call": Date(), "next": Date()])
        let before = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: both, previous: nil))
        XCTAssertEqual(before.requests.count, 2)
        let remaining = CodexLocalHint(sessionID: rpc.id, turnID: rpc.turn, questions: ["next": Date()])
        let waiting = try XCTUnwrap(CodexLocalSessions.observedQuestion(remaining, previous: before))
            .excludingAnswered([try XCTUnwrap(before.requests.first?.id)])
        XCTAssertEqual(waiting.attention, .waiting)
        XCTAssertEqual(waiting.attentionID, before.requests.last?.id)
        XCTAssertTrue(waiting.requests.isEmpty)
        XCTAssertEqual(CodexLocalSessions.observedQuestion(remaining, previous: waiting), waiting)
    }

    func testPartialReceiptWinsOverDelayedReadButCannotAuthorizeWrite() async throws {
        let rpc = Server()
        rpc.offered = false
        rpc.accepted = [["type": "agentMessage", "id": "call", "questions": [["title": "A"], ["title": "B"]]]]
        var hint = rpc.hint
        let before = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: nil))
        hint.partialAnswers = [#"["request_user_input_async","call",0]"#]
        let current = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: before)?.requests.first)
        XCTAssertEqual(current.questions.map(\.title), ["B"])
        let question = try XCTUnwrap(current.questions.first)
        let confirmed = try await CodexLocalSessions.answer({ rpc }, request: current, answers: [question.id: "answer"])
        XCTAssertFalse(confirmed)
        XCTAssertEqual(rpc.sent, 0)
    }

    func testRefreshDistinguishesAcceptedSteerAndInactiveTurnFromTransportFailure() throws {
        let rpc = Server(), hint = rpc.hint
        let before = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: nil))
        let request = try XCTUnwrap(before.requests.first)
        let response = try XCTUnwrap(request.response(action: nil, answers: [request.questions[0].id: "A"]))
        let input = try XCTUnwrap(response.params["input"])
        rpc.accepted = [["type": "steeringUserMessage", "status": "pending", "input": input]]
        XCTAssertEqual(try CodexLocalSessions.read(rpc, hint: hint, previous: before)?.requests, [request])
        rpc.accepted[0]["status"] = "accepted"
        let updated = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: hint, previous: before))
        XCTAssertTrue(updated.requests.isEmpty)
        XCTAssertNil(updated.attention)
        rpc.status = "completed"
        XCTAssertNil(try CodexLocalSessions.read(rpc, hint: hint, previous: before))
        rpc.status = "inProgress"
        rpc.activeTurn = UUID().uuidString
        XCTAssertNil(try CodexLocalSessions.read(rpc, hint: hint, previous: before))
    }

    func testSlowReceiptAfterPendingSteeringMessagesDoesNotResend() async throws {
        let rpc = Server()
        rpc.pendingReads = 5
        let request = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: rpc.hint, previous: nil)?.requests.first)
        let answers = [request.questions[0].id: "B with changes"]
        var waits: [TimeInterval] = []
        var connections = 0
        let confirmed = try await CodexLocalSessions.answer({ connections += 1; return rpc }, request: request, answers: answers) {
            waits.append($0)
            if waits.count > 6 { throw CancellationError() }
        }
        XCTAssertGreaterThan(waits.reduce(0, +), 8, "Receipts can outlive the original socket")
        XCTAssertEqual(connections, 7)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(rpc.confirmationReads, 6)
        XCTAssertEqual(rpc.sent, 1)
    }

    func testTransientReceiptReadFailureReconnectsWithoutRepeatingTheWrite() async throws {
        let rpc = Server()
        rpc.failedReads = [1, 3]
        rpc.pendingReads = 3
        let request = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: rpc.hint, previous: nil)?.requests.first)
        let confirmed = try await CodexLocalSessions.answer({ rpc }, request: request,
            answers: [request.questions[0].id: "B with changes"], wait: { _ in })
        XCTAssertTrue(confirmed)
        XCTAssertEqual(rpc.confirmationReads, 4)
        XCTAssertEqual(rpc.sent, 1)
    }

    func testPendingAnswerCannotConfirmOnAnotherTurnOrFromUnrelatedReceipt() async throws {
        for nextTurn in [true, false] {
            let rpc = Server()
            let request = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: rpc.hint, previous: nil)?.requests.first)
            let confirmed = try await CodexLocalSessions.answer({ rpc }, request: request,
                answers: [request.questions[0].id: "B with changes"]) { _ in
                    if nextTurn { rpc.activeTurn = UUID().uuidString }
                    else {
                        rpc.offered = false
                        rpc.accepted = [["type": "userMessage", "content": [["text": "Another reply"]]]]
                    }
                }
            XCTAssertFalse(confirmed)
            XCTAssertEqual(rpc.sent, 1)
        }
    }

    func testUserAnswerRechecksQuestionAndRequiresMatchingReceipt() async throws {
        let rpc = Server()
        let snapshot = try XCTUnwrap(CodexLocalSessions.read(rpc, hint: rpc.hint, previous: nil))
        XCTAssertEqual(snapshot.effort, "max")
        let request = try XCTUnwrap(snapshot.requests.first)
        let answers = [request.questions[0].id: "B with changes"]
        var confirmed = try await CodexLocalSessions.answer({ rpc }, request: request, answers: [:])
        XCTAssertFalse(confirmed)
        rpc.offered = false
        confirmed = try await CodexLocalSessions.answer({ rpc }, request: request, answers: answers)
        XCTAssertFalse(confirmed)
        rpc.offered = true
        rpc.activeTurn = UUID().uuidString
        do {
            _ = try await CodexLocalSessions.answer({ rpc }, request: request, answers: answers)
            XCTFail("A different active turn must stop submission")
        } catch {}
        rpc.activeTurn = ""
        var expired = request
        expired.expiresAt = 0
        confirmed = try await CodexLocalSessions.answer({ rpc }, request: expired, answers: answers)
        XCTAssertFalse(confirmed)
        XCTAssertEqual(rpc.sent, 0)
        confirmed = try await CodexLocalSessions.answer({ rpc }, request: request, answers: answers)
        XCTAssertTrue(confirmed)
        confirmed = try await CodexLocalSessions.answer({ rpc }, request: request, answers: answers)
        XCTAssertFalse(confirmed)
        XCTAssertEqual(rpc.sent, 1)
        XCTAssertEqual(try CodexLocalSessions.read(rpc, hint: rpc.hint, previous: snapshot)?.requests, [])
    }

    @MainActor
    func testOlderUnansweredQuestionRemainsVisibleWithNoReplyChannel() async throws {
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
        let confirmed = try await CodexLocalSessions.answer({ rpc }, request: request, answers: [request.questions[0].id: "A"])
        XCTAssertFalse(confirmed)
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
