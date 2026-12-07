import Foundation
import Combine
import os

enum SessionSurfaceMode: String, CaseIterable {
    case notch, liveActivity
}

/// Owns the persistent choice, not the session store or either renderer. There
/// is no automatic switch back to Notch because ActivityKit is idle or denied.
@MainActor
final class SessionPresentation: ObservableObject {
    enum Status: Equatable {
        case idle, waitingForForeground, active, stopped, failed, returningToNotch
    }

    static let preference = "sessionPresentation"
    private let defaults: UserDefaults
    private var activity: SessionLiveController?
    private var attemptedForMode = false
    private var wasForeground = false
    private var waitForNewForeground = false
    private var foregroundRetryIssued = false
    private var foregroundRetry: Task<Void, Never>?
    private let settleForeground: @MainActor () async -> Void
    private let lifecycleLog = Logger(subsystem: "io.github.eugeneb1ack.si-notch", category: "LiveActivityLifecycle")
    private var sessionsPanelOpen = false
    private var resumeAfterWidgetNavigation = false
    private var restoreTask: Task<Void, Never>?
    @Published private(set) var mode: SessionSurfaceMode = .notch
    @Published private(set) var status: Status = .idle
    @Published private(set) var utilityStatusItemVisible = true
    var onNotchVisibilityChanged: (() -> Void)?
    var foregroundSnapshot: (() -> (counts: LiveSessionCounts, foreground: Bool))?

    init(defaults: UserDefaults, settleForeground: @escaping @MainActor () async -> Void = {
        try? await Task.sleep(for: .milliseconds(250))
    }) {
        self.defaults = defaults
        self.settleForeground = settleForeground
    }
    var isSupported: Bool { activity != nil }
    var allowsNotch: Bool { mode == .notch && status != .returningToNotch }

    func attach(_ controller: SessionLiveController) {
        activity = controller
        defer { refreshUtilityStatusItem() }
        controller.recover()
        if defaults.string(forKey: Self.preference) == SessionSurfaceMode.liveActivity.rawValue {
            mode = .liveActivity
            onNotchVisibilityChanged?()
        } else {
            finishReturningToNotch()
        }
    }

    func select(_ requested: SessionSurfaceMode) {
        guard isSupported, mode != requested else { return }
        defer { refreshUtilityStatusItem() }
        restoreTask?.cancel()
        restoreTask = nil
        cancelForegroundRetry()
        sessionsPanelOpen = false
        resumeAfterWidgetNavigation = false
        if requested == .liveActivity {
            mode = requested
            status = .idle
            resetRequest()
            // The overlay must be out before request() may put a native item onscreen.
            onNotchVisibilityChanged?()
        } else {
            // Preserve mutual exclusion across asynchronous ActivityKit teardown.
            status = .returningToNotch
            mode = requested
            activity?.stop()
            finishReturningToNotch()
        }
        defaults.set(requested.rawValue, forKey: Self.preference)
    }

    func reconcile(_ counts: LiveSessionCounts, foreground: Bool, explicit: Bool = false) {
        guard let activity else { return }
        defer { refreshUtilityStatusItem() }
        if mode == .notch {
            if status == .returningToNotch && !activity.hasPendingWork && activity.isSystemSurfaceClear {
                setStatus(.idle)
                onNotchVisibilityChanged?()
            }
            return
        }
        if !foreground && wasForeground {
            waitForNewForeground = false
            foregroundRetryIssued = false
            cancelForegroundRetry()
        }
        wasForeground = foreground
        // Work becoming quiet only changes the content. It must not end the
        // activity, revive a dismissed activity, or reset the OS lifecycle.
        if activity.running {
            activity.refresh(counts)
            // A system dismissal must not be treated as a fresh start request.
            setStatus(activity.running ? .active : .stopped)
            return
        }
        // Keep the same app-owned activity alive while inspecting Sessions. If
        // no activity exists, defer new presentation until the panel closes.
        guard !sessionsPanelOpen, explicit || !attemptedForMode else { return }
        guard foreground, explicit || !waitForNewForeground else { setStatus(.waitingForForeground); return }
        // Wait for old/orphaned activity disposal before requesting a new one.
        guard !activity.hasPendingWork, activity.isSystemSurfaceClear else { return }
        attemptedForMode = true
        // This callback is synchronous. Withdraw the app icon before asking
        // macOS to insert its indicator, not in a later observation turn.
        setUtilityStatusItemVisible(false)
        activity.start(counts)
        if activity.visibilityRejected {
            attemptedForMode = false
            waitForNewForeground = true
            setStatus(.waitingForForeground)
            scheduleForegroundRetry()
        } else {
            cancelForegroundRetry()
            setStatus(activity.running ? .active : .failed)
        }
    }

