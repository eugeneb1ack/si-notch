import Foundation
import XCTest
import SINotchCore
@testable import SINotch

final class PiRoamIntegrationTests: XCTestCase {
    private let sessionID = "pi-roam:fixture:\(UUID()):1"

    @MainActor
    private func makeModel() throws -> AppModel {
        let suite = "si-notch.roam-integration.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "autoExpand")
        defaults.set(false, forKey: "sound")
        defaults.set(true, forKey: "historyEnabled")
        defaults.set("/fixture/missing", forKey: CodexBinaryLocator.preferenceKey)
        return AppModel(defaults: defaults)
    }

    private func observation(_ kind: AgentEventKind) -> AgentEvent {
        AgentEvent(sessionID: sessionID, provider: "pi-roam", kind: kind, id: "pi-roam:\(UUID())",
            title: "Fixture project", message: "Fixture reply", usage: AgentUsage(inputTokens: 9, outputTokens: 4),
            terminalBundleID: PiRoamSource.bundleID, turnID: "31")
    }

    @MainActor
    func testOptInControlsRoamCardsWithoutHidingOrdinaryPi() throws {
        let model = try makeModel()
        defer { model.shutdown() }
        model.receive(try JSONEncoder().encode(AgentEvent(sessionID: "cli", provider: "pi", kind: .working))) { _ in }
        var event = observation(.approvalRequested)
        let request = UUID().uuidString
        event.attentionRequestID = request
        let update = PiRoamUpdate(state: .ready, events: [event], childReplies: [sessionID: ["8": "Fixture child"]],
            requestDeadlines: [request: Date().addingTimeInterval(60)])
        model.receiveRoam(update)
        XCTAssertEqual(model.piRoamState, .disabled)
        XCTAssertEqual(model.sessions.map(\.id), ["cli"])
        XCTAssertTrue(model.piRoamChildReplies.isEmpty)

        model.defaults.set(true, forKey: "piRoamAutoDetect")
        model.receiveRoam(update)
        let session = try XCTUnwrap(model.store.sessions[sessionID])
        let card = SessionCardContent(session: session)
        XCTAssertEqual(card.providerName, "Pi Roam")
        XCTAssertEqual(ProviderArtwork.badgeID(for: card.providerID), HarnessKind.piRoam.id)
        XCTAssertEqual(model.liveSessionCounts, LiveSessionCounts(working: 1, attention: 1,
            needsApproval: true, provider: .piRoam))
        XCTAssertTrue(model.interactions(for: sessionID).isEmpty)
        XCTAssertEqual(model.piRoamChildReplies[sessionID]?["8"], "Fixture child")

        // The worker may finish an in-flight read after opt-out.
        model.defaults.set(false, forKey: "piRoamAutoDetect")
        model.receiveRoam(update)
        XCTAssertEqual(model.sessions.map(\.id), ["cli"])
        XCTAssertEqual(model.liveSessionCounts.provider, .pi)
        XCTAssertNil(model.attentionIdentity(sessionID))
        XCTAssertTrue(model.piRoamChildReplies.isEmpty)
        XCTAssertNil(model.activity[sessionID])
    }

    @MainActor
    func testLivePreviewsStayOutOfHistoryAndUsageJournals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("roam-journals-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let history = root.appendingPathComponent("History"), usage = root.appendingPathComponent("Usage")
        let control = AgentEvent(sessionID: "cli", provider: "pi", kind: .completed, message: "Retained", turnID: "31")
        let payload = try JSONEncoder().encode(control)
        let model = try makeModel()
        model.defaults.set(true, forKey: "piRoamAutoDetect")
        // Start only the stores, never the live observers or discovery.
        model.history.start(directory: history)
        model.usage.start(directory: usage, roots: [])
        let work = PiRoamWork(task: "Fixture task", step: "tools", lastTool: "read", child: nil)
        model.receiveRoam(PiRoamUpdate(state: .ready, events: [observation(.working)], work: [sessionID: work]))
        XCTAssertEqual(model.piRoamWork[sessionID], work)
        model.receiveRoam(PiRoamUpdate(state: .ready, events: [observation(.completed)]))
        XCTAssertNil(model.piRoamWork[sessionID])
        XCTAssertEqual(model.store.sessions[sessionID]?.lastMessage, "Fixture reply")
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .completed)
        model.receive(payload) { _ in }
        model.shutdown()

        // Reopen after both queues drain. The ordinary Pi event proves both stores wrote successfully.
        let archive = try HistoryStore(directory: history, policy: .init())
        XCTAssertEqual(archive.ordered.map(\.provider), ["pi"])
        let journal = try UsageStore(directory: usage, roots: [])
        XCTAssertEqual(journal.sessions.map(\.sessionID), ["cli"])
    }

    @MainActor
    func testExpiredObservationCannotReopenAttentionAfterDeliveryDelay() throws {
        let model = try makeModel()
        defer { model.shutdown() }
        model.defaults.set(true, forKey: "piRoamAutoDetect")
        let request = UUID().uuidString
        var event = observation(.waiting)
        event.attentionRequestID = request
        model.receiveRoam(PiRoamUpdate(state: .ready, events: [event], requestDeadlines: [request: .distantPast]))
        XCTAssertTrue(model.sessions.isEmpty)
        model.receiveRoam(PiRoamUpdate(state: .ready, events: [event]))
        XCTAssertTrue(model.sessions.isEmpty)
        XCTAssertNil(model.attentionIdentity(sessionID))
        XCTAssertTrue(model.pending.isEmpty)
    }

    @MainActor
    func testObservationAndOptOutCannotDisplacePendingHook() throws {
        let model = try makeModel()
        defer { model.shutdown() }
        model.defaults.set(true, forKey: "piRoamAutoDetect")
        let request: [String: Any] = ["session_id": sessionID, "provider": "pi-roam", "event": "approval.request",
            "await_response": true, "request_id": "hook", "response_timeout": 60]
        var replies: [Data] = []
        model.receive(try JSONSerialization.data(withJSONObject: request)) { replies.append($0) }
        let original = try XCTUnwrap(model.pending[sessionID])
        model.receiveRoam(PiRoamUpdate(state: .ready, events: [observation(.completed)], dismissed: [sessionID]))
        model.defaults.set(false, forKey: "piRoamAutoDetect")
        model.receiveRoam(PiRoamUpdate(state: .disabled))
        XCTAssertEqual(model.pending[sessionID]?.token, original.token)
        XCTAssertEqual(model.pending[sessionID]?.expiresAt, original.expiresAt)
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .approval)
        XCTAssertTrue(replies.isEmpty)
    }
}
