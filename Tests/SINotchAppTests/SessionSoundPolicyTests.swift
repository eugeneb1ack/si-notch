import Foundation
import XCTest
@testable import SINotch
import SINotchCore

final class SessionSoundPolicyTests: XCTestCase {
    private func event(_ kind: AgentEventKind, session: String = "one", provider: String = "codex",
                       turn: String? = nil, request: String? = nil) -> AgentEvent {
        AgentEvent(sessionID: session, provider: provider, kind: kind, approvalID: request, turnID: turn)
    }

    func testOneStartAcrossIdleWorkingHooksAndObserverReplays() {
        var policy = SessionSoundPolicy()
        XCTAssertEqual(policy.consume(event(.sessionStarted), status: .idle), .sessionStart)
        XCTAssertNil(policy.consume(event(.working), status: .working))
        XCTAssertNil(policy.consume(event(.working, turn: "turn-1"), status: .working))
        XCTAssertNil(policy.consume(event(.sessionStarted, turn: "turn-1"), status: .idle))
        XCTAssertNil(policy.consume(event(.toolStarted, turn: "turn-1"), status: .working))
        XCTAssertNil(policy.consume(event(.working, turn: "turn-1"), status: .working))
    }

    func testDirectWorkingStartAndRepeatedCompletionForSameTurn() {
        var policy = SessionSoundPolicy()
        XCTAssertEqual(policy.consume(event(.working, turn: "t1"), status: .working), .sessionStart)
        XCTAssertEqual(policy.consume(event(.completed, turn: "t1"), status: .completed), .completion)
        XCTAssertNil(policy.consume(event(.working, turn: "t1"), status: .working))
        XCTAssertNil(policy.consume(event(.completed, turn: "t1"), status: .completed))
        XCTAssertEqual(policy.consume(event(.working, turn: "t2"), status: .working), .working)
        XCTAssertEqual(policy.consume(event(.completed, turn: "t2"), status: .completed), .completion)
        XCTAssertNil(policy.consume(event(.completed, turn: "t1"), status: .completed))
    }

    func testRestoredHistoryAndReconnectAreSilent() {
        var policy = SessionSoundPolicy()
        XCTAssertNil(policy.consume(event(.working, turn: "t1"), status: .working, restoring: true))
        XCTAssertNil(policy.consume(event(.sessionStarted, turn: "t1"), status: .idle))
        XCTAssertNil(policy.consume(event(.working, turn: "t1"), status: .working))
        XCTAssertNil(policy.consume(event(.completed, turn: "t1"), status: .completed, restoring: true))
        XCTAssertNil(policy.consume(event(.completed, turn: "t1"), status: .completed))
        XCTAssertNil(policy.consume(event(.working, turn: "t1"), status: .working, restoring: true))
        XCTAssertNil(policy.consume(event(.completed, turn: "t1"), status: .completed))
        XCTAssertEqual(policy.consume(event(.working, turn: "t2"), status: .working), .working)
    }

    func testRestoredWorkWithoutTurnIDStaysSilentWhenItsIdentityArrives() {
        var policy = SessionSoundPolicy()
        XCTAssertNil(policy.consume(event(.working), status: .working, restoring: true))
        XCTAssertNil(policy.consume(event(.working, turn: "same-restored-turn"), status: .working))
        XCTAssertEqual(policy.consume(event(.working, turn: "next-turn"), status: .working), .working)
    }

    func testParallelSessionsAndProvidersDoNotShareSoundIdentity() {
        var policy = SessionSoundPolicy()
        for index in 0..<12 {
            XCTAssertEqual(policy.consume(event(.working, session: "s\(index)", turn: "t1"), status: .working), .sessionStart)
        }
        XCTAssertEqual(policy.consume(event(.working, session: "s0", provider: "pi", turn: "t1"), status: .working), .sessionStart)
        let id = UUID().uuidString
        XCTAssertEqual(policy.consume(event(.working, session: id, turn: "t1"), status: .working), .sessionStart)
        XCTAssertNil(policy.consume(event(.working, session: id.lowercased(), turn: "t1"), status: .working))
    }

