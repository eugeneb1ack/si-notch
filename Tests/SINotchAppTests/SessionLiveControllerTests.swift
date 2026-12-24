import XCTest
import AppKit
import Combine
#if SI_NATIVE_LIVE_ACTIVITY
import WidgetKit
#endif
@testable import SINotch

@MainActor
private final class ActivityRecorder: SessionLiveBackend {
    var ids: [String] = []
    var calls: [String] = []
    var next = 1
    var deny = false
    var rejectVisibility = false
    var suspendEnd = false
    var releaseEnd: CheckedContinuation<Void, Never>?
    var lingeringVisibility: [String] = []
    var dismissalWaiter: CheckedContinuation<Void, Never>?
    var whenStarting: (() -> Void)?
    var navigationTokens: [String: UUID] = [:]
    var visibleActivityIDs: [String] { ids + lingeringVisibility }
    func start(_ counts: LiveSessionCounts) throws -> String {
        whenStarting?()
        if rejectVisibility { throw SessionLiveStartError.visibility }
        if deny { throw NSError(domain: "ActivityAuthorization", code: 1) }
        let id = String(next)
        next += 1
        ids.append(id)
        calls.append("start:\(id):\(counts.working):\(counts.attention)")
        return id
    }
    func update(id: String, counts: LiveSessionCounts) async {
        calls.append("update:\(id):\(counts.working):\(counts.attention)")
        await Task.yield()
    }
    func end(id: String) async {
        calls.append("end:\(id)")
        if suspendEnd { await withCheckedContinuation { releaseEnd = $0 } }
        ids.removeAll { $0 == id }
        await Task.yield()
    }
    func waitForDismissal(id: String) async {
        guard lingeringVisibility.contains(id) else { return }
        await withCheckedContinuation { dismissalWaiter = $0 }
    }
    func confirmDismissal(of id: String) {
        lingeringVisibility.removeAll { $0 == id }
        dismissalWaiter?.resume()
        dismissalWaiter = nil
    }
    func matchesWidgetNavigation(id: String, token: UUID) -> Bool {
        ids.contains(id) && navigationTokens[id] == token
    }
    func currentIDs() -> [String] { ids }
}

