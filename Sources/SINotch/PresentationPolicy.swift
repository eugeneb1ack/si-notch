import AppKit
import SINotchCore

/// The OS adapter for IslandPresentationPolicy. It observes app/Space changes
/// and mouse buttons; it never requests Accessibility, Input Monitoring, or
/// Screen Recording access and never reads another application's settings.
@MainActor
final class PresentationPolicy {
    static let registeredDefaults: [String: Any] = [
        "showOnlyWithSessions": false,
        "hideWhenIdle": false,
        "hideInFullScreen": true,
        "suppressWhenTargetAppFrontmost": true,
        "dismissAutoRevealOnOutsideClick": false,
        "disableClickJump": false,
        "collapseOnMouseLeave": true
    ]

    private let defaults: UserDefaults
    private let readState: () -> IslandPresentationState
    private let panel: () -> NSWindow?
    private let onVisibilityChange: (Bool) -> Void
    private let onAutoDismiss: () -> Void
    private let fullScreen: () -> Bool
    private let missionControl: () -> Bool
    private let onFullScreenChange: (Bool) -> Void
    private let now: () -> TimeInterval
    private var policy: IslandPresentationPolicy
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var timer: Timer?
    private var periodicReconciliationEnabled = true
    var hasPeriodicReconciliation: Bool { timer?.isValid == true }
    private var started = false
    private var refreshing = false
    private(set) var isFullScreen = false
    private var presentationObservation: NSKeyValueObservation?
    private(set) var currentDecision: IslandPresentationDecision?

    init(defaults: UserDefaults = .standard,
         state: @escaping () -> IslandPresentationState,
         panel: @escaping () -> NSWindow?,
         onVisibilityChange: @escaping (Bool) -> Void,
         onAutoDismiss: @escaping () -> Void,
         fullScreen: @escaping () -> Bool = { FullScreenDetector.isFullScreen(on: NSScreen.main) },
         missionControl: @escaping () -> Bool = { false },
         onFullScreenChange: @escaping (Bool) -> Void = { _ in },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.defaults = defaults
        readState = state
        self.panel = panel
        self.onVisibilityChange = onVisibilityChange
        self.onAutoDismiss = onAutoDismiss
        self.fullScreen = fullScreen
        self.missionControl = missionControl
        self.onFullScreenChange = onFullScreenChange
        self.now = now
        policy = IslandPresentationPolicy(now: now())
        defaults.register(defaults: Self.registeredDefaults)
    }

    var options: IslandPresentationOptions {
        var value = IslandPresentationOptions()
        value.showOnlyWithSessions = defaults.bool(forKey: "showOnlyWithSessions")
        value.hideWhenIdle = defaults.bool(forKey: "hideWhenIdle")
        value.hideInFullScreen = defaults.bool(forKey: "hideInFullScreen")
        value.suppressWhenTargetAppFrontmost = defaults.bool(forKey: "suppressWhenTargetAppFrontmost")
        value.dismissAutoRevealOnOutsideClick = defaults.bool(forKey: "dismissAutoRevealOnOutsideClick")
        value.disableClickJump = defaults.bool(forKey: "disableClickJump")
        value.collapseOnMouseLeave = defaults.bool(forKey: "collapseOnMouseLeave")
        return value
    }

    var canJump: Bool { policy.canJump(options: options) }
    var canCollapseOnMouseLeave: Bool {
        interactionDecision(needsMissionControl: false, policy.canCollapseOnMouseLeave)
    }
    var shouldDismissForOutsideClick: Bool {
        interactionDecision(needsMissionControl: false, policy.shouldDismissForOutsideClick)
    }
    var expansionOrigin: IslandExpansionOrigin? { policy.expansionOrigin }
    var diagnostics: [String: Any] {
        ["fullscreen": isFullScreen,
         "hidden_reason": currentDecision?.hiddenReason.map { String(describing: $0) } ?? "none",
         "panel_visible": panel()?.isVisible ?? false,
         "system_presentation_options": NSApp.currentSystemPresentationOptions.rawValue]
    }