    func testDistinctPermissionRequestsRemainAudibleWithinOneTurn() {
        var policy = SessionSoundPolicy()
        _ = policy.consume(event(.working, turn: "t1"), status: .working)
        XCTAssertEqual(policy.consume(event(.waiting, turn: "t1"), status: .waiting), .attention)
        XCTAssertNil(policy.consume(event(.approvalRequested, turn: "t1", request: "r1"), status: .approval))
        XCTAssertNil(policy.consume(event(.approvalRequested, turn: "t1", request: "r1"), status: .approval))
        XCTAssertEqual(policy.consume(event(.approvalRequested, turn: "t1", request: "r2"), status: .approval), .attention)
        XCTAssertNil(policy.consume(event(.waiting, turn: "t1"), status: .waiting))
    }

    func testDesktopQuestionsHaveTheirOwnSoundIdentityInsideOneTurn() {
        var policy = SessionSoundPolicy()
        func question(_ id: String, restoring: Bool = false) -> EventSoundPlayer.Cue? {
            var input = event(.waiting, turn: "same")
            input.attentionRequestID = id
            return policy.consume(input, status: .waiting, restoring: restoring)
        }
        XCTAssertNil(question("restored", restoring: true))
        XCTAssertNil(question("restored"))
        XCTAssertEqual(question("first"), .attention)
        XCTAssertNil(question("first"))
        XCTAssertEqual(question("second"), .attention)
        XCTAssertNil(question("first"))
    }

    func testASeparateUnidentifiedWaitAfterWorkIsAudibleButSubmissionIsNot() {
        var policy = SessionSoundPolicy()
        XCTAssertEqual(policy.consume(event(.waiting), status: .waiting), .attention)
        XCTAssertNil(policy.consume(event(.waiting), status: .waiting))
        _ = policy.consume(event(.working), status: .working)
        XCTAssertEqual(policy.consume(event(.waiting), status: .waiting), .attention)
        var submitted = event(.waiting, session: "other")
        submitted.id = "interaction-submitted:receipt"
        XCTAssertNil(policy.consume(submitted, status: .waiting))
    }

    func testAnonymousHarnessCanStartAnotherTurnWithoutRepeatingSessionStart() {
        var policy = SessionSoundPolicy()
        XCTAssertEqual(policy.consume(event(.sessionStarted, provider: "pi"), status: .idle), .sessionStart)
        XCTAssertNil(policy.consume(event(.working, provider: "pi"), status: .working))
        XCTAssertEqual(policy.consume(event(.completed, provider: "pi"), status: .completed), .completion)
        XCTAssertEqual(policy.consume(event(.working, provider: "pi"), status: .working), .working)
        XCTAssertNil(policy.consume(event(.toolFinished, provider: "pi"), status: .working))
        XCTAssertEqual(policy.consume(event(.completed, provider: "pi"), status: .completed), .completion)
    }

    func testFirstTerminalOutcomeIsNotAnnouncedAgainByAnotherObserver() {
        var policy = SessionSoundPolicy()
        _ = policy.consume(event(.working, turn: "t1"), status: .working)
        XCTAssertEqual(policy.consume(event(.failed, turn: "t1"), status: .failed), .failure)
        XCTAssertNil(policy.consume(event(.completed, turn: "t1"), status: .completed))
        XCTAssertNil(policy.consume(event(.failed, turn: "t1"), status: .failed))
    }

    func testNewTurnCanBeAudibleWithoutAnIntermediateIdleState() {
        var policy = SessionSoundPolicy()
        XCTAssertEqual(policy.consume(event(.working, turn: "t1"), status: .working), .sessionStart)
        XCTAssertEqual(policy.consume(event(.working, turn: "t2"), status: .working), .working)
        XCTAssertNil(policy.consume(event(.working, turn: "t2"), status: .working))
    }