@MainActor
final class SessionLiveControllerTests: XCTestCase {
    let work = LiveSessionCounts(working: 1, attention: 0)
    let blocked = LiveSessionCounts(working: 0, attention: 2)
    let idle = LiveSessionCounts(working: 0, attention: 0)
    func testOnlyUserCanStartAndCountsNeverIncludePrivateText() async throws {
        let backend = ActivityRecorder(), driver = SessionLiveController(backend: backend)
        driver.refresh(work)
        XCTAssertTrue(backend.calls.isEmpty)
        driver.start(idle); driver.start(work); driver.refresh(work)
        await driver.waitForWrites()
        XCTAssertEqual(backend.calls, ["start:1:0:0", "update:1:1:0"])
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(work)) as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["working", "attention", "needsApproval"])
        XCTAssertEqual(payload["working"] as? Int, 1); XCTAssertEqual(payload["needsApproval"] as? Bool, false)
    }
    func testWritesCoalesceAndIdleUpdatesWithoutEndingTheActivity() async {
        let backend = ActivityRecorder(), driver = SessionLiveController(backend: backend)
        driver.start(work); driver.refresh(.init(working: 1, attention: 1)); driver.refresh(blocked)
        await driver.waitForWrites()
        driver.refresh(idle); await driver.waitForWrites()
        driver.refresh(idle); driver.refresh(work)
        await driver.waitForWrites()
        XCTAssertEqual(backend.calls, ["start:1:1:0", "update:1:0:2", "update:1:0:0", "update:1:1:0"])
        XCTAssertTrue(driver.running)
    }
    func testStopAndRestartNeverEndsNewActivity() async {
        let backend = ActivityRecorder(), driver = SessionLiveController(backend: backend)
        driver.start(work); driver.refresh(blocked); driver.stop(); driver.start(work)
        await driver.waitForWrites()
        XCTAssertEqual(backend.ids, ["2"])
        XCTAssertEqual(backend.calls.filter { $0.hasPrefix("update") }, [])
        XCTAssertTrue(driver.running)
    }
    func testRespectsSystemDismissalAndExplicitDenial() async {
        let backend = ActivityRecorder(), driver = SessionLiveController(backend: backend)
        backend.deny = true; driver.start(work)
        XCTAssertFalse(driver.running); XCTAssertTrue(driver.startFailed)
        driver.refresh(work); XCTAssertTrue(backend.calls.isEmpty)
        backend.deny = false; driver.start(work); backend.ids = []
        driver.refresh(work); await driver.waitForWrites()
        driver.refresh(work)
        XCTAssertFalse(driver.running); XCTAssertFalse(driver.startFailed)
        XCTAssertEqual(backend.calls.filter { $0.hasPrefix("start") }.count, 1)
    }
    func testCardInvitationBelongsToTheCurrentlyRegisteredActivity() async {
        let backend = ActivityRecorder(), driver = SessionLiveController(backend: backend)
        let previous = UUID(), current = UUID()
        backend.navigationTokens = ["1": previous, "2": current]
        driver.start(work)
        XCTAssertTrue(driver.acceptsWidgetNavigation(previous))
        XCTAssertFalse(driver.acceptsWidgetNavigation(current))
        driver.stop()
        XCTAssertFalse(driver.acceptsWidgetNavigation(previous), "Replayed clicks cannot reopen the panel")
        await driver.waitForWrites()
        driver.start(idle)
        XCTAssertTrue(driver.acceptsWidgetNavigation(current))
        XCTAssertFalse(driver.acceptsWidgetNavigation(previous))
        backend.ids = []
        XCTAssertFalse(driver.acceptsWidgetNavigation(current), "A macOS dismissal invalidates the link immediately")
    }

    func testCardInvitationParsingRejectsOrdinaryRouteQueryFragmentAndForeignHost() throws {
        let token = UUID()
        let url = LiveSessionsLink.url(token: token)
        XCTAssertEqual(LiveSessionsLink.token(from: url), token)
        for invalid in ["si-notch://sessions", "si-notch://sessions/", url.absoluteString + "?extra=x",
                        url.absoluteString + "#fragment", url.absoluteString + "/",
                        "si-notch://work/" + token.uuidString.lowercased()] {
            XCTAssertNil(LiveSessionsLink.token(from: try XCTUnwrap(URL(string: invalid))))
        }
    }

    #if SI_NATIVE_LIVE_ACTIVITY
    func testLegacyAttributesCanDecodeWithNoCardInvitation() throws {
        guard #available(macOS 27.3, *) else { throw XCTSkip("Requires ActivityKit on macOS") }
        let legacy = Data(#"{"companion":"cat"}"#.utf8)
        let decoded = try JSONDecoder().decode(NotchSessionAttributes.self, from: legacy)
        XCTAssertEqual(decoded.companion, "cat")
        XCTAssertNil(decoded.navigationToken)
        let current = NotchSessionAttributes(companion: "cat", navigationToken: UUID())
        XCTAssertEqual(try JSONDecoder().decode(NotchSessionAttributes.self,
            from: JSONEncoder().encode(current)).navigationToken, current.navigationToken)
    }
    #endif

    func testAllCompanionAssetsUseTheOriginalRasterAtBothScreenScales() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try LiveCompanionArtwork.export(to: dir)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(CompanionStyle.allCases.count, 10)
        XCTAssertEqual(files.count, CompanionStyle.allCases.count * 4 * 2)
        for file in files {
            let resolution = file.contains("@2x") ? 40 : 20
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: dir.appendingPathComponent(file))))
            XCTAssertEqual(bitmap.pixelsWide, resolution); XCTAssertEqual(bitmap.pixelsHigh, resolution)
        }
        let quiet = try Data(contentsOf: dir.appendingPathComponent("live-cat-idle@2x.png"))
        let work = try Data(contentsOf: dir.appendingPathComponent("live-cat-working@2x.png"))
        XCTAssertNotEqual(quiet, work)
        let wait = try Data(contentsOf: dir.appendingPathComponent("live-cat-waiting@2x.png"))
        let approval = try Data(contentsOf: dir.appendingPathComponent("live-cat-approval@2x.png"))
        XCTAssertNotEqual(work,wait); XCTAssertNotEqual(wait,approval)
        XCTAssertThrowsError(try LiveCompanionArtwork.export(to: dir))
    }
    func testColdStartCleansOrphansWithoutStartingNewActivity() async {
        let backend = ActivityRecorder(), driver = SessionLiveController(backend: backend)
        backend.ids = ["old"]
        driver.recover(); driver.recover(); await driver.waitForWrites()
        XCTAssertEqual(backend.calls, ["end:old"])
        XCTAssertFalse(driver.running)
    }
    func testCountsUseVisibilityRulesAndIgnoreCompletedOrIdleSessions() {
        let d = UserDefaults(suiteName: "si-notch.activity-tests.\(UUID())")!
        d.set("/sensitive", forKey: "blockedDirectories")
        let model = AppModel(defaults: d)
        for (id, event, path) in [("a","agent.working","/one"),("b","agent.waiting","/two"),("c","agent.completed","/three"),("d","agent.working","/sensitive"),("e","agent.failed","/five")] {
            model.inject(["event":event, "session_id":id, "provider":"custom", "project_path":path, "title":"Task"])
        }
        XCTAssertEqual(model.liveSessionCounts, .init(working: 1, attention: 1))
        model.tab = .crons; model.search = "old"
        model.revealLiveSessions()
        XCTAssertEqual(model.tab, .sessions); XCTAssertEqual(model.search, "")
        XCTAssertEqual(model.activeFilter, "Внимание")
        model.paused = true
        XCTAssertFalse(model.liveSessionCounts.hasWork)
    }
}