    /// In-app navigation doesn't replace a system-owned popover. A widget
    /// route goes through prepareWidgetNavigation before admitting this panel.
    func beginSessionsPanel() -> Bool {
        guard mode == .liveActivity, isSupported else { return false }
        sessionsPanelOpen = true
        return true
    }

    func prepareWidgetNavigation() -> [String]? {
        guard let activity, mode == .liveActivity, !sessionsPanelOpen else { return nil }
        sessionsPanelOpen = true
        let oldIDs = activity.currentSurfaceIDs
        // Only a currently registered owned activity can be resumed. An
        // activity discarded by the user/system is intentionally not revived.
        resumeAfterWidgetNavigation = activity.hasRegisteredOwnedActivity
        activity.stop()
        return oldIDs
    }

    func waitForWidgetNavigation(_ priorIDs: [String]) async -> Bool {
        guard let activity, mode == .liveActivity, sessionsPanelOpen else { return false }
        return await activity.awaitSurfaceDismissal(priorIDs)
    }

    func endSessionsPanel() {
        sessionsPanelOpen = false
        guard resumeAfterWidgetNavigation else { return }
        resumeAfterWidgetNavigation = false
        resetRequest()
    }

    func stopNativeActivity() {
        guard mode == .liveActivity else { return }
        attemptedForMode = true
        resumeAfterWidgetNavigation = false
        cancelForegroundRetry()
        activity?.stop()
        setStatus(.stopped)
    }

    // AppKit can report this app active before ActivityKit sees the new
    // foreground process. Give just that rejection one settling turn, with
    // fresh authorization inputs. A second rejection waits for real focus
    // loss/regain, not an idle timer. Never take focus here.
    private func scheduleForegroundRetry() {
        guard foregroundSnapshot != nil, !foregroundRetryIssued else { return }
        foregroundRetryIssued = true
        lifecycleLog.info("ActivityKit rejected visibility during activation; scheduling one foreground recheck")
        foregroundRetry = Task { @MainActor [weak self, settleForeground] in
            await settleForeground()
            guard !Task.isCancelled, let self else { return }
            self.foregroundRetry = nil
            guard self.mode == .liveActivity, !self.attemptedForMode, !self.sessionsPanelOpen,
                  self.waitForNewForeground, let snapshot = self.foregroundSnapshot?() else { return }
            if snapshot.foreground {
                self.waitForNewForeground = false
                self.lifecycleLog.info("Retrying once while SI Notch remains foreground")
            }
            self.reconcile(snapshot.counts, foreground: snapshot.foreground)
        }
    }

    func cancelForegroundRetry() {
        foregroundRetry?.cancel()
        foregroundRetry = nil
    }

    func waitForForegroundRetry() async { await foregroundRetry?.value }

    private func finishReturningToNotch() {
        guard let activity, activity.hasPendingWork || !activity.isSystemSurfaceClear else {
            setStatus(.idle); onNotchVisibilityChanged?(); return
        }
        setStatus(.returningToNotch)
        onNotchVisibilityChanged?()
        restoreTask = Task { @MainActor [weak self] in
            await activity.waitForWrites()
            guard !Task.isCancelled, let self, self.mode == .notch else { return }
            // An update/end write settling isn't necessarily a visible
            // dismissal. The normal app tick handles any delayed transition.
            self.restoreTask = nil
            self.refreshUtilityStatusItem()
            if activity.isSystemSurfaceClear {
                self.setStatus(.idle)
                self.onNotchVisibilityChanged?()
            }
        }
    }

    private func refreshUtilityStatusItem() {
        let nativeIsPresented = activity.map { $0.running || !$0.isSystemSurfaceClear } ?? false
        setUtilityStatusItemVisible(mode == .notch && !nativeIsPresented)
    }

    private func setUtilityStatusItemVisible(_ visible: Bool) {
        if utilityStatusItemVisible != visible { utilityStatusItemVisible = visible }
    }

    private func setStatus(_ value: Status) { if status != value { status = value } }
    private func resetRequest() {
        attemptedForMode = false
        waitForNewForeground = false
        foregroundRetryIssued = false
    }
}
