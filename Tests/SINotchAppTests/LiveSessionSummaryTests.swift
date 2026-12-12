import Combine
import Foundation
import XCTest
import SINotchCore
@testable import SINotch

final class LiveSessionSummaryTests: XCTestCase {
    @MainActor
    func testSyntheticStoreProjectionBenchmarkWhenRequested() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SI_NOTCH_PERF"] == "1")
        let suite = "si-notch.live-benchmark." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("/blocked", forKey: "blockedDirectories")
        let model = AppModel(defaults: defaults)
        var store = SessionStore(maximumSessions: 1_024)
        let now = Date()
        for index in 0..<1_024 {
            let event = AgentEvent(sessionID: "fixture-\(index)",
                provider: index.isMultiple(of: 2) ? "codex" : "hermes",
                kind: index.isMultiple(of: 8) ? .working : .completed,
                timestamp: now.addingTimeInterval(-Double(index)),
                projectPath: index.isMultiple(of: 7) ? "/blocked/fixture" : "/fixture")
            XCTAssertEqual(store.apply(event, receivedAt: now), .applied)
        }
        model.store = store
        XCTAssertEqual(model.liveSessionCounts, .project(model.sessions))
        func measure(_ work: () -> LiveSessionCounts) -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            var observed = 0
            for _ in 0..<60 { observed += work().working }
            let ms = (ProcessInfo.processInfo.systemUptime - start) * 1_000 / 60
            XCTAssertGreaterThan(observed, 0)
            return ms
        }
        _ = measure { .project(model.sessions) }
        _ = measure { model.liveSessionCounts }
        var ordered = [Double](), unordered = [Double]()
        for round in 0..<6 {
            if round.isMultiple(of: 2) {
                ordered.append(measure { .project(model.sessions) })
                unordered.append(measure { model.liveSessionCounts })
            } else {
                unordered.append(measure { model.liveSessionCounts })
                ordered.append(measure { .project(model.sessions) })
            }
        }
        print("Synthetic 1024 rows median ms per projection: ordered \(ordered.sorted()[3]); unordered \(unordered.sorted()[3])")
    }

    @MainActor
    func testLiveProjectionKeepsVisibilityPolicyWithoutSortingSessionCards() {
        let suite = "si-notch.live-filter." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("/hidden", forKey: "blockedDirectories")
        defaults.set("secret prompt", forKey: "blockedPromptPrefixes")
        let model = AppModel(defaults: defaults)
        let now = Date()
        let events = [
            AgentEvent(sessionID: "a", provider: "codex", kind: .working, timestamp: now, projectPath: "/visible"),
            AgentEvent(sessionID: "b", provider: "hermes", kind: .working, timestamp: now, projectPath: "/hidden"),
            AgentEvent(sessionID: "c", provider: "pi", kind: .waiting, timestamp: now),
            AgentEvent(sessionID: "d", provider: "hermes", kind: .completed, timestamp: now),
        ]
        for event in events { XCTAssertEqual(model.store.apply(event, receivedAt: now), .applied) }
        XCTAssertEqual(model.liveSessionCounts, .project(model.sessions))
        XCTAssertEqual(model.liveSessionCounts.working, 1)
        XCTAssertEqual(model.liveSessionCounts.attention, 1)
        defaults.set("", forKey: "blockedDirectories")
        XCTAssertEqual(model.liveSessionCounts, .project(model.sessions))
        XCTAssertEqual(model.liveSessionCounts.working, 2, "Updating the filter invalidates what the widget may summarize.")
    }

    @MainActor
    func testUsageOnlyEventsDoNotInvalidateTheEntireIslandModel() {
        let suite = "si-notch.live-usage-isolation." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        var islandUpdates = 0
        var usageUpdates = 0
        let islandObservation = model.objectWillChange.sink { islandUpdates += 1 }
        let usageObservation = model.usage.objectWillChange.sink { usageUpdates += 1 }
        model.usage.objectWillChange.send()
        XCTAssertEqual(usageUpdates, 1)
        XCTAssertEqual(islandUpdates, 0)
        withExtendedLifetime([islandObservation, usageObservation]) {}
    }

    func testApprovalOutranksRepliesAndWorkEvenWhenItIsNotMostRecent() {
        let sessions = [
            AgentSession(id: "one", provider: "claude-code", status: .approval, createdAt: .distantPast),
            AgentSession(id: "two", provider: "hermes", status: .waiting),
            AgentSession(id: "three", provider: "codex", status: .working)
        ]
        let summary = LiveSessionCounts.project(sessions)
        XCTAssertTrue(summary.needsApproval)
        XCTAssertEqual(summary.provider, .claude)
        XCTAssertEqual(summary.dominantCount, 2, "Compact count stays as total attention")
        XCTAssertEqual(summary.countForFocus, 1)
        XCTAssertEqual(summary.otherWaiting, 1)
        XCTAssertEqual(summary.otherWorking, 1)
        XCTAssertEqual(summary, .project(Array(sessions.reversed())))
    }

    func testCountsSelectStableKnownProviderWithoutPrivateContextOrRecency() throws {
        var work = AgentSession(id: "secret-session", provider: "CODeX", title: "untold query",
                                projectPath: "/private/project", status: .working)
        work.isWorkSession = true
        work.connectionName = "private host"
        let sessions = [
            work,
            AgentSession(id: "2", provider: "Work", status: .working),
            AgentSession(id: "3", provider: "pi-coding-agent", status: .working),
            AgentSession(id: "4", provider: "company.internal-node", status: .working),
            AgentSession(id: "5", provider: "hermes", status: .completed)
        ]
        let data = try JSONEncoder().encode(LiveSessionCounts.project(sessions))
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["working", "attention", "needsApproval", "provider", "focusedCount"])
        XCTAssertEqual(payload["provider"] as? String, "work")
        XCTAssertEqual(payload["focusedCount"] as? Int, 2)
        XCTAssertEqual(payload["working"] as? Int, 4)
        for key in ["untold", "private", "company", "host", "secret"] { XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(key)) }
    }

    func testUnknownProviderIsAnonymousAndNeverPushesWorkAheadOfReplies() {
        let summary = LiveSessionCounts.project([
            AgentSession(id: "1", provider: "api.custom.provider", status: .waiting),
            AgentSession(id: "2", provider: "hermes", status: .working),
            AgentSession(id: "3", provider: "hermes", status: .working)
        ])
        XCTAssertNil(summary.provider)
        XCTAssertFalse(summary.needsApproval)
        XCTAssertEqual(summary.otherWaiting, 0)
        XCTAssertEqual(summary.otherWorking, 2)
        XCTAssertNil(LiveSessionProvider(rawValue: "api.custom.provider"))
    }

    func testDecodedQuietPayloadDoesNotExposeAZeroCompactCounter() throws {
        let quiet = try JSONDecoder().decode(LiveSessionCounts.self, from:
            Data(#"{"working":0,"attention":0,"needsApproval":false}"#.utf8))
        XCTAssertNil(quiet.compactCount)
        XCTAssertFalse(quiet.hasWork)
        XCTAssertEqual(quiet.otherWorking, 0)
        XCTAssertEqual(LiveSessionCounts(working: 2, attention: 1).compactCount, 1)
    }

    func testNoZeroNoiseForSingleGroupAndOlderPayloadDecodes() throws {
        let counts = try JSONDecoder().decode(LiveSessionCounts.self, from:
            Data(#"{"working":3,"attention":0,"needsApproval":false}"#.utf8))
        XCTAssertNil(counts.provider)
        XCTAssertEqual(counts.countForFocus, 3)
        XCTAssertEqual(counts.otherWaiting, 0)
        XCTAssertEqual(counts.otherWorking, 0)
        XCTAssertEqual(LiveSessionProvider.claude.displayName, HarnessKind.claude.displayName)
        XCTAssertEqual(LiveSessionProvider.hermes.displayName, HarnessKind.hermes.displayName)
    }
}