    func start() {
        guard !started else { return }
        started = true
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
        observe(NotificationCenter.default, UserDefaults.didChangeNotification)
        presentationObservation = NSApp.observe(\.currentSystemPresentationOptions, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        updatePeriodicReconciliation()
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
            let point = NSEvent.mouseLocation
            let windowNumber = event.windowNumber
            Task { @MainActor in self?.mouseDown(at: point, localWindowNumber: windowNumber) }
            return event
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: buttons) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor in self?.mouseDown(at: point, localWindowNumber: nil) }
        }
        refresh(forceVisibilityUpdate: true)
    }

    /// A closed Live Activity cannot draw the app's panel. Keep public system
    /// notifications and explicit refreshes registered, but do not wake up to
    /// enumerate windows on a fixed cadence until the panel can draw again.
    func setPeriodicReconciliationEnabled(_ enabled: Bool) {
        guard periodicReconciliationEnabled != enabled else { return }
        periodicReconciliationEnabled = enabled
        updatePeriodicReconciliation()
    }

    private func updatePeriodicReconciliation() {
        guard started, periodicReconciliationEnabled else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        // Also reconcile after fullscreen transitions finish moving windows.
        let tick = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.periodicReconciliationEnabled else { return }
                self.refresh()
            }
        }
        tick.tolerance = 0.1
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }

    func stop() {
        started = false
        timer?.invalidate()
        timer = nil
        presentationObservation = nil
        for (center, observer) in observers { center.removeObserver(observer) }
        observers.removeAll()
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        localMouseMonitor = nil
        globalMouseMonitor = nil
    }

    /// Refresh after changing pending/working state or Settings visibility. Layout
    /// alone does not reset the idle clock. The forced variant reconciles window
    /// ordering after another owner has explicitly ordered the panel out.
    func refresh(forceVisibilityUpdate: Bool = false) {
        guard started, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let options = self.options
        let fullScreen = options.hideInFullScreen && self.fullScreen()
        if fullScreen != isFullScreen {
            isFullScreen = fullScreen
            onFullScreenChange(fullScreen)
        }
        var state = readState()
        state.isInMissionControl = missionControl()
        state.isNativeFullScreen = fullScreen
        let next = policy.decision(options: options, state: state, at: now())
        let changed = currentDecision == nil || next.hiddenReason != currentDecision?.hiddenReason
        currentDecision = next
        if changed || forceVisibilityUpdate { onVisibilityChange(next.isVisible) }
    }

    func noteActivity(refreshImmediately: Bool = true) {
        policy.noteActivity(at: now())
        if refreshImmediately { refresh() }
    }

    /// Call even when the Bool was already true: a manual action can take over
    /// an automatic expansion without causing a second frame animation.
    func expansionChanged(_ expanded: Bool, origin: IslandExpansionOrigin) {
        policy.expansionChanged(expanded, origin: origin, at: now())
        refresh()
    }

    func canAutomaticallyReveal(for session: AgentSession?) -> Bool {
        let target = targetBundleID(for: session)
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return interactionDecision(needsMissionControl: true) { options, state in
            policy.canAutomaticallyReveal(options: options, state: state,
                targetBundleID: target, frontmostBundleID: frontmost)
        }
    }

    // A global click on a closed island, for example, cannot dismiss it in
    // either Space. Ask the pure policy first; never reuse a previous reading
    // when the decision actually depends on the current display.
    private func interactionDecision(needsMissionControl: Bool,
                                     _ decide: (IslandPresentationOptions, IslandPresentationState) -> Bool) -> Bool {
        let options = self.options
        var state = readState()
        state.isInMissionControl = needsMissionControl && missionControl()
        state.isNativeFullScreen = false
        let desktop = decide(options, state)
        guard options.hideInFullScreen else { return desktop }
        state.isNativeFullScreen = true
        let fullscreen = decide(options, state)
        guard desktop != fullscreen else { return desktop }
        return fullScreen() ? fullscreen : desktop
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if name == NSWorkspace.activeSpaceDidChangeNotification && self.isFullScreen {
                    self.onFullScreenChange(true)
                }
                self.refresh()
            }
        }
        observers.append((center, observer))
    }

    private func mouseDown(at point: NSPoint, localWindowNumber: Int?) {
        guard started, let window = panel(), window.isVisible else { return }
        let inside = localWindowNumber.map { $0 == window.windowNumber } ?? window.frame.contains(point)
        if inside { noteActivity(); return }
        guard shouldDismissForOutsideClick else { return }
        onAutoDismiss()
    }

    /// App-level approximation only: it cannot identify a terminal tab. Use the
    /// same explicit URL target priority as AppModel.jump; never infer a provider.
    private func targetBundleID(for session: AgentSession?) -> String? {
        guard let session else { return nil }
        if let raw = session.targetURL, let url = URL(string: raw),
           let scheme = url.scheme?.lowercased(), ["codex", "vscode", "cursor", "zed", "ghostty"].contains(scheme),
           let appURL = NSWorkspace.shared.urlForApplication(toOpen: url),
           let identifier = Bundle(url: appURL)?.bundleIdentifier { return identifier }
        return session.terminalBundleID
    }
}
