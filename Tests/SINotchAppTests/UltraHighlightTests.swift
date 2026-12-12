import SINotchCore
import XCTest
@testable import SINotch

final class UltraHighlightTests: XCTestCase {
    func testOnlyVisibleWorkingUltraMoves() {
        func style(_ effort: String = "ultra", _ status: AgentStatus = .working,
                   visible: Bool = true, paused: Bool = false, reduced: Bool = false) -> UltraHighlight {
            UltraHighlight(effort: effort, status: status, visible: visible, paused: paused, reduceMotion: reduced)
        }
        XCTAssertEqual(style("ULTRA"), .orbit)
        for level in ["high", "xhigh", "max", "persistent", "ultra-fast"] {
            XCTAssertEqual(style(level), .none)
        }
        for status in AgentStatus.allCases where status != .working {
            XCTAssertEqual(style("ultra", status), .none)
        }
        XCTAssertEqual(style(visible: false), .still)
        XCTAssertEqual(style(paused: true), .still)
        XCTAssertEqual(style(reduced: true), .still)
    }

    func testOrbitFitsTheLabelAndLoopsWithoutJumping() {
        for size in [CGSize(width: 47, height: 18), CGSize(width: 63, height: 23)] {
            let period = UltraHighlight.period
            let start = UltraHighlight.offset(time: 0, size: size)
            XCTAssertEqual(UltraHighlight.offset(time: period, size: size), start)
            XCTAssertLessThan(UltraHighlight.offset(time: period / 2, size: size).width, 0)
            var previous = start
            for frame in 1...96 {
                let point = UltraHighlight.offset(time: period * Double(frame) / 96, size: size)
                XCTAssertLessThan(abs(point.width), size.width / 2)
                XCTAssertLessThan(abs(point.height), size.height / 2)
                XCTAssertLessThan(hypot(point.width - previous.width, point.height - previous.height), 2.5)
                previous = point
            }
        }
    }
}