@MainActor
final class SessionPresentationTests: XCTestCase {
    private let work = LiveSessionCounts(working: 2, attention: 1)
    private let attention = LiveSessionCounts(working: 0, attention: 1, needsApproval: true)
    private let empty = LiveSessionCounts(working: 0, attention: 0)

    private func context(settleForeground: @escaping @MainActor () async -> Void = {}) ->
        (UserDefaults, ActivityRecorder, SessionLiveController, SessionPresentation) {
        let defaults = UserDefaults(suiteName: "si-notch.session-presentation.\(UUID())")!
        let backend = ActivityRecorder()
        let driver = SessionLiveController(backend: backend)
        return (defaults, backend, driver, SessionPresentation(defaults: defaults, settleForeground: settleForeground))
    }

    func testLiveOverlayRequiresExplicitAdmissionAndHasNoCollapsedSurface() {
        let (defaults, backend, driver, _) = context()
        let model = AppModel(defaults: defaults)
        model.attachSystemActivity(driver)
        model.sessionPresentation.select(.liveActivity)
        XCTAssertFalse(model.canDrawPanel)
        model.setExpanded(true, origin: .manual)
        model.reveal()
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(model.canDrawPanel)
        XCTAssertTrue(model.admitLivePanel())
        model.setExpanded(true, origin: .automatic)
        XCTAssertFalse(model.expanded)
        model.setExpanded(true)
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(model.canDrawPanel)
        model.setExpanded(false)
        XCTAssertEqual(model.livePanelPhase, .closing)
        XCTAssertFalse(model.canExpandNotch)
        XCTAssertTrue(model.canDrawPanel, "Only retain the window for the collapse animation")
        model.releaseLivePanel()
        XCTAssertFalse(model.canDrawPanel)
        XCTAssertTrue(backend.calls.isEmpty, "Opening or closing the panel cannot start an activity itself")
    }

    func testLiveOverlayRejectsAnExplicitTapDuringNativeFullscreen() {
        _ = NSApplication.shared
        let (defaults, _, driver, _) = context()
        let model = AppModel(defaults: defaults)
        model.attachSystemActivity(driver)
        model.sessionPresentation.select(.liveActivity)
        var fullScreen = true
        let policy = PresentationPolicy(defaults: defaults, state: { model.presentationState },
            panel: { nil }, onVisibilityChange: { _ in }, onAutoDismiss: {}, fullScreen: { fullScreen })
        model.presentationPolicy = policy
        policy.start()
        defer { policy.stop(); model.presentationPolicy = nil }
        XCTAssertFalse(model.admitLivePanel())
        XCTAssertFalse(model.canDrawPanel)
        fullScreen = false
        policy.refresh()
        XCTAssertTrue(model.admitLivePanel())
        XCTAssertTrue(model.canDrawPanel)
    }

