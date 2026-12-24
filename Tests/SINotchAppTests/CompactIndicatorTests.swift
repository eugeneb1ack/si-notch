import XCTest
import SINotchCore
@testable import SINotch

final class CompactIndicatorTests: XCTestCase {
    func testCommonCombinationsLeaveAGapBeforeMenuExtras() {
        var summary = CompactSummary(working: 5)
        XCTAssertEqual(summary.width, 19)
        summary.waiting = 2
        XCTAssertEqual(summary.width, 19)
        summary.failed = 1
        XCTAssertEqual(summary.width, 19)
        summary.completed = 9
        XCTAssertEqual(summary.width, 19)
        summary.waiting = 10
        XCTAssertEqual(summary.width, 24)
    }

    func testOnlyNonzeroCategoriesAppearInStableOrder() {
        var summary = CompactSummary()
        XCTAssertTrue(summary.indicators.isEmpty)
        summary.working = 5
        XCTAssertEqual(summary.indicators.map(\.count), [5])
        summary.failed = 1
        XCTAssertEqual(summary.companion, .working)
        XCTAssertEqual(summary.indicators.map(\.id), [.working, .failed])
        summary.waiting = 2
        summary.completed = 20
        XCTAssertEqual(summary.indicators.map(\.count), [5, 2, 1, 20])
        summary.completed = 123
        XCTAssertEqual(summary.indicators.last?.text, "99+")
        XCTAssertLessThanOrEqual(summary.width, 76)
        summary.working = 0
        XCTAssertEqual(summary.companion, .waiting)
        summary.waiting = 0
        XCTAssertEqual(summary.companion, .failed)
    }

    @MainActor
    func testOneFailedSessionDoesNotRecolorWorkingSessions() throws {
        let defaults = UserDefaults(suiteName: "si-notch.tests." + UUID().uuidString)!
        let model = AppModel(defaults: defaults)
        for i in 0..<6 {
            model.inject(["session_id": "test-\(i)", "event": "agent.working", "provider": "custom"])
        }
        model.inject(["session_id": "test-5", "event": "agent.failed", "provider": "custom"])
        XCTAssertEqual(model.compactSummary, CompactSummary(working: 5, failed: 1))
        XCTAssertEqual(model.attentionCount, 1)
        XCTAssertEqual(model.dominantStatus, .working)
    }
}
