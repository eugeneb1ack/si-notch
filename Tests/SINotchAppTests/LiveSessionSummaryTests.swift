import Foundation
import XCTest
import SINotchCore
@testable import SINotch

final class LiveSessionSummaryTests: XCTestCase {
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