    func testFullscreenAdmissionIsExplicitTransientAndCannotBecomeAmbient() {
        _ = NSApplication.shared
        let (defaults, _, driver, _) = context()
        let model = AppModel(defaults: defaults)
        model.attachSystemActivity(driver)
        model.sessionPresentation.select(.liveActivity)
        var decisions: [Bool] = []
        let policy = PresentationPolicy(defaults: defaults, state: { model.presentationState },
            panel: { nil }, onVisibilityChange: { decisions.append($0) }, onAutoDismiss: {}, fullScreen: { true })
        model.presentationPolicy = policy
        defaults.set(true, forKey: "showOnlyWithSessions")
        policy.start()
        defer { policy.stop(); model.presentationPolicy = nil }

        XCTAssertFalse(model.admitLivePanel())
        model.reveal()
        model.setExpanded(true, origin: .hover)
        XCTAssertFalse(model.expanded)
        XCTAssertEqual(policy.currentDecision?.hiddenReason, .fullScreen)

        XCTAssertTrue(model.admitLivePanel(explicitFullscreenCard: true))
        model.setExpanded(true, origin: .automatic)
        XCTAssertFalse(model.expanded)
        model.setExpanded(true)
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(model.livePanelAdmittedInFullscreen)
        XCTAssertTrue(policy.isFullScreen, "Do not override physical fullscreen state")
        XCTAssertTrue(policy.currentDecision?.isVisible == true)
        XCTAssertFalse(policy.canAutomaticallyReveal(for: nil))
        XCTAssertTrue(AppDelegate.sessionsPanelBehavior(inFullscreen: true).contains(.canJoinAllApplications))
        XCTAssertFalse(AppDelegate.sessionsPanelBehavior(inFullscreen: false).contains(.canJoinAllApplications))

        XCTAssertTrue(model.handlePanelKey(53, characters: nil))
        XCTAssertEqual(model.livePanelPhase, .closing)
        XCTAssertTrue(model.canDrawPanel, "Allow only the existing close animation")
        XCTAssertFalse(model.canExpandNotch)
        model.releaseLivePanel()
        policy.refresh()
        XCTAssertFalse(model.livePanelAdmittedInFullscreen)
        XCTAssertFalse(model.canDrawPanel)
        XCTAssertEqual(policy.currentDecision?.hiddenReason, .fullScreen)
        XCTAssertEqual(decisions, [false, true, false])
    }

    func testDefaultsToNotchAndOldBuildDoesNotOverwriteTheStoredChoice() {
        let (defaults, backend, driver, mode) = context()
        mode.attach(driver)
        XCTAssertTrue(mode.allowsNotch)
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(backend.calls.isEmpty)
        defaults.set(SessionSurfaceMode.liveActivity.rawValue, forKey: SessionPresentation.preference)
        let older = SessionPresentation(defaults: defaults)
        older.select(.liveActivity)
        XCTAssertEqual(defaults.string(forKey: SessionPresentation.preference), "liveActivity")
        XCTAssertTrue(older.allowsNotch)
        XCTAssertFalse(older.isSupported)
    }

    func testWidgetNavigationWaitsForDismissalAndReturnsOnceAtLegitimateForeground() async throws {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        backend.lingeringVisibility = ["1"]
        let id = try XCTUnwrap(mode.prepareWidgetNavigation())
        XCTAssertNil(mode.prepareWidgetNavigation(), "Repeated routes must coalesce while the OS is dismissing")
        let handoff = Task { await mode.waitForWidgetNavigation(id) }
        await driver.waitForWrites()
        for _ in 0..<100 where backend.dismissalWaiter == nil { await Task.yield() }
        XCTAssertNotNil(backend.dismissalWaiter, "An end write alone is not a dismissal")
        XCTAssertFalse(driver.running)
        XCTAssertFalse(driver.isSystemSurfaceClear)
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(backend.calls, ["start:1:2:1", "end:1"])
        backend.confirmDismissal(of: "1")
        let admitted = await handoff.value
        XCTAssertTrue(admitted)
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(backend.ids.isEmpty, "Don't restore over the inspection panel")
        mode.endSessionsPanel()
        mode.reconcile(empty, foreground: false)
        XCTAssertTrue(backend.ids.isEmpty, "Don't take focus to restore")
        mode.reconcile(empty, foreground: true)
        mode.reconcile(empty, foreground: true)
        XCTAssertEqual(backend.calls, ["start:1:2:1", "end:1", "start:2:0:0"])
        XCTAssertFalse(mode.utilityStatusItemVisible)
    }

