import Foundation
import XCTest
import SINotchCore
@testable import SINotch

final class CodexSessionObserverTests: XCTestCase {
    func testDuplicateReceiptBeforeToolOutputDoesNotReopenQuestion() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        try append(record("response_item", ["type": "function_call", "name": "request_user_input_async", "call_id": "old"]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        _ = scanner.poll()
        let reply = #"<send_user_message_question_reply>[{"questionItemId":"[\"request_user_input_async\",\"old\",0]","question":"Q","answer":"private"}]</send_user_message_question_reply>"#
        try append(record("response_item", ["type": "message", "role": "user",
            "content": [["type": "input_text", "text": reply]]]), to: file)
        try append(record("event_msg", ["type": "user_message", "message": reply]), to: file)
        XCTAssertTrue(scanner.poll().isEmpty)
        try append(record("response_item", ["type": "function_call_output", "call_id": "old", "output": #"{"accepted":true}"#]), to: file)
        _ = scanner.poll()
        XCTAssertTrue(try XCTUnwrap(scanner.localHints().first).questions.isEmpty)

        try append(record("response_item", ["type": "function_call", "name": "request_user_input_async", "call_id": "new"]), to: file)
        try append(record("response_item", ["type": "function_call_output", "call_id": "new", "output": #"{"accepted":true}"#]), to: file)
        try append(record("event_msg", ["type": "user_message", "message": reply]), to: file)
        try append(record("response_item", ["type": "message", "role": "assistant", "phase": "commentary",
            "content": [["type": "output_text", "text": "Checking"]]]), to: file)
        _ = scanner.poll()
        XCTAssertEqual(try XCTUnwrap(scanner.localHints().first).questions.keys.sorted(), ["new"])
    }

    func testEventOnlyReplyRetiresQuestionOnNextCommand() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        try append(record("response_item", ["type": "function_call", "name": "request_user_input_async", "call_id": "ask"]), to: file)
        try append(record("response_item", ["type": "function_call_output", "call_id": "ask", "output": #"{"accepted":true}"#]), to: file)
        try append(record("event_msg", ["type": "user_message", "message": "Continue"]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        _ = scanner.poll()
        XCTAssertNotNil(try XCTUnwrap(scanner.localHints().first).questions["ask"])
        try append(record("response_item", ["type": "function_call", "name": "exec_command", "call_id": "next"]), to: file)
        _ = scanner.poll()
        XCTAssertTrue(try XCTUnwrap(scanner.localHints().first).questions.isEmpty)
    }

    func testEventOnlyReceiptsRetireOnlyAnsweredQuestionIndices() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        try append(record("response_item", ["type": "function_call", "name": "request_user_input_async", "call_id": "pair",
            "arguments": #"{"questions":[{"question":"First"},{"question":"Second"}]}"#]), to: file)
        try append(record("response_item", ["type": "function_call_output", "call_id": "pair", "output": #"{"accepted":true}"#]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        _ = scanner.poll()
        for index in [0, 0, 1] {
            let reply = #"<send_user_message_question_reply>[{"questionItemId":"[\"request_user_input_async\",\"pair\",\#(index)]","question":"Q","answer":"private"}]</send_user_message_question_reply>"#
            try append(record("event_msg", ["type": "user_message", "message": reply]), to: file)
            XCTAssertTrue(scanner.poll().isEmpty)
            let hint = try XCTUnwrap(scanner.localHints().first)
            XCTAssertEqual(hint.questions.keys.sorted(), index == 0 ? ["pair"] : [])
            XCTAssertEqual(hint.partialAnswers, index == 0 ? [#"["request_user_input_async","pair",0]"#] : [])
        }
    }

    func testAcceptedAsyncCallPersistsThroughToolsUntilItsOwnReply() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        _ = scanner.poll()
        scanner.bindLocalTurns([sessionID: .init(id: sessionID, turn: turnID, model: nil, effort: "max",
            title: nil, path: nil, requests: [], attention: nil, attentionID: nil)])
        for id in ["one", "two", "rejected"] {
            try append(record("response_item", ["type": "function_call", "name": "request_user_input_async", "call_id": id]), to: file)
            try append(record("response_item", ["type": "function_call_output", "call_id": id,
                "output": id == "rejected" ? #"{"accepted":false}"# : #"{"accepted":true}"#]), to: file)
        }
        try append(record("response_item", ["type": "function_call", "name": "exec", "call_id": "other"]), to: file)
        _ = scanner.poll()
        let hint = try XCTUnwrap(scanner.localHints().first)
        XCTAssertEqual(Set(hint.questions.keys), ["one", "two"])
        let fallback = try XCTUnwrap(CodexLocalSessions.observedQuestion(hint, previous: nil))
        XCTAssertEqual(fallback.attention, .waiting)
        XCTAssertTrue(fallback.requests.isEmpty)
        let reply = #"<send_user_message_question_reply>[{"questionItemId":"[\"request_user_input_async\",\"one\",0]","question":"Q","answer":"private"}]</send_user_message_question_reply>"#
        try append(record("response_item", ["type": "message", "role": "user", "content": [["type": "input_text", "text": reply]]]), to: file)
        try append(record("event_msg", ["type": "user_message", "message": reply]), to: file)
        XCTAssertTrue(scanner.poll().isEmpty)
        XCTAssertEqual(try XCTUnwrap(scanner.localHints().first).questions.keys.sorted(), ["two"])
        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID]), to: file)
        XCTAssertEqual(scanner.poll().first?.event.kind, .completed)
        XCTAssertTrue(scanner.localHints().isEmpty)
    }

    func testBootstrapCancellationClosesHistoryWithoutReportingSuccess() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "turn_aborted", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        let observation = try XCTUnwrap(scanner.poll().first)
        XCTAssertTrue(observation.isHistoryOnly)
        XCTAssertEqual(observation.event.kind, .sessionEnded)
        XCTAssertEqual(observation.event.turnID, turnID)
        XCTAssertNil(observation.event.historyItems)
    }

    func testBootstrapCompletionIsHistoryOnlyAndContainsNoConversationText() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        // The start may be outside the bounded tail; the explicit turn ID is
        // sufficient to reconcile an existing archive record, never live state.
        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID,
            "last_agent_message": "PRIVATE_OLD_REPLY"]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        let observations = scanner.poll()
        XCTAssertEqual(observations.count, 1)
        let observation = try XCTUnwrap(observations.first)
        XCTAssertTrue(observation.isBootstrap)
        XCTAssertTrue(observation.isHistoryOnly)
        XCTAssertEqual(observation.event.kind, .completed)
        XCTAssertEqual(observation.event.turnID, turnID)
        XCTAssertNil(observation.event.historyItems)
        XCTAssertNil(observation.event.message)
        XCTAssertNil(observation.event.firstPrompt)
        XCTAssertTrue(scanner.poll().isEmpty)
    }

    private let sessionID = "11111111-1111-4111-8111-111111111111"
    private let turnID = "22222222-2222-4222-8222-222222222222"

    private func fixture() throws -> (root: URL, file: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("si-notch-codex-observer-\(UUID().uuidString)", isDirectory: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day], from: Date())
        let directory = root.appendingPathComponent(String(format: "%04d/%02d/%02d",
            parts.year!, parts.month!, parts.day!), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (root, directory.appendingPathComponent("rollout-test.jsonl"))
    }

    private func record(_ type: String, _ payload: [String: Any], at date: Date = Date()) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var data = try JSONSerialization.data(withJSONObject: [
            "timestamp": formatter.string(from: date), "type": type, "payload": payload
        ], options: [.sortedKeys])
        data.append(10)
        return data
    }

    private func append(_ data: Data, to file: URL) throws {
        if !FileManager.default.fileExists(atPath: file.path) {
            try data.write(to: file)
        } else {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        }
    }

    private func metadata(_ source: Any = "cli") throws -> Data {
        try record("session_meta", ["id": sessionID, "cwd": "/tmp/example-project", "source": source])
    }

    func testRichRolloutIncludesTaskAndPublicAssistantMessage() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try append(metadata("vscode"), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now), to: file)
        try append(record("response_item", ["type": "message", "role": "user", "content": [["type": "input_text", "text": "Fix clipping"]]], at: now), to: file)
        try append(record("response_item", ["type": "message", "role": "assistant", "phase": "commentary", "content": [["type": "output_text", "text": "Checking window geometry"]]], at: now), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        let event = scanner.poll(now: now).first?.event
        XCTAssertEqual(event?.title, "Fix clipping")
        XCTAssertEqual(event?.message, "Checking window geometry")
    }

    func testNewRolloutHistorySelectsCommandsAndPublicRepliesWithoutOutputOrAnalysis() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        _ = scanner.poll()
        try append(record("response_item", ["type": "message", "id": "user", "role": "user", "content": [["type": "input_text", "text": "Check the panel"]]]), to: file)
        try append(record("response_item", ["type": "function_call", "name": "exec_command", "call_id": "call_1", "arguments": "{\"cmd\":\"swift test\",\"output\":\"PRIVATE_ARGUMENT\"}"]), to: file)
        try append(record("response_item", ["type": "function_call_output", "call_id": "call_1", "output": "PRIVATE_OUTPUT"]), to: file)
        try append(record("response_item", ["type": "message", "id": "analysis", "role": "assistant", "phase": "analysis", "content": [["type": "output_text", "text": "PRIVATE_REASONING"]]]), to: file)
        try append(record("response_item", ["type": "message", "id": "reply", "role": "assistant", "phase": "final_answer", "content": [["type": "output_text", "text": "Panel checked"]]]), to: file)
        let events = scanner.poll().map(\.event)
        XCTAssertEqual(events.flatMap { $0.historyItems ?? [] }.map(\.text), ["Check the panel", "swift test", "Panel checked"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(events), as: UTF8.self).contains("PRIVATE"))
    }

    func testActiveBootstrapAndCompletionContainNoConversationText() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now), to: file)
        try append(record("event_msg", ["type": "token_count", "secret": "PRIVATE_PROMPT"], at: now), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)

        let initial = scanner.poll(now: now)
        XCTAssertEqual(initial.count, 1)
        XCTAssertEqual(initial.first?.event.kind, .working)
        XCTAssertEqual(initial.first?.event.provider, "codex")
        XCTAssertEqual(initial.first?.event.sessionID, sessionID)
        XCTAssertEqual(initial.first?.event.projectPath, "/tmp/example-project")
        XCTAssertEqual(initial.first?.isBootstrap, true)
        XCTAssertNil(initial.first?.event.message)
        XCTAssertNil(initial.first?.event.firstPrompt)
        XCTAssertNil(initial.first?.event.targetURL)
        XCTAssertNoThrow(try initial.first?.event.validate())
        XCTAssertTrue(scanner.poll(now: now).isEmpty)

        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID,
            "last_agent_message": "PRIVATE_RESPONSE"], at: now), to: file)
        let completed = scanner.poll(now: now)
        XCTAssertEqual(completed.map(\.event.kind), [.completed])
        XCTAssertEqual(completed.first?.isBootstrap, false)
        XCTAssertNil(completed.first?.event.message)
        XCTAssertFalse(String(data: try JSONEncoder().encode(completed[0].event), encoding: .utf8)!
            .contains("PRIVATE_RESPONSE"))
        XCTAssertTrue(scanner.poll(now: now).isEmpty)
    }

    @MainActor
    func testNewRolloutDiscoveredWithFirstTurnPlaysSessionStartExactlyOnce() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        XCTAssertTrue(scanner.poll(now: now.addingTimeInterval(-2)).isEmpty)
        try append(metadata("vscode"), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now), to: file)

        let suite = "si-notch.sound-new-rollout." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "sound")
        defaults.set(false, forKey: "soundWorking")
        var played: [Data] = []
        let player = EventSoundPlayer(defaults: defaults, output: { data, _ in played.append(data); return true })
        let model = AppModel(defaults: defaults, soundPlayer: player)
        defer { model.shutdown() }

        let observation = try XCTUnwrap(scanner.poll(now: now, changedPaths: [file]).first)
        model.receiveCodexObservation(observation.event, bootstrap: observation.isBootstrap)
        let start = try XCTUnwrap(EventSoundPlayer.wavData(for: .sessionStart))
        XCTAssertEqual(played, [start])
        model.receiveCodexObservation(observation.event, bootstrap: observation.isBootstrap)
        let hook = AgentEvent(sessionID: sessionID, provider: "codex", kind: .working,
                              timestamp: now.addingTimeInterval(1), id: "codex-hook-fixture")
        model.receive(try JSONEncoder().encode(hook)) { _ in }
        XCTAssertEqual(played, [start])

        var restarted = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        XCTAssertTrue(try XCTUnwrap(restarted.poll(now: now).first).isBootstrap)
    }

    func testCompletedHistoryIsNotReplayed() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll().isEmpty)
    }

