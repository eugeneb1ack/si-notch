import AppKit
import XCTest
import SINotchCore
@testable import SINotch

@MainActor
private final class EmptyFullscreenActivityBackend: SessionLiveBackend {
    func start(_ counts: LiveSessionCounts) throws -> String { "only-a-test" }
    func update(id: String, counts: LiveSessionCounts) async {}
    func end(id: String) async {}
    func waitForDismissal(id: String) async {}
    func currentIDs() -> [String] { [] }
}

final class FullScreenTests: XCTestCase {
    @MainActor
    func testOnlyOneScreenReadPerEventAndNoneForReplay() {
        _ = NSApplication.shared
        let suite = "si-notch.fullscreen-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let model = AppModel(defaults: defaults)
        var reads = 0
        var fullScreen = false
        let adapter = PresentationPolicy(defaults: defaults, state: { model.presentationState },
            panel: { nil }, onVisibilityChange: { _ in }, onAutoDismiss: {},
            fullScreen: { reads += 1; return fullScreen })
        model.presentationPolicy = adapter
        model.onLayout = { adapter.refresh() }
        defer { adapter.stop(); model.onLayout = nil; model.presentationPolicy = nil; model.shutdown()
            defaults.removePersistentDomain(forName: suite) }
        adapter.start()
        reads = 0
        let event = ["id": "step", "event": "tool.start", "session_id": "s", "tool_name": "Bash"]
        model.inject(event)
        XCTAssertEqual(reads, 1)
        model.inject(event)
        XCTAssertEqual(reads, 1)
        fullScreen = true
        model.inject(["id": "second", "event": "tool.finish", "session_id": "s", "tool_name": "Bash"])
        XCTAssertEqual(reads, 2)
        XCTAssertTrue(adapter.isFullScreen)
        XCTAssertFalse(model.canExpandNotch)
    }

    private let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let external = CGRect(x: -1920, y: -200, width: 1920, height: 1080)

