import AppKit
import XCTest
@testable import SINotch

final class AnswerEditorTests: XCTestCase {
    @MainActor
    func testCommandVUsesPhysicalKeyWithCyrillicAndLatinLayouts() throws {
        for character in ["м", "v"] {
            for flags: NSEvent.ModifierFlags in [.command, [.command, .control], [.command, .option]] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil,
                    characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: 9))
                XCTAssertEqual(IslandPanel.editAction(for: event), flags == .command ? #selector(NSText.paste(_:)) : nil)
            }
        }
    }

    @MainActor
    func testEditorsReleaseTheirUndoHistory() async throws {
        weak var released: AnswerEditor.Input?
        weak var history: UndoManager?
        autoreleasepool {
            let input = AnswerEditor.Input(frame: .zero)
            input.allowsUndo = true
            input.insertText("draft", replacementRange: NSRange(location: 0, length: 0))
            history = input.undoManager
            XCTAssertNotNil(history)
            XCTAssertTrue(history === input.undoManager)
            history?.removeAllActions()
            released = input
        }
        // AppKit can hold even a detached NSTextView during deferred text processing.
        for _ in 0..<40 where released != nil || history != nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(released)
        XCTAssertNil(history)
    }
}