    func testResumedSessionInOldDateDirectoryIsDiscovered() throws {
        let (root, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("2025/01/02")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("rollout-resumed.jsonl")
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertEqual(scanner.poll().map(\.event.sessionID), [sessionID])
        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID]), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.completed])
    }

    func testResumedRolloutRecoversEffortAndQuestionWithoutFileNotification() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(), old = now.addingTimeInterval(-3600)
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": UUID().uuidString], at: old), to: file)
        try append(record("turn_context", ["effort": "ultra"], at: old), to: file)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        _ = scanner.poll(now: old)
        _ = scanner.poll(now: now.addingTimeInterval(-65), changedPaths: [])
        XCTAssertTrue(scanner.localHints().isEmpty)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now), to: file)
        try append(record("turn_context", ["turn_id": turnID, "effort": "xhigh"], at: now), to: file)
        try append(record("response_item", ["type": "function_call", "name": "request_user_input_async", "call_id": "ask"], at: now), to: file)
        try append(record("response_item", ["type": "function_call_output", "call_id": "ask", "output": #"{"accepted":true}"#], at: now), to: file)
        let events = scanner.poll(now: now, changedPaths: [])
        XCTAssertEqual(events.last?.event.reasoningEffort, "xhigh")
        let recovered = try XCTUnwrap(scanner.localHints(now: now).first)
        XCTAssertEqual(recovered.turnID, turnID)
        XCTAssertEqual(Array(recovered.questions.keys), ["ask"])
        XCTAssertTrue(scanner.poll(now: now.addingTimeInterval(1), changedPaths: []).isEmpty)
    }

    func testNewTurnCannotInheritPreviousEffortWhileMetadataIsDelayed() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = UUID().uuidString
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": old]), to: file)
        try append(record("turn_context", ["turn_id": old, "effort": "ultra"]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        var store = SessionStore()
        for item in scanner.poll() { store.apply(item.event) }
        XCTAssertEqual(store.sessions[sessionID]?.reasoningEffort, "ultra")
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        try append(record("turn_context", ["turn_id": old, "effort": "ultra"]), to: file)
        for item in scanner.poll() { store.apply(item.event) }
        XCTAssertEqual(store.sessions[sessionID]?.turnID, turnID)
        XCTAssertNil(store.sessions[sessionID]?.reasoningEffort)
        try append(record("turn_context", ["turn_id": turnID, "effort": "xhigh"]), to: file)
        for item in scanner.poll() { store.apply(item.event) }
        XCTAssertEqual(store.sessions[sessionID]?.reasoningEffort, "xhigh")
    }

    func testHookWakesOnlyVerifiedRolloutsBeforePeriodicDiscovery() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        let now = Date()
        try append(metadata(), to: file)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: file.path)
        XCTAssertTrue(scanner.poll(now: now.addingTimeInterval(-3)).isEmpty)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now), to: file)
        let other = file.deletingLastPathComponent().appendingPathComponent("rollout-background.jsonl")
        try append(record("session_meta", ["id": UUID().uuidString, "source": ["subagent": "other"]]), to: other)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now), to: other)
        XCTAssertTrue(scanner.poll(now: now, changedPaths: []).isEmpty)
        scanner.markHookObserved(sessionID: sessionID)
        XCTAssertEqual(scanner.poll(now: now, changedPaths: []).map(\.event.sessionID), [sessionID])
        XCTAssertEqual(scanner.localHints(now: now).map(\.sessionID), [sessionID])
    }

    func testLargeAppendPreservesActiveTurnMetadataAndPendingQuestion() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        try append(record("turn_context", ["turn_id": turnID, "effort": "xhigh"]), to: file)
        try append(record("response_item", ["type": "function_call", "name": "request_user_input_async", "call_id": "ask"]), to: file)
        try append(record("response_item", ["type": "function_call_output", "call_id": "ask", "output": #"{"accepted":true}"#]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        _ = scanner.poll()
        try append(Data(repeating: 120, count: 5 * 1024 * 1024) + Data([10]), to: file)
        try append(record("response_item", ["type": "function_call", "name": "exec", "call_id": "tool"]), to: file)
        let observations = (0..<3).flatMap { _ in scanner.poll(changedPaths: []) }
        XCTAssertEqual(observations.last?.event.reasoningEffort, "xhigh")
        let hint = try XCTUnwrap(scanner.localHints().first)
        XCTAssertEqual(hint.turnID, turnID)
        XCTAssertEqual(Array(hint.questions.keys), ["ask"])
        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID]), to: file)
        XCTAssertEqual(scanner.poll(changedPaths: []).map(\.event.kind), [.completed])
        XCTAssertTrue(scanner.localHints().isEmpty)
    }

    func testParallelSessionsDoNotLoseLeastRecentlyModifiedTurn() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var expected = Set<String>()
        for index in 0..<20 {
            let id = UUID().uuidString
            expected.insert(id)
            let target = file.deletingLastPathComponent().appendingPathComponent("rollout-\(index).jsonl")
            try append(record("session_meta", ["id": id, "source": "cli"]), to: target)
            try append(record("event_msg", ["type": "task_started", "turn_id": UUID().uuidString]), to: target)
        }
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertEqual(Set(scanner.poll().map(\.event.sessionID)), expected)
    }

    func testFileEventsDiscoverResumedOldSessionAfterInitialScan() throws {
        let (root, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("2025/01/02")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("rollout-event.jsonl")
        try append(metadata(), to: file)
        let queue = DispatchQueue(label: "si-notch.rollout-events-test")
        let watcher = CodexRolloutWatcher(root: root, queue: queue)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        queue.sync {
            XCTAssertTrue(watcher.start())
            XCTAssertTrue(scanner.poll(changedPaths: watcher.takeChanges()).isEmpty)
        }
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        let discovered = expectation(description: "old session append delivered through FSEvents")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.05)
        timer.setEventHandler {
            if let event = scanner.poll(changedPaths: watcher.takeChanges()).first?.event {
                XCTAssertEqual(event.sessionID, self.sessionID)
                timer.cancel()
                discovered.fulfill()
            }
        }
        timer.resume()
        wait(for: [discovered], timeout: 4)
        queue.sync { timer.cancel(); watcher.stop() }
    }

    func testChangedPathsCannotEscapeRootOrFollowSymlinkDirectories() throws {
        let (root, _) = try fixture(), (outside, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        let directory = outside.appendingPathComponent("01/02")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent("rollout-test.jsonl")
        try append(metadata(), to: target)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: target)
        let link = root.appendingPathComponent("2025")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll(changedPaths: [target, link.appendingPathComponent("01/02/rollout-test.jsonl")]).isEmpty)
        XCTAssertTrue(scanner.poll().isEmpty)
    }

    func testNullParentDoesNotHideRootSession() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(record("session_meta", ["id": sessionID, "source": "cli", "parent_thread_id": NSNull()]), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertEqual(scanner.poll().map(\.event.sessionID), [sessionID])
    }

    func testBatchedTurnBoundariesRetainSourceOrderAndTimes() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll().isEmpty)
        let now = Date(), nextTurn = UUID().uuidString
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now.addingTimeInterval(-3)), to: file)
        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID], at: now.addingTimeInterval(-2)), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": nextTurn], at: now.addingTimeInterval(-1)), to: file)
        let events = scanner.poll(now: now).map(\.event).sorted { $0.timestamp < $1.timestamp }
        XCTAssertEqual(events.map(\.kind), [.working, .completed, .working])
        XCTAssertEqual(events.map(\.turnID), [turnID, turnID, nextTurn])
        for (index, event) in events.enumerated() {
            XCTAssertEqual(event.timestamp.timeIntervalSince1970, now.addingTimeInterval(Double(index - 3)).timeIntervalSince1970, accuracy: 0.002)
        }
    }

    func testNativeWorkOriginatorIsForwardedWithoutGuessingFromPrompt() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(record("session_meta", ["id": sessionID, "source": "vscode", "originator": "codex_work_desktop"]), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertEqual(scanner.poll().first?.event.isWorkSession, true)
        XCTAssertNil(CodexSessionOrigin.isWork(originator: "my_work_integration"))
        XCTAssertEqual(CodexSessionOrigin.isWork(originator: "Codex Desktop"), false)
    }

    func testBootstrapInsideOversizedLineDiscardsItsSuffixOnNextPoll() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(Data(repeating: 120, count: 4 * 1024 * 1024 + 1), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll().isEmpty)
        // Valid JSON on its own, but still part of the unterminated record.
        try append(record("event_msg", ["type": "task_started", "turn_id": UUID().uuidString]), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.turnID), [turnID])
    }

    func testOversizedSplitLineDoesNotConsumeFollowingPartialRecord() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.working])
        for count in [240 * 1024, 32 * 1024, 32 * 1024] {
            try append(Data(repeating: 120, count: count), to: file)
            XCTAssertTrue(scanner.poll().isEmpty)
        }
        let done = try record("event_msg", ["type": "task_complete", "turn_id": turnID])
        try append(done, to: file) // Suffix of the discarded line.
        try append(Data(done.prefix(30)), to: file)
        XCTAssertTrue(scanner.poll().isEmpty)
        try append(Data(done.dropFirst(30)), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.completed])
        XCTAssertTrue(scanner.poll().isEmpty)
    }

    func testIncrementalToolsAndPartialCompletion() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll().isEmpty)

        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.working])
        try append(record("response_item", ["type": "function_call", "name": "exec_command",
            "call_id": "call_1", "arguments": "PRIVATE_COMMAND" ]), to: file)
        let start = scanner.poll()
        XCTAssertEqual(start.map(\.event.kind), [.toolStarted])
        XCTAssertEqual(start.first?.event.toolName, "exec_command")
        XCTAssertNil(start.first?.event.message)
        try append(record("response_item", ["type": "function_call_output", "call_id": "call_1",
            "output": "PRIVATE_OUTPUT"]), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.toolFinished])

        let completion = try record("event_msg", ["type": "task_complete", "turn_id": turnID])
        try append(Data(completion.prefix(completion.count / 2)), to: file)
        XCTAssertTrue(scanner.poll().isEmpty)
        try append(Data(completion.dropFirst(completion.count / 2)), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.completed])
    }

    func testSubagentAndUnsafeCallIdentifierAreIgnored() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(["subagent": ["parent_thread_id": sessionID]]), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll().isEmpty)

        try FileManager.default.removeItem(at: file)
        try append(metadata(), to: file)
        XCTAssertTrue(scanner.poll().isEmpty)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.working])
        try append(record("response_item", ["type": "function_call", "name": "exec_command",
            "call_id": "bad id", "arguments": "ignored"]), to: file)
        XCTAssertTrue(scanner.poll().isEmpty)
    }

    func testNativeInternalRolloutsAreIgnoredButCustomIntegrationsAreObserved() throws {
        for source in [["internal": "memory_consolidation"], ["internal": "guardian"], ["custom": "integration"]] {
            let (root, file) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            try append(metadata(source), to: file)
            try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
            var scanner = CodexRolloutScanner(sessionsRoot: root)
            let events = scanner.poll().map(\.event)
            if source["custom"] != nil {
                XCTAssertEqual(events.count, 1)
                XCTAssertEqual(events.first?.isInternalSession, false)
            } else { XCTAssertTrue(events.isEmpty) }
        }
    }

    func testSilenceMovesWorkingSessionIdleUntilFreshActivity() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: now), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.working])
        let later = now.addingTimeInterval(15 * 60 + 1)
        XCTAssertEqual(scanner.poll(now: later).map(\.event.kind), [.sessionStarted])
        XCTAssertTrue(scanner.poll(now: later).isEmpty)
        try append(record("event_msg", ["type": "token_count"], at: later), to: file)
        XCTAssertEqual(scanner.poll(now: later).map(\.event.kind), [.working])
    }

    func testOldActiveTurnBecomesVisibleOnlyOnFreshActivity() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID],
            at: now.addingTimeInterval(-10 * 60)), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll(now: now).isEmpty)
        try append(record("event_msg", ["type": "token_count"], at: now), to: file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.working])
    }

    func testAbortAndCancellationClearBusyWithoutCompletion() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll().isEmpty)
        for terminal in ["turn_aborted", "turn_cancelled"] {
            try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
            XCTAssertEqual(scanner.poll().map(\.event.kind), [.working])
            try append(record("event_msg", ["type": terminal, "turn_id": turnID,
                "reason": "interrupted"]), to: file)
            let result = scanner.poll()
            XCTAssertEqual(result.map(\.event.kind), [.sessionStarted])
            XCTAssertFalse(result.contains { $0.event.kind == .completed })
            XCTAssertTrue(scanner.poll().isEmpty)
        }
    }

    func testLiveCancellationClosesTheExactArchivedTurnWithoutEndingTheConversation() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(metadata(), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root, includeContent: true)
        XCTAssertTrue(scanner.poll().isEmpty)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID]), to: file)
        XCTAssertEqual(scanner.poll().map(\.event.kind), [.working])
        try append(record("event_msg", ["type": "turn_cancelled", "turn_id": turnID]), to: file)
        let result = scanner.poll()
        let terminal = try XCTUnwrap(result.first(where: \.isHistoryOnly))
        XCTAssertEqual(terminal.event.kind, .sessionEnded)
        XCTAssertEqual(terminal.event.turnID, turnID)
        XCTAssertNil(terminal.event.historyItems)
        XCTAssertEqual(result.filter { !$0.isHistoryOnly }.map(\.event.kind), [.sessionStarted])
        XCTAssertTrue(scanner.poll().isEmpty)
    }

    func testFreshToolMakesOldTurnVisibleSoCompletionCanClearIt() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try append(metadata(), to: file)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID],
            at: now.addingTimeInterval(-10 * 60)), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll(now: now).isEmpty)
        try append(record("response_item", ["type": "function_call", "name": "exec_command",
            "call_id": "call_fresh", "arguments": "PRIVATE_COMMAND"], at: now), to: file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.toolStarted])
        try append(record("event_msg", ["type": "task_complete", "turn_id": turnID], at: now), to: file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.completed])
    }

    func testIDlessAbortRequiresTimestampAtOrAfterCurrentTurnStart() throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let started = now.addingTimeInterval(-30)
        try append(metadata(), to: file)
        var scanner = CodexRolloutScanner(sessionsRoot: root)
        XCTAssertTrue(scanner.poll(now: now).isEmpty)
        try append(record("event_msg", ["type": "task_started", "turn_id": turnID], at: started), to: file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.working])

        try append(record("event_msg", ["type": "turn_aborted"],
            at: started.addingTimeInterval(-1)), to: file)
        XCTAssertTrue(scanner.poll(now: now).isEmpty)
        try append(record("event_msg", ["type": "turn_aborted", "turn_id": UUID().uuidString],
            at: now), to: file)
        XCTAssertTrue(scanner.poll(now: now).isEmpty)
        try append(record("event_msg", ["type": "turn_aborted", "turn_id": NSNull()],
            at: now), to: file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.sessionStarted])

        let nextTurn = UUID().uuidString
        try append(record("event_msg", ["type": "task_started", "turn_id": nextTurn], at: now), to: file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.working])
        try append(record("event_msg", ["type": "turn_cancelled"], at: now), to: file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.sessionStarted])
    }
}
