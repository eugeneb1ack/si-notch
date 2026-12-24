import SwiftUI
import Carbon

// A nonactivating panel can be key while another app owns the menu bar.
// Route editing commands only to the panel's actual text responder.
extension IslandPanel {
    static func editAction(for event: NSEvent) -> Selector? {
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if flags == [.command, .shift], event.keyCode == kVK_ANSI_Z { return #selector(AnswerEditor.Input.redo(_:)) }
        guard flags == .command else { return nil }
        switch Int(event.keyCode) {
        case kVK_ANSI_V: return #selector(NSText.paste(_:))
        case kVK_ANSI_C: return #selector(NSText.copy(_:))
        case kVK_ANSI_X: return #selector(NSText.cut(_:))
        case kVK_ANSI_A: return #selector(NSText.selectAll(_:))
        case kVK_ANSI_Z: return #selector(AnswerEditor.Input.undo(_:))
        default: return nil
        }
    }
}

struct AnswerEditor: NSViewRepresentable {
    @Binding var text: String
    let id: String
    let maxLines: Int
    let onFocus: (Bool) -> Void
    let submit: () -> Void
    @Environment(\.isEnabled) private var enabled

    final class Input: NSTextView {
        // NSTextView.init(frame:) can re-enter the subclass initializer. Eager
        // allocation leaves the first undo manager behind on that path.
        private lazy var history = UndoManager()
        override var undoManager: UndoManager? { history }
        @objc func undo(_ sender: Any?) { history.undo() }
        @objc func redo(_ sender: Any?) { history.redo() }
        var sendReply: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if isEditable {
                NSApp.activate()
                window?.makeKey()
                window?.makeFirstResponder(self)
            }
            super.mouseDown(with: event)
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if window?.firstResponder === self, event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
               [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
                if isEditable && !hasMarkedText() && !event.isARepeat { sendReply?() }
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var editor: AnswerEditor
        init(_ editor: AnswerEditor) { self.editor = editor }
        func textDidChange(_ notification: Notification) {
            guard let input = notification.object as? Input else { return }
            editor.text = input.string
        }
        func textDidBeginEditing(_ notification: Notification) { editor.onFocus(true) }
        func textDidEndEditing(_ notification: Notification) { editor.onFocus(false) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let input = Input(frame: .zero)
        input.isRichText = false
        input.importsGraphics = false
        input.allowsUndo = true
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.drawsBackground = false
        input.font = .systemFont(ofSize: 13)
        input.textColor = .white
        input.insertionPointColor = .white
        input.textContainerInset = NSSize(width: 0, height: 2)
        input.textContainer?.lineFragmentPadding = 0
        input.textContainer?.widthTracksTextView = true
        input.autoresizingMask = [.width]
        input.isVerticallyResizable = true
        input.isHorizontallyResizable = false
        input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        input.setAccessibilityIdentifier("interaction-answer-" + id)
        input.setAccessibilityLabel(L10n.tr("Ваш ответ"))
        input.delegate = context.coordinator
        scroll.documentView = input
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let input = scroll.documentView as? Input else { return }
        context.coordinator.editor = self
        input.sendReply = submit
        if input.isEditable != enabled { input.isEditable = enabled }
        if !input.hasMarkedText(), input.string != text {
            input.string = text
            input.undoManager?.removeAllActions()
            input.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let font = NSFont.systemFont(ofSize: 13)
        let line = ceil(font.ascender - font.descender + font.leading)
        let limit = line * CGFloat(maxLines)
        let measured = (text + "\u{200B}" as NSString).boundingRect(
            with: CGSize(width: width, height: limit), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]).height
        return CGSize(width: width, height: min(limit, max(line, ceil(measured))) + 5)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let input = scroll.documentView as? Input else { return }
        input.delegate = nil
        input.sendReply = nil
        input.undoManager?.removeAllActions()
    }
}