    private func topTrimmed(_ frame: CGRect, by dy: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY + dy, width: frame.width, height: frame.height - dy)
    }

    private func window(_ rect: CGRect, _ level: Int = 0, pid: pid_t = 10) -> FullScreenDetector.Window {
        .init(pid: pid, level: level, rect: rect)
    }

    private func menu(_ display: CGRect) -> FullScreenDetector.Window {
        window(CGRect(x: display.minX, y: display.minY, width: display.width, height: 33),
               Int(CGWindowLevelForKey(.mainMenuWindow)), pid: 42)
    }

    private func level(_ windows: [FullScreenDetector.Window], on screen: CGRect, workArea: CGRect,
                       options: NSApplication.PresentationOptions = [],
                       space: FullScreenDetector.SpaceEvidence = .unknown) -> Int? {
        FullScreenDetector.coveringWindowLevel(windows: windows, frontmostPID: 10, display: screen,
                                              workArea: workArea, topInset: screen == laptop ? 32 : 0,
                                              options: options, space: space)
    }

    @MainActor
    func testClosedLivePanelDoesNotArmPeriodicDetectionButManualOpenRefreshesFullscreen() {
        _ = NSApplication.shared
        let defaults = UserDefaults(suiteName: "si-notch.periodic-fullscreen.\(UUID())")!
        let model = AppModel(defaults: defaults)
        model.attachSystemActivity(SessionLiveController(backend: EmptyFullscreenActivityBackend()))
        model.sessionPresentation.select(.liveActivity)
        var fullScreen = false
        var reads = 0
        let policy = PresentationPolicy(defaults: defaults, state: { model.presentationState },
            panel: { nil }, onVisibilityChange: { _ in }, onAutoDismiss: {},
            fullScreen: { reads += 1; return fullScreen })
        model.presentationPolicy = policy
        defer { policy.stop(); model.presentationPolicy = nil }
        XCTAssertFalse(AppDelegate.requiresPeriodicPresentation(mode: .liveActivity, phase: .hidden))
        XCTAssertTrue(AppDelegate.requiresPeriodicPresentation(mode: .liveActivity, phase: .open))
        XCTAssertTrue(AppDelegate.requiresPeriodicPresentation(mode: .liveActivity, phase: .closing))
        XCTAssertTrue(AppDelegate.requiresPeriodicPresentation(mode: .notch, phase: .hidden))
        policy.setPeriodicReconciliationEnabled(false)
        policy.start()
        XCTAssertFalse(policy.hasPeriodicReconciliation)
        XCTAssertFalse(policy.isFullScreen)
        let baseline = reads
        fullScreen = true
        let delegate = AppDelegate(model: model)
        delegate.sessionLayoutChanged()
        XCTAssertEqual(reads, baseline, "An agent update in a closed live panel needs no window enumeration")
        delegate.application(NSApp, open: [URL(string: "si-notch://sessions")!])
        XCTAssertGreaterThan(reads, baseline, "An explicit Sessions route always checks the actual Space")
        XCTAssertTrue(policy.isFullScreen)
        XCTAssertFalse(model.canDrawPanel)
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(policy.hasPeriodicReconciliation)
        fullScreen = false
        policy.refresh()
        XCTAssertFalse(policy.isFullScreen, "Notifications can still refresh the state while the timer is off")
        policy.setPeriodicReconciliationEnabled(true)
        XCTAssertTrue(policy.hasPeriodicReconciliation)
        policy.setPeriodicReconciliationEnabled(false)
        XCTAssertFalse(policy.hasPeriodicReconciliation)
    }

    func testFilteringQuartzWindowsPreservesSystemMenuAndForegroundOrder() {
        let menu = Int(CGWindowLevelForKey(.mainMenuWindow))
        func window(_ pid: pid_t, _ level: Int) -> NSDictionary {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: level,
             kCGWindowAlpha as String: 0.94,
             kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 40, height: 24).dictionaryRepresentation] as NSDictionary
        }
        let raw: NSArray = [window(1, menu), window(3, 8), window(2, 4), window(4, menu),
                            window(2, -1), window(2, 0), NSDictionary()]
        let windows = FullScreenDetector.relevantWindows(in: raw, frontmostPID: 2, ownPID: 1)
        XCTAssertEqual(windows.map(\.pid), [2, 4, 2])
        XCTAssertEqual(windows.map(\.level), [4, menu, 0])
        XCTAssertEqual(windows.first?.alpha, 0.94)
    }

    @MainActor
    func testOnlyDisplayLocalFullscreenSkipsWindowEnumeration() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires a window server") }
        var reads: [FullScreenDetector.SpaceEvidence] = []
        var level: Int?
        let read: (NSScreen, FullScreenDetector.SpaceEvidence) -> Int? = { _, space in
            reads.append(space)
            return level
        }
        XCTAssertTrue(FullScreenDetector.isFullScreen(on: screen, space: .fullScreenOnDisplay, readLevel: read))
        XCTAssertTrue(reads.isEmpty)
        XCTAssertFalse(FullScreenDetector.isFullScreen(on: screen, space: .sharedFullScreenSpace, readLevel: read))
        level = 3
        XCTAssertTrue(FullScreenDetector.isFullScreen(on: screen, space: .sharedFullScreenSpace, readLevel: read))
        XCTAssertTrue(FullScreenDetector.isFullScreen(on: screen, space: .unknown, readLevel: read))
        level = nil
        XCTAssertFalse(FullScreenDetector.isFullScreen(on: screen, space: .unknown, readLevel: read))
        XCTAssertEqual(reads, [.sharedFullScreenSpace, .sharedFullScreenSpace, .unknown, .unknown])
    }

    @MainActor
    func testPointerDecisionsOnlyReadTheSpaceWhenItCanChangeDismissal() {
        let suite = "si-notch.pointer-fullscreen.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var state = IslandPresentationState()
        var fullscreen = false
        var reads = 0, overviewReads = 0
        let adapter = PresentationPolicy(defaults: defaults, state: { state }, panel: { nil },
            onVisibilityChange: { _ in }, onAutoDismiss: {}, fullScreen: { reads += 1; return fullscreen },
            missionControl: { overviewReads += 1; return false })
        XCTAssertFalse(adapter.shouldDismissForOutsideClick)
        XCTAssertFalse(adapter.canCollapseOnMouseLeave)
        state.isExpanded = true
        XCTAssertTrue(adapter.canCollapseOnMouseLeave)
        XCTAssertEqual(reads, 0)

        state.hasPendingRequest = true
        XCTAssertFalse(adapter.shouldDismissForOutsideClick)
        XCTAssertFalse(adapter.canCollapseOnMouseLeave)
        XCTAssertEqual(reads, 2)
        fullscreen = true
        XCTAssertTrue(adapter.shouldDismissForOutsideClick)
        XCTAssertTrue(adapter.canCollapseOnMouseLeave)
        XCTAssertEqual(reads, 4)

        state.admitsNativeFullscreenSessions = true
        XCTAssertFalse(adapter.shouldDismissForOutsideClick)
        XCTAssertFalse(adapter.canCollapseOnMouseLeave)
        state.admitsNativeFullscreenSessions = false
        defaults.set(false, forKey: "hideInFullScreen")
        XCTAssertFalse(adapter.shouldDismissForOutsideClick)
        XCTAssertFalse(adapter.canCollapseOnMouseLeave)
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(overviewReads, 0)
    }

    @MainActor
    func testAutomaticRevealSkipsIrrelevantFullscreenReadsButAlwaysRespectsMissionControl() {
        _ = NSApplication.shared
        let suite = "si-notch.reveal-fullscreen.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var state = IslandPresentationState(isSettingsVisible: true)
        var overview = false, fullscreen = false
        var reads = 0
        let adapter = PresentationPolicy(defaults: defaults, state: { state }, panel: { nil },
            onVisibilityChange: { _ in }, onAutoDismiss: {}, fullScreen: { reads += 1; return fullscreen },
            missionControl: { overview })
        XCTAssertFalse(adapter.canAutomaticallyReveal(for: nil))
        state.isSettingsVisible = false
        overview = true
        XCTAssertFalse(adapter.canAutomaticallyReveal(for: nil))
        XCTAssertEqual(reads, 0)
        overview = false
        XCTAssertTrue(adapter.canAutomaticallyReveal(for: nil))
        fullscreen = true
        XCTAssertFalse(adapter.canAutomaticallyReveal(for: nil))
        XCTAssertEqual(reads, 2)
        defaults.set(false, forKey: "hideInFullScreen")
        XCTAssertTrue(adapter.canAutomaticallyReveal(for: nil))
        overview = true
        XCTAssertFalse(adapter.canAutomaticallyReveal(for: nil))
        XCTAssertEqual(reads, 2)
    }

    func testSpaceProbeRequiresTheAuxiliaryControlToBeOnTheActiveSpace() {
        XCTAssertEqual(FullscreenSpaceProbe.Reading(desktop: true, auxiliary: true), .desktop)
        XCTAssertEqual(FullscreenSpaceProbe.Reading(desktop: false, auxiliary: true), .fullScreen)
        XCTAssertEqual(FullscreenSpaceProbe.Reading(desktop: false, auxiliary: false), .unknown)
        XCTAssertEqual(FullscreenSpaceProbe.Reading(desktop: true, auxiliary: false), .unknown)
    }

    func testAppKitNativeFullscreenAndDesktopFillCanHaveIdenticalGeometryAndFlags() {
        let fill = topTrimmed(laptop, by: 33)
        let sameWindowList = [menu(laptop), window(fill)]
        XCTAssertNil(level(sameWindowList, on: laptop, workArea: fill))
        XCTAssertEqual(level(sameWindowList, on: laptop, workArea: fill, space: .fullScreenOnDisplay), 0)
    }

    func testDisplayLocalSpaceEvidenceSurvivesActivationOfOtherScreen() {
        let fill = topTrimmed(laptop, by: 33)
        let bothScreens = [menu(laptop), window(fill, pid: 20), menu(external), window(external)]
        XCTAssertEqual(level(bothScreens, on: laptop, workArea: fill, space: .fullScreenOnDisplay), 0)
        XCTAssertNil(level(bothScreens, on: external, workArea: external),
                     "Only the display whose probe detected fullscreen should hide")
        XCTAssertEqual(FullScreenDetector.coveringWindowLevel(windows: [], frontmostPID: nil,
                       display: laptop, workArea: fill, topInset: 32, options: [], space: .fullScreenOnDisplay), 0)
    }

    func testSharedSpaceUsesWindowGeometryToScopeItsSignal() {
        let fill = topTrimmed(laptop, by: 33)
        let windows = [menu(laptop), menu(external), window(external), window(fill)]
        XCTAssertEqual(level(windows, on: external, workArea: external, space: .sharedFullScreenSpace), 0)
        XCTAssertNil(level(windows, on: laptop, workArea: fill, space: .sharedFullScreenSpace))
    }

    func testFillBelowNotchWithAutoHidingDockDoesNotHideIsland() {
        let fill = topTrimmed(laptop, by: 33)
        XCTAssertNil(level([menu(laptop), window(fill)], on: laptop, workArea: fill))
        XCTAssertNil(level([window(fill)], on: laptop, workArea: fill, options: [.autoHideDock, .autoHideMenuBar]))
        XCTAssertEqual(level([menu(laptop), window(fill)], on: laptop, workArea: fill, options: [.fullScreen]), 0,
                       "Moving to the top edge to show the native menu must not leave fullscreen.")
        XCTAssertEqual(level([window(fill)], on: laptop, workArea: fill, options: [.hideDock, .hideMenuBar]), 0)
        XCTAssertEqual(level([window(fill, 3)], on: laptop, workArea: fill), 3,
                       "A genuinely elevated borderless player can begin beneath the camera without flags.")
    }

    func testHiddenDesktopFurnitureIsNotEvidenceForAmbiguousNormalWindow() {
        for screen in [laptop, external] {
            XCTAssertNil(level([window(screen)], on: screen, workArea: screen, options: [.autoHideDock, .autoHideMenuBar]))
            XCTAssertEqual(level([window(screen)], on: screen, workArea: screen, options: [.fullScreen]), 0)
            XCTAssertEqual(level([window(screen, 3)], on: screen, workArea: screen), 3,
                           "An elevated edge-to-edge player isn't a standard Fill window.")
        }
    }

    func testIndependentBorderlessPlaybackChecksOnlyItsOwnMenuAndDisplay() {
        let workArea = topTrimmed(external, by: 25)
        XCTAssertEqual(level([menu(laptop), window(external)], on: external, workArea: workArea), 0)
        XCTAssertNil(level([menu(external), window(external)], on: external, workArea: workArea))
        XCTAssertNil(level([window(external.insetBy(dx: -200, dy: 0))], on: external, workArea: workArea))
        XCTAssertNil(level([window(external, pid: 99)], on: external, workArea: workArea))
    }

    func testNativeFlagsDontTurnSameAppsFillOnOtherDisplayIntoFullscreen() {
        let fill = topTrimmed(laptop, by: 33)
        let windows = [menu(laptop), window(external), window(fill)]
        XCTAssertNil(level(windows, on: laptop, workArea: fill, options: [.fullScreen]))
        XCTAssertEqual(level(windows, on: external, workArea: external, options: [.fullScreen]), 0)
    }

    func testNativeSplitBrowserKeepsHoverAbovePlayerButDoesNotJoinDifferentOwners() {
        let toolbar = CGRect(x: 0, y: 33, width: 1512, height: 47)
        let content = topTrimmed(laptop, by: 80)
        XCTAssertEqual(level([window(toolbar, 3), window(content)], on: laptop, workArea: laptop, options: [.fullScreen]), 3)
        XCTAssertEqual(level([window(toolbar, 3), window(laptop)], on: laptop, workArea: laptop, options: [.fullScreen]), 3,
                       "An edge-to-edge base window must not mask a higher player toolbar at the reveal zone.")
        XCTAssertNil(level([window(toolbar, 3, pid: 42), window(content)], on: laptop, workArea: laptop, options: [.fullScreen]))
    }

    func testSplitFullscreenBrowserToolbarAndContentCoverDisplayTogether() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let toolbar = CGRect(x: 0, y: 33, width: 1512, height: 47)
        let content = CGRect(x: 0, y: 80, width: 1512, height: 902)
        XCTAssertTrue(FullScreenDetector.coversDisplay([content, toolbar], display: display, topInset: 32))
        XCTAssertFalse(FullScreenDetector.coversDisplay([content], display: display, topInset: 32))
        XCTAssertFalse(FullScreenDetector.coversDisplay([toolbar, content.offsetBy(dx: 0, dy: 8)], display: display, topInset: 32))
        XCTAssertFalse(FullScreenDetector.coversDisplay([toolbar, content.offsetBy(dx: 1512, dy: 0)], display: display, topInset: 32))
        let external = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        XCTAssertTrue(FullScreenDetector.coversDisplay([
            CGRect(x: -1920, y: -200, width: 1920, height: 50),
            CGRect(x: -1920, y: -150, width: 1920, height: 1030)
        ], display: external, topInset: 0))
    }

    func testDisplayCoverageAllowsCameraInsetButRejectsMaximizedAndOtherDisplayWindows() {
        let display = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        XCTAssertTrue(FullScreenDetector.coversDisplay(display, display: display, topInset: 37))
        XCTAssertTrue(FullScreenDetector.coversDisplay(CGRect(x: 0, y: 37, width: 1728, height: 1080), display: display, topInset: 37))
        XCTAssertFalse(FullScreenDetector.coversDisplay(CGRect(x: 0, y: 38, width: 1728, height: 1000), display: display, topInset: 37))
        XCTAssertFalse(FullScreenDetector.coversDisplay(CGRect(x: 1728, y: 0, width: 1728, height: 1117), display: display, topInset: 37))
        let external = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        XCTAssertTrue(FullScreenDetector.coversDisplay(external, display: external, topInset: 0))
    }

    @MainActor
    func testFullscreenSuppressesAmbientRoutesButAcceptsAnExplicitMenuOpen() async throws {
        _ = NSApplication.shared
        let model = AppModel(defaults: UserDefaults(suiteName: "si-notch.fullscreen-tests." + UUID().uuidString)!)
        var fullScreen = false
        var visible = false
        var focusCount = 0
        let adapter = PresentationPolicy(defaults: model.defaults, state: { model.presentationState }, panel: { nil },
            onVisibilityChange: { visible = $0 }, onAutoDismiss: {}, fullScreen: { fullScreen },
            onFullScreenChange: { _ in model.hover(false); model.setExpanded(false, origin: .automatic) })
        model.presentationPolicy = adapter
        model.onLayout = { adapter.refresh() }
        model.focusPanel = { focusCount += 1 }
        defer { adapter.stop(); model.presentationPolicy = nil; model.shutdown() }
        adapter.start()
        model.setExpanded(true)
        XCTAssertTrue(visible)
        XCTAssertEqual(focusCount, 1)
        fullScreen = true
        adapter.refresh()
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(visible)
        XCTAssertFalse(model.canExpandNotch)
        XCTAssertFalse(adapter.canAutomaticallyReveal(for: nil))
        model.defaults.set(true, forKey: "keepOpen")
        model.defaults.set(false, forKey: "collapseOnMouseLeave")
        model.hoverLocation = { .zero }
        model.hover(true)
        model.setExpanded(true)
        model.reveal()
        model.revealLiveSessions()
        try await Task.sleep(for: .milliseconds(430))
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(model.pointerInside)
        XCTAssertFalse(visible)
        XCTAssertEqual(focusCount, 1, "An invisible overlay must not steal keyboard focus")
        XCTAssertEqual(model.tab, .sessions, "A blocked expansion does not change the current tab")
        let delegate = AppDelegate(model: model)
        delegate.openIslandFromMenu()
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(visible)
        XCTAssertNotNil(model.menuFullscreenDisplayID)
        XCTAssertFalse(adapter.canAutomaticallyReveal(for: nil))
        model.setExpanded(false)
        XCTAssertNil(model.menuFullscreenDisplayID)
        XCTAssertFalse(visible)
        delegate.toggleIsland()
        model.hover(true)
        XCTAssertFalse(model.expanded)
        fullScreen = false
        adapter.refresh()
        XCTAssertTrue(visible)
        XCTAssertFalse(model.expanded)
    }

    @MainActor
    func testChangingHiddenReasonReconcilesTheStrictFullscreenDecision() {
        _ = NSApplication.shared
        let defaults = UserDefaults(suiteName: "si-notch.fullscreen-tests." + UUID().uuidString)!
        defaults.set(true, forKey: "showOnlyWithSessions")
        var fullscreen = false
        var reconciliations = 0
        let adapter = PresentationPolicy(defaults: defaults, state: { .init() }, panel: { nil },
            onVisibilityChange: { _ in reconciliations += 1 }, onAutoDismiss: {}, fullScreen: { fullscreen })
        adapter.start()
        defer { adapter.stop() }
        XCTAssertEqual(adapter.currentDecision?.hiddenReason, .noSessions)
        fullscreen = true
        adapter.refresh()
        XCTAssertEqual(adapter.currentDecision?.hiddenReason, .fullScreen)
        XCTAssertEqual(reconciliations, 2, "A hidden-to-hidden transition must publish the fullscreen suppression state")
        adapter.refresh()
        XCTAssertEqual(reconciliations, 2, "Routine polling must not interrupt an animation")
        fullscreen = false
        adapter.refresh()
        XCTAssertEqual(reconciliations, 3)
    }
}
