import SwiftUI
import XCTest
import SINotchCore
@testable import SINotch

final class RequestDisclosureTests: XCTestCase {
    func testExcerptPairsOnlyAReplyAfterOneKnownUserMessage() {
        let content: [AgentHistoryItem] = [
            .init(id: "unrelated", role: .assistant, text: "Earlier reply"),
            .init(id: "ask", role: .user, text: "Question"),
            .init(id: "command", role: .command, text: "Not a reply"),
            .init(id: "answer", role: .assistant, text: "Answer")
        ]
        let excerpt = RequestTranscriptExcerpt(entry(content))
        XCTAssertEqual(excerpt.prompt, "Question")
        XCTAssertEqual(excerpt.reply, "Answer")
        XCTAssertFalse(excerpt.hasMultiplePrompts)
        XCTAssertNil(RequestTranscriptExcerpt(entry(Array(content.prefix(3)))).reply)
        XCTAssertNil(RequestTranscriptExcerpt(entry([content[0], content[3]])).reply)
        XCTAssertNil(RequestTranscriptExcerpt(entry([content[0], content[3]])).prompt)
    }

    func testExcerptDoesNotAssignLatestReplyToEarlierPromptInPartialRecord() {
        let content: [AgentHistoryItem] = [
            .init(id: "ask-one", role: .user, text: "First question"),
            .init(id: "ask-two", role: .user, text: "Follow-up"),
            .init(id: "answer", role: .assistant, text: "Reply to the latest context")
        ]
        let excerpt = RequestTranscriptExcerpt(entry(content, turnID: nil))
        XCTAssertEqual(excerpt.prompt, "First question")
        XCTAssertNil(excerpt.reply)
        XCTAssertTrue(excerpt.hasMultiplePrompts)
    }

    @MainActor func testNativeDisclosureStaysSingleLineAndMountsDetailsOnlyWhenExpanded() throws {
        let id = UUID()
        func height(expanded: Bool, wide: Bool, continuation: Bool) throws -> Int {
            let row = RequestDisclosure(id: id, title: String(repeating: "A long request with text ", count: 24),
                startedAt: Date(timeIntervalSince1970: 100), status: .working, continuation: continuation,
                expanded: expanded, toggle: {}) {
                Color.clear.frame(height: 60).accessibilityLabel("Synthetic transcript")
            }
            let renderer = ImageRenderer(content: row.frame(width: wide ? 640 : 280)
                .environment(\.locale, Locale(identifier: "ru")))
            // Measure SwiftUI layout without instantiating a Metal-backed bitmap on headless Macs.
            var height: CGFloat?
            renderer.render { size, _ in height = size.height }
            return Int(try XCTUnwrap(height).rounded(.up))
        }

        let regular = try height(expanded: false, wide: true, continuation: false)
        let narrow = try height(expanded: false, wide: false, continuation: true)
        let expanded = try height(expanded: true, wide: false, continuation: true)
        XCTAssertEqual(regular, narrow)
        XCTAssertLessThanOrEqual(narrow, 30)
        XCTAssertGreaterThan(expanded - narrow, 59)
    }

    @MainActor func testOnlyASelectedManualSessionCanMountItsArchive() throws {
        let suite = "si-notch-request-disclosure-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        defer { model.shutdown() }

        model.selectedID = "selected"
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "selected"))
        model.setExpanded(true, origin: .automatic)
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "selected"))
        model.setExpanded(false)
        model.setExpanded(true, origin: .manual)
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "selected"),
            "An automatic card selection after the panel was opened by the user must not grant archive browsing.")
        model.setExpanded(false)
        model.setExpanded(true, origin: .hover)
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "selected"))
        model.selectSession("selected")
        XCTAssertTrue(model.canBrowseSessionRequests(sessionID: "selected"))
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "other"))
        model.activeFilter = "history.title"
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "selected"))
        model.activeFilter = "Все"
        model.setExpanded(false)
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "selected"))
        model.setExpanded(true, origin: .manual)
        XCTAssertFalse(model.canBrowseSessionRequests(sessionID: "selected"),
            "Reopening the panel must not replay the previous consent to browse its archive.")
    }

    private func entry(_ items: [AgentHistoryItem], turnID: String? = "turn") -> HistoryEntry {
        let now = Date(timeIntervalSince1970: 1)
        return HistoryEntry(summary: .init(id: UUID(), sessionKey: "synthetic-session", turnID: turnID,
            title: "Cannot serve as fabricated prompt text", provider: "codex", project: nil, startedAt: now,
            updatedAt: now, status: .completed, memoryService: false, bytes: 0), items: items, truncated: false)
    }
}