    @MainActor
    func testNamedTurnThenIDLessLivePromptStillPlaysWorkBeforeTheNextIdentifiedEvent() throws {
        let working = try XCTUnwrap(EventSoundPlayer.wavData(for: .working))
        let start = try XCTUnwrap(EventSoundPlayer.wavData(for: .sessionStart))
        let completion = try XCTUnwrap(EventSoundPlayer.wavData(for: .completion))
        for provider in ["hermes", "codex"] {
            let suite = "si-notch.sound-mixed-turn-identity." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(true, forKey: "sound")
            defaults.set(true, forKey: "soundWorking")
            defaults.set(false, forKey: "autoExpand")
            var recordings: [Data] = []
            let player = EventSoundPlayer(defaults: defaults, output: { data, _ in
                recordings.append(data)
                return true
            })
            let model = AppModel(defaults: defaults, soundPlayer: player)
            defer { model.shutdown() }

            let startTime = Date().timeIntervalSince1970 - 3
            let sessionID = provider == "hermes" ? "hermes-fixture-thread" : UUID().uuidString
            let profile = "hermes-instance-fixture"
            let origin: AgentConnection.Origin = provider == "hermes" ? .remoteUnmanaged : .local
            let turnA = UUID().uuidString, turnB = UUID().uuidString
            func normalized(_ kind: String, at offset: Double, turn: String? = nil) throws -> Data {
                var payload: [String: Any] = [
                    "provider": provider, "event": kind, "session_id": sessionID,
                    "timestamp": startTime + offset, "id": UUID().uuidString
                ]
                if let turn { payload["turn_id"] = turn }
                if provider == "hermes" {
                    payload["connection_id"] = profile
                    payload["connection_name"] = "fixture"
                }
                return try JSONSerialization.data(withJSONObject: payload)
            }
            func send(_ data: Data, disposition: String = "applied") {
                model.receive(data, origin: origin) { reply in
                    let result = try? JSONSerialization.jsonObject(with: reply) as? [String: Any]
                    XCTAssertEqual(result?["disposition"] as? String, disposition, provider)
                }
            }

            send(try normalized("agent.working", at: 0, turn: turnA))
            let originalCompletion = try normalized("agent.completed", at: 0.25, turn: turnA)
            send(originalCompletion)
            // The real adapters legally omit turn_id on a pre-LLM or prompt
            // hook. The later named event cannot make the start cue timely.
            let firstPrompt = try normalized("agent.working", at: 0.5)
            send(firstPrompt)
            XCTAssertEqual(model.store.sessions[sessionID]?.status, .working)
            XCTAssertEqual(recordings, [start, completion, working], provider)

            send(firstPrompt, disposition: "duplicate") // Hermes replays the same active ID on reconnect.
            send(originalCompletion, disposition: "duplicate")
            send(try normalized("agent.completed", at: 0.25, turn: turnA), disposition: "outOfOrder")
            // A different observer may re-emit a known completion with a new
            // event ID and receipt timestamp; the store can apply that echo.
            send(try normalized("agent.completed", at: 0.55, turn: turnA))
            send(try normalized("agent.working", at: 0.6))
            XCTAssertEqual(recordings, [start, completion, working], provider)
            send(try normalized("agent.working", at: 0.75, turn: turnB)) // same new turn hydrates
            send(try normalized("agent.working", at: 0.8))
            send(try normalized("agent.completed", at: 1, turn: turnB))
            send(try normalized("agent.working", at: 0.4, turn: turnA), disposition: "outOfOrder")
            XCTAssertEqual(recordings, [start, completion, working, completion], provider)
        }
    }

    @MainActor
    func testEmptyDesktopBootstrapPreservesSessionStartWhenWorkingSoundIsOff() throws {
        let suite = "si-notch.sound-desktop-bootstrap." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "sound")
        defaults.set(false, forKey: "soundWorking")
        defaults.set(false, forKey: "autoExpand")
        var recordings: [Data] = []
        let player = EventSoundPlayer(defaults: defaults, output: { data, _ in
            recordings.append(data)
            return true
        })
        let model = AppModel(defaults: defaults, soundPlayer: player)
        defer { model.shutdown() }

