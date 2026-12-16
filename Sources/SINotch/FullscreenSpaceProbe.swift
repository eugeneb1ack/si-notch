import AppKit

/// An invisible, non-interactive window pair identifies the active Space on
/// each display using public AppKit behavior. Native fullscreen Spaces admit
/// auxiliary windows but exclude otherwise identical desktop-only windows.
@MainActor
final class FullscreenSpaceProbe {
    enum Reading: Equatable {
        case unknown, desktop, fullScreen

        init(desktop: Bool, auxiliary: Bool) {
            switch (desktop, auxiliary) {
            case (true, true): self = .desktop
            case (false, true): self = .fullScreen
            default: self = .unknown
            }
        }
    }

    private final class ProbePanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        var onOcclusionChange: (() -> Void)?
        @objc func occlusionChanged(_ notification: Notification) { onOcclusionChange?() }

        // Mission Control hides transient windows without ordering them out or
        // changing Spaces. Show Desktop moves them but leaves them on screen.
        // A covered window alone isn't sufficient evidence.
        var hiddenByOverview: Bool {
            guard isVisible, isOnActiveSpace, windowNumber > 0, !occlusionState.contains(.visible),
                  let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(windowNumber))
                    as? [[String: Any]])?.first else { return false }
            return info[kCGWindowIsOnscreen as String] as? Bool != true
        }
    }

    private struct Pair {
        let desktop: ProbePanel
        let auxiliary: ProbePanel

        @MainActor
        init(screen: NSScreen, frame: CGRect, onOcclusionChange: @escaping () -> Void) {
            desktop = Self.makePanel(screen: screen, frame: frame, behavior: .fullScreenNone)
            auxiliary = Self.makePanel(screen: screen, frame: frame, behavior: .fullScreenAuxiliary)
            auxiliary.onOcclusionChange = onOcclusionChange
            NotificationCenter.default.addObserver(auxiliary, selector: #selector(ProbePanel.occlusionChanged(_:)),
                name: NSWindow.didChangeOcclusionStateNotification, object: auxiliary)
            desktop.orderFrontRegardless()
            auxiliary.orderFrontRegardless()
        }

        @MainActor
        private static func makePanel(screen: NSScreen, frame: CGRect,
                                      behavior: NSWindow.CollectionBehavior) -> ProbePanel {
            // The screen-specific initializer interprets the origin relative to
            // that screen, whereas setFrame expects global AppKit coordinates.
            let localFrame = frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            let panel = ProbePanel(contentRect: localFrame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false, screen: screen)
            panel.setFrame(frame, display: false)
            panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, behavior]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.alphaValue = 0
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isExcludedFromWindowsMenu = true
            panel.level = .statusBar
            panel.animationBehavior = .none
            return panel
        }

        @MainActor
        func read(at frame: CGRect) -> Reading {
            guard desktop.windowNumber > 0, auxiliary.windowNumber > 0,
                  desktop.frame == frame, auxiliary.frame == frame else { return .unknown }
            return Reading(desktop: desktop.isOnActiveSpace, auxiliary: auxiliary.isOnActiveSpace)
        }

        @MainActor
        func retire() {
            NotificationCenter.default.removeObserver(auxiliary, name: NSWindow.didChangeOcclusionStateNotification, object: auxiliary)
            desktop.orderOut(nil)
            auxiliary.orderOut(nil)
        }
    }

    private var pairs: [CGDirectDisplayID: Pair] = [:]
    var onOcclusionChange: (() -> Void)?

    func isInMissionControl(on screen: NSScreen) -> Bool {
        guard let id = Self.displayID(screen) else { return false }
        if pairs[id] == nil { _ = read(on: screen) }
        return pairs[id]?.auxiliary.hiddenByOverview == true
    }

    func read(on screen: NSScreen) -> Reading {
        guard let id = Self.displayID(screen) else { return .unknown }
        let frame = CGRect(x: floor(screen.frame.midX), y: floor(screen.frame.midY), width: 2, height: 2)
        if let pair = pairs[id] { return pair.read(at: frame) }
        let pair = Pair(screen: screen, frame: frame) { [weak self] in self?.onOcclusionChange?() }
        pairs[id] = pair
        return pair.read(at: frame)
    }

    /// Display reconfiguration can relocate AppKit windows. Recreate lazily so
    /// a moved probe cannot report the Space of the wrong physical display.
    func reset() {
        for pair in pairs.values { pair.retire() }
        pairs.removeAll()
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
