import Foundation
import SINotchCore
import XCTest
@testable import SINotch

final class AttentionQueueTests: XCTestCase {
    private let id = UUID().uuidString, turn = UUID().uuidString
    private let lifetime = ProcessInfo.processInfo.systemUptime + 120

    private func question(_ key: String, secret: Bool = false) -> CodexInteraction {
        CodexInteraction(id: key, sessionID: id, turnID: turn, method: "thread-follower-steer-turn",
            requestID: nil, detail: "", questions: [.init(id: "q", title: key, options: ["A", "B"],
                optionDescriptions: [], secret: secret)], actions: [], cwd: "", expiresAt: lifetime, local: true)
    }

    private func snapshot(_ requests: [CodexInteraction]) -> [String: CodexLocalSession] {
        [id: CodexLocalSession(id: id, turn: turn, model: "gpt-6.3-astra", effort: "max", title: nil,
             path: nil, requests: requests, attention: requests.isEmpty ? nil : .waiting, attentionID: requests.first?.id)]
    }

    @MainActor
    func testDeadlinesPruneOnlyTheirOwnQuestionAndDraftWithoutNeedingNewEvents() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        var first = question("first")
        first.expiresAt = lifetime - 60
        let second = question("second")
        model.receiveLocalSessions(snapshot([first, second]), bootstrap: false)
        model.rememberDraft(["q": "old"], for: first.presentation)
        model.rememberDraft(["q": "keep"], for: second.presentation)
        model.tick(at: first.expiresAt)
        XCTAssertNil(model.interactionDrafts[first.id])
        XCTAssertEqual(model.interactionDrafts[second.id]?["q"], "keep")
        XCTAssertEqual(model.attentionItems.map(\.id.requestID), [second.id])
        model.tick(at: second.expiresAt)
        XCTAssertTrue(model.attentionItems.isEmpty)
        XCTAssertTrue(model.interactionDrafts.isEmpty)
        XCTAssertEqual(model.workingCount, 1)
        XCTAssertNil(model.attentionIdentity(id))
        XCTAssertFalse(model.showingAttention)
    }

    @MainActor
    func testHookOnlyPromptsStayVisibleUntilResolvedWithoutGrantingReplyAccess() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        let providers = ["hermes", "pi"]
        for provider in providers {
            model.receive(try JSONEncoder().encode(AgentEvent(sessionID: provider, provider: provider,
                kind: .waiting, attentionRequestID: provider + "-prompt"))) { _ in }
        }
        let later = ProcessInfo.processInfo.systemUptime + 301
        model.tick(at: later)
        XCTAssertEqual(model.compactSummary.waiting, 2)
        XCTAssertEqual(Set(model.attentionItems.map(\.id.sessionID)), Set(providers))
        for provider in providers {
            XCTAssertEqual(model.attentionIdentity(provider, at: later), provider + "-prompt")
            XCTAssertTrue(model.interactions(for: provider).isEmpty)
            model.receive(try JSONEncoder().encode(AgentEvent(sessionID: provider, provider: provider,
                kind: .working))) { _ in }
            XCTAssertNil(model.attentionIdentity(provider))
        }
        XCTAssertEqual(model.compactSummary.waiting, 0)
        XCTAssertTrue(model.attentionItems.isEmpty)
    }

    @MainActor
    func testSilentObserverLosesAttentionButLiveQuestionKeepsItsOwnDeadline() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        let passive = AgentEvent(sessionID: "other", provider: "codex", kind: .waiting, attentionRequestID: "gone")
        model.receive(try JSONEncoder().encode(passive)) { _ in }
        model.receiveLocalSessions(snapshot([question("live")]), bootstrap: false)
        XCTAssertEqual(model.attentionCount, 2)
        model.tick(at: ProcessInfo.processInfo.systemUptime + 46)
        XCTAssertEqual(model.attentionItems.map(\.id.sessionID), [id])
        XCTAssertEqual(model.compactSummary.waiting, 1)
        XCTAssertEqual(model.store.sessions["other"]?.status, .idle)
    }

    @MainActor
    func testLiveQuestionSurvivesOtherToolsAndNewRequestsAreAudible() throws {
        let defaults = UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!
        var cues = 0
        let player = EventSoundPlayer(defaults: defaults) { data, _ in
            if data == EventSoundPlayer.wavData(for: .attention) { cues += 1 }
            return true
        }
        let model = AppModel(defaults: defaults, soundPlayer: player)
        defer { model.shutdown() }
        defaults.set(true, forKey: "sound")
        let start = AgentEvent(sessionID: id, provider: "codex", kind: .working,
                               modelName: "gpt-6.3-astra", reasoningEffort: "xhigh", turnID: turn)
        model.receive(try JSONEncoder().encode(start), suppressPresentation: true) { _ in }
        model.receiveLocalSessions(snapshot([]), bootstrap: true)
        let session = try XCTUnwrap(model.store.sessions[id])
        XCTAssertEqual(session.reasoningEffort, "xhigh")
        XCTAssertEqual(model.displayEffort(session), "max")
        model.activeFilter = "В работе"
        let first = question("one"), second = question("two")
        model.receiveLocalSessions(snapshot([first]), bootstrap: false)
        XCTAssertTrue(model.showingAttention)
        XCTAssertEqual(model.attentionCount, 1)
        XCTAssertEqual(cues, 1)
        model.receiveLocalSessions(snapshot([first]), bootstrap: false)
        model.receive(try JSONEncoder().encode(AgentEvent(sessionID: id, provider: "codex", kind: .toolStarted, turnID: turn))) { _ in }
        XCTAssertEqual(model.store.sessions[id]?.status, .waiting)
        XCTAssertEqual(cues, 1)
        model.receiveLocalSessions(snapshot([first, second]), bootstrap: false)
        XCTAssertEqual(model.attentionCount, 2)
        XCTAssertEqual(cues, 2)
        model.receiveLocalSessions(snapshot([second]), bootstrap: false)
        XCTAssertEqual(cues, 2)
        model.receiveLocalSessions(snapshot([]), bootstrap: false)
        XCTAssertTrue(model.attentionItems.isEmpty)
        XCTAssertEqual(model.workingCount, 1)
        XCTAssertEqual(model.activeFilter, "В работе")
    }

    @MainActor
    func testManualQueueDisappearsAfterLastAnswerAndRestoresPreviousFilter() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        model.activeFilter = "В работе"
        model.search = "api"
        model.setExpanded(true)
        let first = question("one"), last = question("two")
        model.receiveLocalSessions(snapshot([first, last]), bootstrap: false)
        XCTAssertTrue(model.sessionFilters.contains("Внимание"))
        model.activeFilter = "Внимание"
        model.selectAttention(try XCTUnwrap(model.attentionItems.last?.id))
        model.receiveLocalSessions(snapshot([last]), bootstrap: false)
        XCTAssertEqual(model.selectedAttention?.requestID, last.id)
        XCTAssertTrue(model.showingAttention)
        model.receiveLocalSessions(snapshot([]), bootstrap: false)
        XCTAssertEqual(model.activeFilter, "В работе")
        XCTAssertNil(model.selectedAttention)
        XCTAssertNil(model.selectedID)
        XCTAssertFalse(model.sessionFilters.contains("Внимание"))
        XCTAssertEqual(model.search, "api")
        XCTAssertTrue(model.expanded)
        XCTAssertNil(model.revealTimer)
    }

    @MainActor
    func testAutomaticQueueClosesPromptlyUnlessAnotherRequestArrives() async throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        model.receiveLocalSessions(snapshot([question("first")]), bootstrap: false)
        XCTAssertTrue(model.expanded)
        model.receiveLocalSessions(snapshot([]), bootstrap: false)
        let firstTimer = try XCTUnwrap(model.revealTimer)
        model.receiveLocalSessions(snapshot([question("next")]), bootstrap: false)
        XCTAssertFalse(firstTimer.isValid)
        XCTAssertTrue(model.showingAttention)
        XCTAssertEqual(model.attentionCount, 1)
        let closed = expectation(description: "automatic reveal ended")
        model.onLayout = { [weak model] in
            if model?.expanded == false { closed.fulfill() }
        }
        model.receiveLocalSessions(snapshot([]), bootstrap: false)
        await fulfillment(of: [closed], timeout: 1.5)
        XCTAssertFalse(model.expanded)
        XCTAssertEqual(model.activeFilter, "Все")
    }

    @MainActor
    func testFreshWorkingSnapshotClearsPassiveWaitOnSameTurnOnly() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        let wait = AgentEvent(sessionID: id, provider: "codex", kind: .waiting,
            id: "desktop-stream:passive", turnID: turn)
        model.receiveCodexObservation(wait, bootstrap: false)
        XCTAssertEqual(model.attentionCount, 1)
        model.receiveLocalSessions([:], bootstrap: false)
        XCTAssertEqual(model.attentionCount, 1)
        model.receiveLocalSessions(snapshot([]), bootstrap: false)
        XCTAssertEqual(model.attentionCount, 0)
        XCTAssertEqual(model.workingCount, 1)
    }

    @MainActor
    func testHookDecisionLeavesSeparateQuestionInTheSameSession() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        model.receiveLocalSessions(snapshot([question("separate")]), bootstrap: true)
        let approval: [String: Any] = ["session_id": id, "turn_id": turn, "provider": "codex",
            "event": "approval.request", "request_id": "permission", "await_response": true, "response_timeout": 60]
        model.receive(try JSONSerialization.data(withJSONObject: approval)) { _ in }
        let token = try XCTUnwrap(model.pending[id]?.token)
        model.respond(id, expectedToken: token, decision: "deny")
        XCTAssertEqual(model.attentionItems.map(\.id.requestID), ["separate"])
        XCTAssertEqual(model.liveSessionCounts.attention, 1)
        model.receiveLocalSessions(snapshot([]), bootstrap: false)
        XCTAssertEqual(model.attentionCount, 0)
    }

    @MainActor
    func testLostLocalQuestionDoesNotSurviveReconnectOrAnotherTool() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        model.activeFilter = "В работе"
        model.receiveLocalSessions(snapshot([question("old")]), bootstrap: false)
        XCTAssertEqual(model.attentionCount, 1)
        model.receiveLocalSessions([:], bootstrap: false)
        model.receiveLocalSessions(snapshot([]), bootstrap: false)
        model.receive(try JSONEncoder().encode(AgentEvent(sessionID: id, provider: "codex", kind: .toolStarted,
            turnID: turn))) { _ in }
        XCTAssertNil(model.attentionIdentity(id))
        XCTAssertEqual(model.attentionCount, 0)
        XCTAssertEqual(model.workingCount, 1)
        XCTAssertEqual(model.activeFilter, "В работе")
        model.receiveLocalSessions(snapshot([question("new")]), bootstrap: false)
        XCTAssertEqual(model.attentionItems.map(\.id.requestID), ["new"])
    }

    @MainActor
    func testLossOfLocalQuestionLeavesLiveApprovalAlone() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        model.receiveLocalSessions(snapshot([question("old")]), bootstrap: true)
        var replies = 0
        let approval: [String: Any] = ["session_id": id, "turn_id": turn, "provider": "codex",
            "event": "approval.request", "request_id": "permission", "await_response": true, "response_timeout": 60]
        model.receive(try JSONSerialization.data(withJSONObject: approval)) { _ in replies += 1 }
        model.receiveLocalSessions([:], bootstrap: false)
        XCTAssertEqual(model.attentionIdentity(id), "reply:permission")
        XCTAssertEqual(model.store.sessions[id]?.status, .approval)
        XCTAssertEqual(model.attentionCount, 1)
        XCTAssertEqual(replies, 0)
    }

    @MainActor
    func testVerifiedReplyRetiresOnlyThatRequestEvenWhenSnapshotLags() {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        let first = question("first"), second = question("second"), third = question("third")
        model.receiveLocalSessions(snapshot([first, second]), bootstrap: true)
        model.codexResponder = { _, _, _, complete in complete(true) }
        model.respondToInteraction(first.presentation, answers: ["q": "A"])
        XCTAssertEqual(model.attentionItems.map(\.id.requestID), ["second"])
        model.receiveLocalSessions(snapshot([first, second, third]), bootstrap: false)
        XCTAssertEqual(model.attentionItems.map(\.id.requestID), ["second", "third"])
        model.codexResponder = { _, _, _, complete in complete(false) }
        model.respondToInteraction(second.presentation, answers: ["q": "B"])
        XCTAssertEqual(model.attentionItems.map(\.id.requestID), ["second", "third"])
    }

    @MainActor
    func testToolTurnDoesNotHideThreadSettingsOrInheritAnotherTurnsQuestion() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        let toolTurn = UUID().uuidString
        let tool = AgentEvent(sessionID: id, provider: "codex", kind: .toolStarted,
                              id: "codex-hook-test", toolName: "Bash", turnID: toolTurn)
        model.receive(try JSONEncoder().encode(tool), suppressPresentation: true) { _ in }
        model.receiveLocalSessions(snapshot([question("elsewhere")]), bootstrap: true)
        let session = try XCTUnwrap(model.store.sessions[id])
        XCTAssertEqual(session.turnID, toolTurn)
        XCTAssertEqual(model.displayEffort(session), "max")
        XCTAssertEqual(model.selectedThreadSettings(session)?.model, "gpt-6.3-astra")
        var earlier = session
        earlier.reasoningEffort = "xhigh"
        XCTAssertEqual(model.displayEffort(earlier), "max")
        XCTAssertNil(model.configuredThread(session))
        XCTAssertTrue(model.interactions(for: id).isEmpty)
        XCTAssertEqual(model.attentionCount, 0)
        var other = session
        other.connectionID = "remote"
        XCTAssertNil(model.displayEffort(other))
        other = session
        other.status = .completed
        XCTAssertNil(model.displayEffort(other))
        model.receiveLocalSessions([:], bootstrap: false)
        XCTAssertNil(model.displayEffort(session))
        XCTAssertEqual(model.displayEffort(earlier), "xhigh")
    }

    @MainActor
    func testStaleSnapshotOnlyShowsLiveQuestionsWithoutStealingDraft() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!)
        defer { model.shutdown() }
        var expired = question("old")
        expired.expiresAt = 0
        model.receiveLocalSessions(snapshot([expired]), bootstrap: true)
        XCTAssertTrue(model.attentionItems.isEmpty)
        let fresh = question("new")
        model.receiveLocalSessions(snapshot([expired, fresh]), bootstrap: false)
        XCTAssertTrue(model.expanded)
        XCTAssertEqual(model.selectedAttention?.requestID, fresh.id)
        model.rememberDraft(["q": "Still editing"], for: fresh.presentation)
        var urgent = question("urgent")
        urgent.expiresAt -= 30
        model.receiveLocalSessions(snapshot([expired, fresh, urgent]), bootstrap: false)
        XCTAssertEqual(model.selectedAttention?.requestID, fresh.id)
        XCTAssertEqual(model.interactionDrafts[fresh.id]?["q"], "Still editing")
    }

    @MainActor
    func testQueueKeepsSelectionAndOnlyLiveNonsecretDrafts() throws {
        let defaults = UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!
        let model = AppModel(defaults: defaults)
        defer { model.shutdown() }
        let ten = (0..<10).map { question("q\($0)", secret: $0 == 9) }
        model.receiveLocalSessions(snapshot(ten), bootstrap: true)
        let items = model.attentionItems
        XCTAssertEqual(items.map(\.id.requestID), ten.map(\.id))
        guard items.count == 10 else { return }
        model.selectAttention(items[7].id)
        model.rememberDraft(["q": "B edited"], for: ten[7].presentation)
        model.rememberDraft(["q": "private"], for: ten[9].presentation)
        model.receiveLocalSessions(snapshot(Array(ten.dropFirst())), bootstrap: false)
        XCTAssertEqual(model.selectedAttention, items[7].id)
        XCTAssertEqual(model.interactionDrafts, ["q7": ["q": "B edited"]])
        model.receiveLocalSessions(snapshot([ten[9]]), bootstrap: false)
        XCTAssertTrue(model.interactionDrafts.isEmpty)
        model.receive(try JSONEncoder().encode(AgentEvent(sessionID: id, provider: "codex", kind: .completed, turnID: turn))) { _ in }
        model.codexResponder = { _, _, _, _ in XCTFail("Closed turn must not receive a reply") }
        model.respondToInteraction(ten[9].presentation, answers: ["q": "A"])
        XCTAssertTrue(model.interactions(for: id).isEmpty)
    }

    func testStructuredAnswerResolvesJustOneOfTenQuestions() throws {
        let items = (0..<10).map { ["type": "agentMessage", "id": "call\($0)", "questions": [["title": "Question \($0)"]]] as [String: Any] }
        var state = CodexInteractionState()
        func applyItems(_ messages: [[String: Any]], revision: Int) -> [CodexInteraction] {
            state.apply(["type": "snapshot", "revision": revision, "conversationState": [
                "id": id, "turns": [["turnId": turn, "status": "inProgress", "items": messages]]]])
            return state.requests(sessionID: id)
        }
        let ten = applyItems(items, revision: 1)
        XCTAssertEqual(ten.count, 10)
        let first = try XCTUnwrap(ten.first)
        let response = try XCTUnwrap(first.response(action: nil, answers: [first.questions[0].id: "accepted"]))
        let input = try XCTUnwrap(response.params["input"])
        let rest = applyItems(items + [["type": "userMessage", "content": input], ["type": "agentMessage", "text": "OK"]], revision: 2)
        XCTAssertEqual(rest.map(\.id), ten.dropFirst().map(\.id))
    }

    func testReasoningLevelsAndModelsHaveDistinctStableTints() {
        let levels = ["off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"]
        XCTAssertEqual(Set(levels.map(SessionTint.effort)).count, levels.count)
        let names = ["gpt-6.3-astra", "gpt-6.2-astra", "claude-sonnet", "gemini-pro"]
        XCTAssertEqual(Set(names.map(SessionTint.model)).count, names.count)
        XCTAssertEqual(SessionTint.model("GPT-6.3-ASTRA"), SessionTint.model(names[0]))
        XCTAssertEqual(SessionTint.effort("X-High"), SessionTint.effort("xhigh"))
    }

    func testSmallEffortLabelsKeepContrastOnRaisedCards() {
        func luminance(_ channels: [Double]) -> Double {
            let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        }
        for level in ["off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"] {
            let rgb = SessionTint.effort(level)
            let text = [16, 8, 0].map { Double((rgb >> $0) & 255) / 255 }
            // Conservatively bound the background above the brightest card and 10% tint.
            let background = text.map { 0.90 * 0.16 + 0.10 * $0 }
            XCTAssertGreaterThanOrEqual((luminance(text) + 0.05) / (luminance(background) + 0.05), 4.5, level)
        }
    }
}