        let session = UUID().uuidString.lowercased(), turn = UUID().uuidString.lowercased()
        let base = Date()
        var feed = CodexDesktopFeed()
        func ingest(revision: Int, status: String?) throws {
            let turns: [[String: Any]] = status.map {
                [["id": turn, "status": $0, "turnStartedAtMs": 1000]]
            } ?? []
            let result = feed.consume(id: session, host: "fixture", change: [
                "type": "snapshot", "revision": revision,
                "conversationState": ["id": session, "turns": turns]
            ], now: base.addingTimeInterval(Double(revision)))
            let event = try XCTUnwrap(result.event)
            model.receiveCodexObservation(event, bootstrap: result.bootstrap)
        }

        try ingest(revision: 1, status: nil)
        XCTAssertEqual(model.store.sessions[session]?.status, .idle)
        XCTAssertTrue(recordings.isEmpty, "Restoring an empty Desktop thread must stay silent")
        try ingest(revision: 2, status: "inProgress")
        XCTAssertEqual(model.store.sessions[session]?.status, .working)
        try ingest(revision: 3, status: "completed")
        XCTAssertEqual(model.store.sessions[session]?.status, .completed)
        XCTAssertEqual(recordings, [try XCTUnwrap(EventSoundPlayer.wavData(for: .sessionStart)),
                                    try XCTUnwrap(EventSoundPlayer.wavData(for: .completion))])
    }

    @MainActor
    func testAutomaticRevealTimeoutDoesNotPlayAnUnpromptedCollapseCue() async throws {
        let suite = "si-notch.sound-auto-close." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "sound")
        defaults.set(true, forKey: "autoExpand")
        defaults.set(true, forKey: "completionReveal")
        defaults.set(false, forKey: "quiet")
        defaults.set(false, forKey: "keepOpen")
        defaults.set(2.0, forKey: "revealDwell")
        var played = 0
        let player = EventSoundPlayer(defaults: defaults, output: { _, _ in played += 1; return true })
        let model = AppModel(defaults: defaults, soundPlayer: player)
        defer { model.shutdown() }
        model.receive(try JSONEncoder().encode(event(.completed, turn: "t1"))) { _ in }
        XCTAssertTrue(model.expanded)
        XCTAssertEqual(played, 1)
        try await Task.sleep(for: .milliseconds(2250))
        XCTAssertFalse(model.expanded)
        XCTAssertEqual(played, 1)
    }

    @MainActor
    func testAppDeliveryUsesOneAudioOutputPerStartAndKeepsParallelSessions() throws {
        let suite = "si-notch.sound-delivery." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "sound")
        defaults.set(true, forKey: "soundWorking")
        defaults.set(false, forKey: "quiet")
        defaults.set(false, forKey: "autoExpand")
        var played = 0
        let player = EventSoundPlayer(defaults: defaults, output: { data, volume in
            XCTAssertGreaterThan(data.count, 44)
            XCTAssertGreaterThan(volume, 0)
            played += 1
            return true
        })
        let model = AppModel(defaults: defaults, soundPlayer: player)
        defer { model.shutdown() }
        func deliver(_ kind: AgentEventKind, id: String, session: String = "one", restore: Bool = false) throws {
            var value = event(kind, session: session, turn: "t1")
            value.id = id
            model.receive(try JSONEncoder().encode(value), suppressPresentation: restore) { _ in }
        }
        try deliver(.sessionStarted, id: "hook:start")
        try deliver(.working, id: "hook:working")
        try deliver(.working, id: "hook:working")
        try deliver(.sessionStarted, id: "file:start")
        try deliver(.working, id: "desktop:working")
        try deliver(.working, id: "snapshot:working", restore: true)
        XCTAssertEqual(played, 1)
        try deliver(.completed, id: "hook:done")
        try deliver(.working, id: "late:working")
        try deliver(.completed, id: "desktop:done")
        XCTAssertEqual(played, 2)
        for index in 0..<8 { try deliver(.working, id: "start", session: "parallel-\(index)") }
        XCTAssertEqual(played, 10)
    }
}
