import Foundation
import SINotchCore
import XCTest
@testable import SINotch

final class CodexInteractionTests: XCTestCase {
    private let session = "11111111-2222-4333-8444-555555555555"
    private let owner = "00112233-4455-6677-8899-aabbccddeeff"
    private let turn = "turn-a"
    private func snapshot(_ items: [[String: Any]] = [], requests: [[String: Any]] = [], revision: Int = 1) -> [String: Any] {
        ["type": "snapshot", "revision": revision, "conversationState": ["id": session, "cwd": "/tmp/test",
            "turns": [["turnId": turn, "status": "inProgress", "turnStartedAtMs": 1000, "items": items]], "requests": requests]]
    }
    private func question() -> [String: Any] {
        ["type": "agentMessage", "id": "question-call", "questions": [["title": "Which option?", "options": ["First", "Second"]]]]
    }
    private func approval(decisions: [Any] = ["accept", "acceptForSession", "decline", "cancel"]) -> [String: Any] {
        ["id": 42, "method": "item/commandExecution/requestApproval", "params": ["threadId": session, "turnId": turn,
            "itemId": "command-1", "command": "printf test", "availableDecisions": decisions, "proposedExecpolicyAmendment": ["printf", "test"]]]
    }
    func testAsyncQuestionOptionsAndExactResponseIdentity() throws {
        var state = CodexInteractionState()
        XCTAssertTrue(state.apply(snapshot([question()])))
        let request = try XCTUnwrap(state.requests(sessionID: session).first)
        let question = try XCTUnwrap(request.questions.first)
        XCTAssertEqual(question.options, ["First", "Second"])
        XCTAssertEqual(question.id, "[\"request_user_input_async\",\"question-call\",0]")
        XCTAssertNil(request.response(action: nil, answers: [:]))
        XCTAssertNil(request.response(action: nil, answers: ["other": "First"]))
        let reply = try XCTUnwrap(request.response(action: nil, answers: [question.id: "Second"]))
        XCTAssertEqual(reply.method, "thread-follower-steer-turn")
        let input = try XCTUnwrap(reply.params["input"] as? [[String: Any]])
        XCTAssertEqual(CodexDesktopState.replyQuestionIDs(input[0]["text"] as? String ?? ""), [question.id])
        XCTAssertEqual(reply.params["conversationId"] as? String, session)
        XCTAssertNil(reply.params["permissionProfileId"])
    }
    func testCustomAnswersWithOptionsRespectUTF8LimitAndPreserveNewlines() throws {
        var state = CodexInteractionState()
        state.apply(snapshot([question()]))
        let request = try XCTUnwrap(state.requests(sessionID: session).first)
        let id = try XCTUnwrap(request.questions.first).id
        for value in ["Мой вариант 🐱\nВторая строка", String(repeating: "я", count: 6000)] {
            XCTAssertTrue(request.presentation.accepts(answers: [id: value]))
            let reply = try XCTUnwrap(request.response(action: nil, answers: [id: value]))
            let input = try XCTUnwrap(reply.params["input"] as? [[String: Any]])
            let text = try XCTUnwrap(input.first?["text"] as? String)
            let json = try XCTUnwrap(text.split(separator: "\n").dropFirst().first)
            let rows = try JSONDecoder().decode([[String: String]].self, from: Data(json.utf8))
            XCTAssertEqual(rows.first?["answer"], value)
        }
        for value in ["  \n ", String(repeating: "я", count: 6001)] {
            XCTAssertFalse(request.presentation.accepts(answers: [id: value]))
            XCTAssertNil(request.response(action: nil, answers: [id: value]))
        }
    }