    func testExplicitEndDuringWidgetNavigationPreventsAutomaticRestoration() async throws {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        let prior = try XCTUnwrap(mode.prepareWidgetNavigation())
        let admitted = await mode.waitForWidgetNavigation(prior)
        XCTAssertTrue(admitted)
        mode.stopNativeActivity()
        mode.endSessionsPanel()
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .stopped)
        XCTAssertEqual(backend.calls, ["start:1:2:1", "end:1"])
    }

    func testChangingModeDuringWidgetDismissalCannotRestoreOrAdmitLivePanel() async throws {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        let prior = try XCTUnwrap(mode.prepareWidgetNavigation())
        mode.select(.notch)
        let admitted = await mode.waitForWidgetNavigation(prior)
        XCTAssertFalse(admitted)
        await driver.waitForWrites()
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(mode.allowsNotch)
        XCTAssertEqual(backend.calls, ["start:1:2:1", "end:1"])
    }

    func testNativeIDSurvivesRepeatedSessionsNavigationAndFocusChanges() async {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        for _ in 0..<12 {
            XCTAssertTrue(mode.beginSessionsPanel())
            XCTAssertTrue(mode.beginSessionsPanel(), "Repeated taps keep the same panel and activity")
            mode.reconcile(attention, foreground: false)
            await driver.waitForWrites()
            mode.endSessionsPanel()
            mode.reconcile(attention, foreground: false)
            XCTAssertFalse(mode.utilityStatusItemVisible, "Never flash an app-owned icon")
            XCTAssertFalse(mode.allowsNotch, "Never flash the collapsed app overlay")
        }
        XCTAssertEqual(mode.status, .active)
        XCTAssertEqual(backend.ids, ["1"])
        XCTAssertEqual(backend.calls, ["start:1:2:1", "update:1:0:1"])
    }

    func testOrdinaryMenuIsExclusiveToNotchEvenWhenNativeIsDeniedOrStopped() {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        var visibility: [Bool] = []
        let recording = mode.$utilityStatusItemVisible.sink { visibility.append($0) }
        XCTAssertTrue(mode.utilityStatusItemVisible)
        mode.select(.liveActivity)
        mode.reconcile(empty, foreground: false)
        XCTAssertFalse(mode.utilityStatusItemVisible)
        backend.deny = true
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .failed)
        mode.stopNativeActivity()
        XCTAssertEqual(mode.status, .stopped)
        XCTAssertFalse(mode.utilityStatusItemVisible)
        mode.select(.notch)
        XCTAssertTrue(mode.utilityStatusItemVisible)
        XCTAssertEqual(visibility, [true, false, true])
        withExtendedLifetime(recording) {}
    }

    func testInspectionDoesNotStartAnAbsentActivityOverThePanel() {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: false)
        XCTAssertTrue(mode.beginSessionsPanel())
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(backend.calls.isEmpty)
        mode.endSessionsPanel()
        mode.reconcile(empty, foreground: true)
        XCTAssertEqual(backend.ids, ["1"])
        XCTAssertEqual(backend.calls, ["start:1:0:0"])
    }

    func testSessionsNavigationNeverRecreatesAUserDismissedActivity() async {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        backend.ids = []
        XCTAssertTrue(mode.beginSessionsPanel())
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .stopped)
        mode.endSessionsPanel()
        mode.reconcile(work, foreground: true)
        await driver.waitForWrites()
        XCTAssertTrue(backend.ids.isEmpty)
    }

    func testChangingModeClearsTheSessionPanelAdmissionAndEndsNative() async {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(mode.beginSessionsPanel())
        mode.select(.notch)
        XCTAssertFalse(mode.beginSessionsPanel())
        XCTAssertFalse(mode.allowsNotch)
        await driver.waitForWrites()
        for _ in 0..<100 where !mode.allowsNotch { await Task.yield() }
        XCTAssertTrue(mode.allowsNotch)
        XCTAssertEqual(backend.calls, ["start:1:2:1", "end:1"])
    }

    func testWorkFinishingBehindThePanelKeepsTheSameQuietActivity() async {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(mode.beginSessionsPanel())
        mode.reconcile(empty, foreground: false)
        await driver.waitForWrites()
        mode.endSessionsPanel()
        mode.reconcile(empty, foreground: false)
        XCTAssertEqual(mode.status, .active)
        XCTAssertEqual(backend.calls, ["start:1:2:1", "update:1:0:0"])
    }

    func testQuietLiveModeRequiresForegroundAndPreservesIdentifierAsWorkStarts() async {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(empty, foreground: false)
        XCTAssertEqual(mode.status, .waitingForForeground)
        XCTAssertFalse(mode.utilityStatusItemVisible)
        XCTAssertTrue(backend.calls.isEmpty)
        mode.reconcile(empty, foreground: true)
        XCTAssertEqual(mode.status, .active)
        XCTAssertFalse(mode.utilityStatusItemVisible)
        mode.reconcile(work, foreground: false)
        await driver.waitForWrites()
        XCTAssertEqual(backend.calls, ["start:1:0:0", "update:1:2:1"])
    }

    func testSessionsURLAllowlistRejectsOtherRoutesAndPayloads() throws {
        for url in ["si-notch://sessions", "si-notch://sessions/"] {
            XCTAssertTrue(AppDelegate.acceptsSessionsURL(try XCTUnwrap(URL(string: url))))
        }
        for url in ["si-notch://settings", "si-notch://sessions//", "si-notch://sessions/detail",
                    "si-notch://sessions?", "si-notch://sessions/?x=1", "si-notch://sessions#settings",
                    "si-notch://user@sessions", "si-notch://sessions:1", "https://sessions/",
                    "si-notch://%73essions", "si-notch:sessions", "si-notch://sessions.evil/"] {
            XCTAssertFalse(AppDelegate.acceptsSessionsURL(try XCTUnwrap(URL(string: url))), url)
        }
    }

    func testLiveHoverCanCloseOnlyAfterPhysicalEntryAndRearmsOnReopen() async throws {
        let (defaults, backend, driver, _) = context()
        defaults.set(true, forKey: "collapseOnMouseLeave")
        let model = AppModel(defaults: defaults)
        model.attachSystemActivity(driver)
        model.sessionPresentation.select(.liveActivity)
        model.hoverLocation = { .zero }
        XCTAssertTrue(model.admitLivePanel())
        model.setExpanded(true)
        model.hover(true); model.hover(false)
        XCTAssertTrue(model.expanded, "Initial tracking while the window moves cannot dismiss the panel")
        XCTAssertNil(model.expansionTimer)
        model.hover(true)
        model.recordPhysicalEntryIntoLivePanel()
        model.hover(false)
        XCTAssertNotNil(model.expansionTimer)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(model.livePanelPhase, .closing)
        XCTAssertFalse(model.expanded)
        model.releaseLivePanel()
        XCTAssertTrue(model.admitLivePanel())
        model.setExpanded(true)
        model.hover(true); model.hover(false)
        XCTAssertTrue(model.expanded, "Closing and reopening does not retain the previous pointer entry")
        XCTAssertNil(model.expansionTimer)
        model.hover(true)
        model.recordPhysicalEntryIntoLivePanel()
        defaults.set(true, forKey: "keepOpen")
        model.hover(false)
        XCTAssertTrue(model.expanded, "Retain the existing keepOpen preference")
        XCTAssertNil(model.expansionTimer)
        XCTAssertEqual(backend.calls, [])
    }

    func testRegisteredURLClosesPreviouslyPresentedSettingsWithoutOpeningAnyWindowInFullscreen() {
        _ = NSApplication.shared
        let (defaults, _, driver, _) = context()
        let model = AppModel(defaults: defaults)
        model.attachSystemActivity(driver)
        model.sessionPresentation.select(.liveActivity)
        let delegate = AppDelegate(model: model)
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        settings.delegate = delegate
        // Prepare the real NSWindow without ordering it onto the user's display.
        let preparedContent = NSView()
        settings.contentView = preparedContent
        delegate.settingsWindow = settings
        delegate.settingsPresented = true

        let policy = PresentationPolicy(defaults: defaults, state: { model.presentationState },
            panel: { nil }, onVisibilityChange: { _ in }, onAutoDismiss: {}, fullScreen: { true })
        model.presentationPolicy = policy
        policy.start()
        defer { policy.stop(); model.presentationPolicy = nil }

        delegate.application(NSApp, open: [URL(string: "si-notch://unsupported")!])
        XCTAssertTrue(delegate.settingsPresented, "An unrelated URL must not close Settings")
        XCTAssertTrue(settings.contentView === preparedContent)

        delegate.application(NSApp, open: [URL(string: "si-notch://sessions")!])
        XCTAssertFalse(delegate.settingsPresented)
        XCTAssertFalse(settings.contentView === preparedContent, "Use the normal close lifecycle and detach Settings content")
        XCTAssertFalse(settings.isVisible)
        XCTAssertEqual(model.livePanelPhase, .hidden)
        XCTAssertFalse(model.canDrawPanel)

        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertFalse(delegate.settingsPresented, "AppKit reopen must not show Settings after following the link")
    }

    #if SI_NATIVE_LIVE_ACTIVITY
    func testTypedLiveActivityContinuationUsesSessionsRouteAndClosesSettingsInFullscreen() throws {
        guard #available(macOS 27.3, *) else { throw XCTSkip("Native App Activity requires macOS 27.3") }
        _ = NSApplication.shared
        let (defaults, backend, driver, _) = context()
        let model = AppModel(defaults: defaults)
        model.attachSystemActivity(driver)
        model.sessionPresentation.select(.liveActivity)
        model.sessionPresentation.reconcile(empty, foreground: true)
        let delegate = AppDelegate(model: model)
        let settings = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        settings.delegate = delegate
        let preparedContent = NSView()
        settings.contentView = preparedContent
        delegate.settingsWindow = settings
        delegate.settingsPresented = true
        let policy = PresentationPolicy(defaults: defaults, state: { model.presentationState },
            panel: { nil }, onVisibilityChange: { _ in }, onAutoDismiss: {}, fullScreen: { true })
        model.presentationPolicy = policy
        policy.start()
        defer { policy.stop(); model.presentationPolicy = nil }

        let unrelated = NSUserActivity(activityType: "io.github.eugeneb1ack.si-notch.not-widget")
        XCTAssertFalse(delegate.application(NSApp, continue: unrelated, restorationHandler: { _ in XCTFail() }))
        XCTAssertTrue(delegate.settingsPresented)
        let activity = NSUserActivity(activityType: NSUserActivityTypeLiveActivity)
        XCTAssertTrue(delegate.application(NSApp, continue: activity, restorationHandler: { _ in XCTFail() }))
        XCTAssertFalse(delegate.settingsPresented)
        XCTAssertFalse(settings.contentView === preparedContent)
        delegate.application(NSApp, open: [try XCTUnwrap(URL(string: "si-notch://sessions/"))])
        XCTAssertTrue(delegate.application(NSApp, continue: activity, restorationHandler: { _ in XCTFail() }))
        XCTAssertFalse(settings.isVisible)
        XCTAssertFalse(delegate.settingsPresented)
        XCTAssertFalse(model.expanded)
        XCTAssertTrue(model.expansionHistory.isEmpty)
        XCTAssertEqual(backend.ids, ["1"])
        XCTAssertEqual(backend.calls, ["start:1:0:0"])
    }
    #endif

    func testBackgroundBatchWaitsForForegroundWithoutFallbackOrStealingFocus() async {
        let (defaults, backend, driver, mode) = context()
        mode.attach(driver)
        var allowed: [Bool] = []
        mode.onNotchVisibilityChanged = { allowed.append(mode.allowsNotch) }
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: false)
        XCTAssertEqual(allowed, [false])
        XCTAssertEqual(mode.status, .waitingForForeground)
        XCTAssertEqual(defaults.string(forKey: SessionPresentation.preference), "liveActivity")
        XCTAssertTrue(backend.calls.isEmpty)
        mode.reconcile(work, foreground: true)
        mode.reconcile(attention, foreground: false)
        await driver.waitForWrites()
        XCTAssertEqual(mode.status, .active)
        XCTAssertEqual(backend.calls, ["start:1:2:1", "update:1:0:1"])
        XCTAssertFalse(mode.allowsNotch)
    }

    func testLiveChoiceRestoresAndDoesNotRestartAfterDismissalEvenAcrossIdle() async {
        let (defaults, backend, driver, mode) = context()
        defaults.set(SessionSurfaceMode.liveActivity.rawValue, forKey: SessionPresentation.preference)
        mode.attach(driver)
        XCTAssertFalse(mode.allowsNotch)
        mode.reconcile(work, foreground: true)
        backend.ids.removeAll()
        mode.reconcile(work, foreground: false)
        await driver.waitForWrites()
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .stopped)
        XCTAssertEqual(backend.calls.filter { $0.hasPrefix("start") }.count, 1)
        mode.reconcile(work, foreground: true, explicit: true)
        XCTAssertEqual(mode.status, .active)
        mode.stopNativeActivity()
        await driver.waitForWrites()
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .stopped)
        mode.reconcile(empty, foreground: false)
        XCTAssertEqual(mode.status, .stopped)
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(backend.calls.filter { $0.hasPrefix("start") }.count, 2)
        mode.reconcile(empty, foreground: true, explicit: true)
        XCTAssertEqual(backend.calls.last, "start:3:0:0")
    }

    func testSwitchBackKeepsCustomNotchHiddenUntilActivityDisappears() async {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.reconcile(work, foreground: true)
        backend.suspendEnd = true
        mode.select(.notch)
        for _ in 0..<100 where backend.releaseEnd == nil { await Task.yield() }
        XCTAssertEqual(mode.mode, .notch)
        XCTAssertEqual(mode.status, .returningToNotch)
        XCTAssertFalse(mode.allowsNotch)
        XCTAssertEqual(backend.ids, ["1"])
        backend.releaseEnd?.resume(); backend.releaseEnd = nil
        await driver.waitForWrites()
        for _ in 0..<100 where !mode.allowsNotch { await Task.yield() }
        XCTAssertTrue(mode.allowsNotch)
        XCTAssertTrue(backend.ids.isEmpty)
    }

    func testOSVisibilityRetryRequiresAnotherForegroundEdgeOrExplicitAction() {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        backend.rejectVisibility = true
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .waitingForForeground)
        backend.rejectVisibility = false
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(backend.calls.isEmpty)
        mode.reconcile(work, foreground: false)
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .active)
    }

    func testColdLaunchRetriesExactlyOnceAfterAppAndActivityKitForegroundAgree() async {
        let (defaults, backend, driver, mode) = context()
        defaults.set(SessionSurfaceMode.liveActivity.rawValue, forKey: SessionPresentation.preference)
        mode.foregroundSnapshot = { (self.attention, true) }
        mode.attach(driver)
        var requests = 0
        backend.whenStarting = {
            requests += 1
            backend.rejectVisibility = requests == 1
        }
        mode.reconcile(empty, foreground: true)
        mode.reconcile(empty, foreground: true)
        XCTAssertEqual(requests, 1, "No second synchronous request while activation is settling")
        XCTAssertEqual(mode.status, .waitingForForeground)
        await mode.waitForForegroundRetry()
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(mode.status, .active)
        XCTAssertEqual(backend.calls, ["start:1:0:1"], "The retry must use fresh session counts")
        XCTAssertFalse(mode.utilityStatusItemVisible)
        backend.whenStarting = nil
    }

    func testSecondVisibilityRejectionWaitsForARealForegroundEdge() async {
        let (_, backend, driver, mode) = context()
        mode.foregroundSnapshot = { (self.work, true) }
        mode.attach(driver)
        mode.select(.liveActivity)
        var requests = 0
        backend.whenStarting = { requests += 1 }
        backend.rejectVisibility = true
        mode.reconcile(work, foreground: true)
        await mode.waitForForegroundRetry()
        backend.rejectVisibility = false
        for _ in 0..<6 {
            mode.reconcile(work, foreground: true)
            await mode.waitForForegroundRetry()
        }
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(mode.status, .waitingForForeground)
        mode.reconcile(work, foreground: false)
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(mode.status, .active)
    }

    func testStartupRecheckDoesNotRequestIfForegroundHasAlreadyMoved() async {
        let (_, backend, driver, mode) = context()
        mode.foregroundSnapshot = { (self.work, false) }
        mode.attach(driver)
        mode.select(.liveActivity)
        var requests = 0
        backend.whenStarting = { requests += 1 }
        backend.rejectVisibility = true
        mode.reconcile(work, foreground: true)
        backend.rejectVisibility = false
        await mode.waitForForegroundRetry()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(mode.status, .waitingForForeground)
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(backend.calls, ["start:1:2:1"])
    }

    func testExplicitEndModeChangeAndQuitCancelPendingForegroundRetry() async {
        for cancel: (SessionPresentation) -> Void in [
            { $0.stopNativeActivity() },
            { $0.select(.notch) },
            { $0.cancelForegroundRetry() },
            { $0.reconcile(.init(working: 0, attention: 0), foreground: false) }
        ] {
            let (_, backend, driver, mode) = context()
            var snapshots = 0
            mode.foregroundSnapshot = { snapshots += 1; return (self.work, true) }
            mode.attach(driver)
            mode.select(.liveActivity)
            backend.rejectVisibility = true
            mode.reconcile(work, foreground: true)
            cancel(mode)
            backend.rejectVisibility = false
            await Task.yield()
            await Task.yield()
            XCTAssertEqual(snapshots, 0)
            XCTAssertFalse(driver.running)
            XCTAssertTrue(backend.calls.isEmpty)
        }
    }

    func testDenialDoesNotSwitchBackOrRetryContinuously() {
        let (_, backend, driver, mode) = context()
        mode.attach(driver)
        mode.select(.liveActivity)
        mode.foregroundSnapshot = { XCTFail("No retry after ActivityKit denial"); return (self.work, true) }
        backend.deny = true
        mode.reconcile(work, foreground: true)
        XCTAssertEqual(mode.status, .failed)
        XCTAssertFalse(mode.allowsNotch)
        backend.deny = false
        mode.reconcile(work, foreground: true)
        XCTAssertTrue(backend.calls.isEmpty)
        mode.reconcile(work, foreground: true, explicit: true)
        XCTAssertEqual(mode.status, .active)
    }
}