    func testAcceptedAnswerClearsQuestionButPendingAnswerDoesNot() throws {
        var state = CodexInteractionState()
        state.apply(snapshot([question()]))
        let request = try XCTUnwrap(state.requests(sessionID: session).first)
        let q = request.questions[0]
        let input = try XCTUnwrap(request.response(action: nil, answers: [q.id: "First"])?.params["input"])
        let answer: [String: Any] = ["type": "steeringUserMessage", "status": "pending", "input": input]
        state.apply(snapshot([question(), answer], revision: 2))
        XCTAssertEqual(state.requests(sessionID: session).count, 1)
        XCTAssertTrue(state.apply(["type": "patches", "baseRevision": 2, "revision": 3,
            "patches": [["op": "replace", "path": ["turns", 0, "items", 1, "status"], "value": "accepted"]]]))
        XCTAssertTrue(state.requests(sessionID: session).isEmpty)
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: state.root), as: UTF8.self).contains("First\"}]}"))
    }
    func testMultiBlockAnswersClearBothAttentionAndControls() throws {
        var state = CodexInteractionState()
        var desktop = CodexDesktopState()
        state.apply(snapshot([question()]))
        let request = try XCTUnwrap(state.requests(sessionID: session).first)
        let response = try XCTUnwrap(request.response(action: nil, answers: [request.questions[0].id: "First"]))
        let input = try XCTUnwrap(response.params["input"] as? [[String: Any]])
        let blocks: [[String: Any]] = [["type": "text", "text": "Extra context"]] + input
        let replies: [[String: Any]] = [
            ["type": "steeringUserMessage", "status": "pending", "input": blocks],
            ["type": "steeringUserMessage", "status": "accepted", "input": blocks],
            ["type": "userMessage", "content": blocks]
        ]
        for (index, reply) in replies.enumerated() {
            let change = snapshot([question(), reply], revision: index + 2)
            XCTAssertTrue(state.apply(change))
            XCTAssertTrue(desktop.apply(change))
            let pending = reply["status"] as? String == "pending"
            XCTAssertEqual(state.confirmsAsyncAnswer(request), !pending)
            XCTAssertEqual(state.requests(sessionID: session).isEmpty, !pending)
            let event = try XCTUnwrap(desktop.event(sessionID: session))
            XCTAssertEqual(event.kind, pending ? .waiting : .working)
            XCTAssertEqual(event.attentionRequestID != nil, pending)
        }
    }

    func testDelayedSnapshotDoesNotRestoreQuestionForSameStreamOwner() {
        var feed = CodexDesktopFeed()
        let waiting = snapshot([question()])
        let working = snapshot(revision: 2)
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(feed.consume(id: session, host: "local", owner: owner, change: waiting, now: now).event?.kind, .waiting)
        XCTAssertEqual(feed.consume(id: session, host: "local", owner: owner, change: working, now: now).event?.kind, .working)
        let delayed = feed.consume(id: session, host: "local", owner: owner, change: waiting, now: now.addingTimeInterval(10))
        XCTAssertNil(delayed.event)
        XCTAssertFalse(delayed.accepted)
        XCTAssertFalse(delayed.needsSnapshot)
        XCTAssertFalse(feed.isFresh(session, now: now.addingTimeInterval(16)))
        // A response requires a fresh snapshot even when its revision has not changed.
        XCTAssertTrue(feed.consume(id: session, host: "local", owner: owner, change: working, now: now.addingTimeInterval(17)).accepted)
        let other = UUID().uuidString
        let delta: [String: Any] = ["type": "patches", "baseRevision": 2, "revision": 3, "patches": []]
        let switched = feed.consume(id: session, host: "local", owner: other, change: delta, now: now.addingTimeInterval(18))
        XCTAssertTrue(switched.needsSnapshot)
        XCTAssertFalse(switched.accepted)
        XCTAssertEqual(feed.consume(id: session, host: "local", owner: other, change: waiting, now: now.addingTimeInterval(18)).event?.kind, .waiting)
        _ = feed.consume(id: session, host: "local", owner: other, change: working, now: now.addingTimeInterval(19))
        feed.remove(session)
        XCTAssertEqual(feed.consume(id: session, host: "local", owner: other, change: waiting, now: now.addingTimeInterval(20)).event?.kind, .waiting)
    }
    func testAsyncQuestionCardClearsWhenAgentContinuesAfterUserReply() throws {
        var state = CodexInteractionState()
        let twoQuestions: [String: Any] = ["type": "agentMessage", "id": "question-call", "questions": [
            ["title": "Network?"], ["title": "VPN client?"]]]
        state.apply(snapshot([twoQuestions]))
        XCTAssertEqual(state.requests(sessionID: session).first?.questions.count, 2)
        let firstOnly = "<send_user_message_question_reply>[{\"questionItemId\":\"[\\\"request_user_input_async\\\",\\\"question-call\\\",0]\",\"question\":\"\",\"answer\":\"First\"}]</send_user_message_question_reply>"
        let items: [[String: Any]] = [twoQuestions,
            ["type": "userMessage", "content": [["type": "text", "text": firstOnly]]],
            ["type": "userMessage", "content": [["type": "text", "text": "A follow-up message"]]]]
        state.apply(snapshot(items, revision: 2))
        XCTAssertEqual(state.requests(sessionID: session).first?.questions.map(\.title), ["VPN client?"])
        let analysis: [String: Any] = ["type": "agentMessage", "id": "analysis", "text": "Private thought", "phase": "analysis"]
        state.apply(snapshot(items + [analysis], revision: 3))
        XCTAssertEqual(state.requests(sessionID: session).first?.questions.map(\.title), ["VPN client?"])
        state.apply(snapshot(items + [analysis, ["type": "agentMessage", "id": "continuation", "text": "Continuing", "phase": "commentary"]], revision: 4))
        XCTAssertTrue(state.requests(sessionID: session).isEmpty)
        state.apply(snapshot(items + [analysis, ["type": "agentMessage", "id": "continuation", "text": "Continuing", "phase": "commentary"],
                                      ["type": "agentMessage", "id": "new-question", "questions": [["title": "Still needed?"]]]], revision: 5))
        XCTAssertEqual(state.requests(sessionID: session).first?.questions.map(\.title), ["Still needed?"])
    }
    func testOutsideReplyFollowedByToolClearsOnlyTheOldAsyncQuestion() throws {
        var state = CodexInteractionState()
        let reply: [String: Any] = ["type": "userMessage", "content": [["type": "text", "text": "Go ahead"]]]
        let command: [String: Any] = ["type": "commandExecution", "status": "completed"]
        let resumed = [question(), command, reply, ["type": "reasoning"]]
        XCTAssertTrue(state.apply(snapshot(resumed)))
        XCTAssertEqual(state.requests(sessionID: session).count, 1)
        XCTAssertTrue(state.apply(snapshot(resumed + [command], requests: [approval()], revision: 2)))
        let remaining = state.requests(sessionID: session)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertTrue(remaining.first?.isApproval == true)
        let next: [String: Any] = ["type": "agentMessage", "id": "next", "questions": [["title": "Next?"]]]
        XCTAssertTrue(state.apply(snapshot(resumed + [command, next], revision: 3)))
        XCTAssertEqual(state.requests(sessionID: session).flatMap(\.questions).map(\.title), ["Next?"])
    }

    func testToolAloneOrUnacceptedSteeringDoesNotAnswerAQuestion() {
        for status in ["pending", "rejected", "accepted"] {
            var state = CodexInteractionState()
            let steering: [String: Any] = ["type": "steeringUserMessage", "status": status,
                "input": [["type": "text", "text": "Proceed"]]]
            let tool: [String: Any] = ["type": "mcpToolCall", "status": "inProgress"]
            XCTAssertTrue(state.apply(snapshot([question(), tool, steering, tool])))
            XCTAssertEqual(state.requests(sessionID: session).isEmpty, status == "accepted")
        }
    }

    func testApprovalOnlyOffersAdvertisedDecisionsAndExactRule() throws {
        var state = CodexInteractionState()
        let rule = ["acceptWithExecpolicyAmendment": ["execpolicy_amendment": ["printf", "test"]]]
        let unsafeRule = ["acceptWithExecpolicyAmendment": ["execpolicy_amendment": ["sh"]]]
        state.apply(snapshot(requests: [approval(decisions: ["accept", "decline", rule, unsafeRule, "approveEverything"])]))
        let request = try XCTUnwrap(state.requests(sessionID: session).first)
        XCTAssertEqual(request.actions.map(\.label), ["interaction.allowOnce", "interaction.deny", "interaction.allowRule"])
        XCTAssertNil(request.response(action: "unadvertised", answers: [:]))
        let response = try XCTUnwrap(request.response(action: request.actions[2].id, answers: [:]))
        XCTAssertEqual(response.params["requestId"] as? Int, 42)
        XCTAssertEqual(CodexInteractionState.json(response.params["decision"]!), CodexInteractionState.json(rule))
    }
    func testForeignCompletedOversizedAndUnknownRequestsFailClosed() {
        var state = CodexInteractionState()
        for change in ["turnId": "old", "threadId": "another", "command": String(repeating: "x", count: 50000)] {
            var raw = approval(), params = raw["params"] as! [String: Any]
            params[change.key] = change.value; raw["params"] = params
            state.apply(snapshot(requests: [raw]))
            XCTAssertTrue(state.requests(sessionID: session).isEmpty)
        }
        var raw = approval(); raw["completed"] = true
        state.apply(snapshot(requests: [raw])); XCTAssertTrue(state.requests(sessionID: session).isEmpty)
        raw["completed"] = false; raw["method"] = "unknown/approval"
        state.apply(snapshot(requests: [raw])); XCTAssertTrue(state.requests(sessionID: session).isEmpty)
    }
    func testProjectionExcludesPromptsReasoningOutputsAndUnrelatedPermissions() throws {
        var state = CodexInteractionState()
        var snap = snapshot([["type": "reasoning", "text": "PRIVATE REASONING"],
                             ["type": "userMessage", "content": [["type": "text", "text": "PRIVATE PROMPT"]]],
                             ["type": "commandExecution", "aggregatedOutput": "PRIVATE OUTPUT"]])
        var root = snap["conversationState"] as! [String: Any]
        root["currentPermissions"] = ["secret": "PRIVATE PERMISSIONS"]
        snap["conversationState"] = root; state.apply(snap)
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: state.root), as: UTF8.self).contains("PRIVATE"))
    }
    func testBlockingQuestionMapsAllAnswersWithoutApprovalDecisions() throws {
        var raw = approval(); raw["method"] = "item/tool/requestUserInput"
        raw["params"] = ["threadId": session, "turnId": turn, "questions": [
            ["id": "one", "question": "Choose", "options": [["label": "A", "description": "First"]]],
            ["id": "two", "question": "Explain"]]]
        var state = CodexInteractionState(); state.apply(snapshot(requests: [raw]))
        let request = try XCTUnwrap(state.requests(sessionID: session).first)
        XCTAssertEqual(request.presentation.questions[0].optionDescriptions, ["First"])
        XCTAssertNil(request.response(action: nil, answers: ["one": "A"]))
        let result = try XCTUnwrap(request.response(action: nil, answers: ["one": "A", "two": "My answer"]))
        XCTAssertEqual(result.method, "thread-follower-submit-user-input")
        XCTAssertNil(result.params["decision"])
        XCTAssertEqual((result.params["response"] as? [String: [String: [String: [String]]]])?["answers"]?["two"]?["answers"], ["My answer"])
    }

    func testBridgeRejectsWrongOwnerAndUnconfirmedAsyncCompletion() throws {
        for wrongOwner in [true, false] {
            var displayed: [CodexInteraction] = [], frames: [[String: Any]] = [], outcomes: [Bool] = []
            let bridge = CodexInteractionBridge(update: { _, value in displayed = value }, send: { frames.append($0) }, refresh: { _ in })
            bridge.connected(clientID: owner)
            bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot([question()]))
            let request = try XCTUnwrap(displayed.first)
            bridge.submit(request, action: nil, answers: [request.questions[0].id: "First"]) { outcomes.append($0) }
            bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot([question()], revision: 2))
            bridge.receive(["type": "response", "method": "thread-owner-discovery", "requestId": frames[0]["requestId"]!,
                "resultType": "success", "handledByClientId": wrongOwner ? UUID().uuidString : owner])
            if wrongOwner { XCTAssertEqual(frames.count, 1) }
            else {
                XCTAssertEqual(frames.count, 2)
                bridge.receive(["type": "response", "method": frames[1]["method"]!, "requestId": frames[1]["requestId"]!,
                    "resultType": "success", "handledByClientId": owner, "result": ["result": ["turnId": turn]]])
                bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot(revision: 3))
            }
            XCTAssertEqual(outcomes, [false])
        }
    }

    func testAcknowledgedAsyncReplyCanResolveAfterRPCTimeoutWithoutResending() throws {
        var frames: [[String: Any]] = [], displayed: [CodexInteraction] = [], outcomes: [Bool] = []
        let bridge = CodexInteractionBridge(update: { _, value in displayed = value },
            send: { frames.append($0) }, refresh: { _ in })
        let now = ProcessInfo.processInfo.systemUptime
        bridge.connected(clientID: owner)
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot([question()]), now: now)
        let request = try XCTUnwrap(displayed.first)
        let answers = [request.questions[0].id: "First"]
        bridge.submit(request, action: nil, answers: answers, now: now) { outcomes.append($0) }
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot([question()], revision: 2))
        let discovery = try XCTUnwrap(frames.first)
        bridge.receive(["type": "response", "method": "thread-owner-discovery", "requestId": discovery["requestId"]!,
            "resultType": "success", "handledByClientId": owner])
        let steer = try XCTUnwrap(frames.last)
        let params = try XCTUnwrap(steer["params"] as? [String: Any])
        let input = try XCTUnwrap(params["input"])
        bridge.receive(["type": "response", "method": steer["method"]!, "requestId": steer["requestId"]!,
            "resultType": "success", "handledByClientId": owner, "result": ["result": ["turnId": turn]]])
        bridge.tick(now: now + 15)
        XCTAssertTrue(outcomes.isEmpty)
        let accepted: [String: Any] = ["type": "steeringUserMessage", "status": "accepted", "input": input]
        bridge.consume(sessionID: session, host: "local", owner: owner,
            change: snapshot([question(), accepted], revision: 3), now: now + 16)
        XCTAssertEqual(outcomes, [true])
        XCTAssertTrue(displayed.isEmpty)
        XCTAssertEqual(frames.count, 2)
    }

    func testBridgeRevalidatesOwnerSendsOnceAndWaitsForResolution() throws {
        var frames: [[String: Any]] = [], displayed: [CodexInteraction] = []
        var refreshes = 0, outcomes: [Bool] = []
        let bridge = CodexInteractionBridge(update: { _, value in displayed = value }, send: { frames.append($0) }, refresh: { _ in refreshes += 1 })
        bridge.connected(clientID: owner)
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot(requests: [approval()]))
        let request = try XCTUnwrap(displayed.first)
        bridge.submit(request, action: request.actions[0].id, answers: [:]) { outcomes.append($0) }
        XCTAssertEqual(refreshes, 1); XCTAssertTrue(frames.isEmpty)
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot(requests: [approval()], revision: 2))
        XCTAssertEqual(frames.count, 1); XCTAssertEqual(frames[0]["method"] as? String, "thread-owner-discovery")
        bridge.receive(["type": "response", "method": "thread-owner-discovery", "requestId": frames[0]["requestId"]!, "resultType": "success", "handledByClientId": owner])
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[1]["targetClientId"] as? String, owner)
        XCTAssertEqual(frames[1]["method"] as? String, "thread-follower-command-approval-decision")
        bridge.receive(["type": "response", "method": frames[1]["method"]!, "requestId": frames[1]["requestId"]!, "resultType": "success", "handledByClientId": owner, "result": ["ok": true]])
        XCTAssertTrue(outcomes.isEmpty, "Dispatch ACK is not resolution")
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot(revision: 3))
        XCTAssertEqual(outcomes, [true]); XCTAssertTrue(displayed.isEmpty)
        bridge.submit(request, action: request.actions[0].id, answers: [:]) { outcomes.append($0) }
        XCTAssertEqual(frames.count, 2); XCTAssertEqual(outcomes, [true, false])
    }
    func testBridgeCancelsIfRequestChangesBetweenClickAndSnapshot() throws {
        var displayed: [CodexInteraction] = [], frames: [[String: Any]] = [], outcomes: [Bool] = []
        let bridge = CodexInteractionBridge(update: { _, value in displayed = value }, send: { frames.append($0) }, refresh: { _ in })
        bridge.connected(clientID: owner)
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot(requests: [approval()]))
        let request = try XCTUnwrap(displayed.first)
        bridge.submit(request, action: request.actions[0].id, answers: [:]) { outcomes.append($0) }
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot(revision: 2))
        XCTAssertEqual(outcomes, [false]); XCTAssertTrue(frames.isEmpty)
    }
    func testBridgeExpiresAndDisconnectsWithoutSendingDecision() throws {
        var displayed: [CodexInteraction] = [], frames: [[String: Any]] = [], outcomes: [Bool] = []
        let bridge = CodexInteractionBridge(update: { _, value in displayed = value }, send: { frames.append($0) }, refresh: { _ in })
        bridge.connected(clientID: owner)
        let now = ProcessInfo.processInfo.systemUptime
        bridge.consume(sessionID: session, host: "local", owner: owner, change: snapshot(requests: [approval()]), now: now)
        let request = try XCTUnwrap(displayed.first)
        bridge.submit(request, action: request.actions[0].id, answers: [:], now: now) { outcomes.append($0) }
        bridge.tick(now: now + 11)
        XCTAssertEqual(outcomes, [false]); XCTAssertTrue(frames.isEmpty)
        bridge.tick(now: now + 301); XCTAssertTrue(displayed.isEmpty)
        bridge.disconnect(); XCTAssertTrue(frames.isEmpty)
    }
}
