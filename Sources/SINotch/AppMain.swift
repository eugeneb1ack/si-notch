import AppKit
import Combine
import SwiftUI
import Carbon
import OSLog
import ServiceManagement
import SINotchCore
import SINotchTransport
#if SI_NATIVE_LIVE_ACTIVITY
import WidgetKit
#endif

@main
struct SINotchMain {
    static func main() {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--install-update" {
            exit(UpdateInstaller.run(receipt: URL(fileURLWithPath: CommandLine.arguments[2])))
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--export-live-companions" {
            do { try LiveCompanionArtwork.export(to: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)); return }
            catch { fputs("Cannot export companion artwork: \(error.localizedDescription)\n", stderr); exit(1) }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppModel: ObservableObject {
    // Retain multiple simultaneous tasks for at least a hundred profiles while
    // keeping the live in-memory store bounded independently of History.
    @Published var store = SessionStore(maximumSessions: 1024)
    @Published var expanded = false
    @Published var paused = false {
        didSet { if paused != oldValue { refreshRoam() } }
    }
    @Published var serverError: AppDisplayError?
    @Published var receivedCount = 0
    @Published var providerReceipts: [String: Date] = [:]
    @Published var legacyProviderReceipts: [String: Date] = [:]
    @Published var connectionReceipts: [String: AgentConnection.Observation] = [:]
    @Published var activity: [String: [SessionActivity]] = [:]
    @Published var selectedID: String?
    private var filterBeforeAttention: String?
    @Published var selectedAttention: AttentionItem.ID?
    var interactionDrafts: [String: [String: String]] = [:]
    @Published var pending: [String: PendingRequest] = [:] { didSet { pruneDrafts() } }
    @Published var codexInteractions: [String: [CodexInteraction]] = [:] { didSet { pruneDrafts() } }
    @Published private var localCodex: [String: CodexLocalSession] = [:]
    private var answeredLocalRequests = Set<String>()
    @Published var interactionSubmitting: Set<String> = []
    @Published var interactionErrors: Set<String> = []
    var codexResponder: ((CodexInteraction, String?, [String: String], @escaping (Bool) -> Void) -> Void)?
    @Published var navigationErrorID: String?
    @Published var navigationNoticeKey: String?
    var navigationNoticeTimer: Timer?
    var sessionNavigator: any SessionNavigating = SessionNavigator()
    private var navigationGeneration = 0
    @Published var settingsError: AppDisplayError?
    @Published var activeFilter = "Все" {
        didSet {
            if oldValue != activeFilter {
                if showingAttention {
                    // Never reopen the conversation archive on an automatic dismissal.
                    filterBeforeAttention = oldValue == "history.title" ? "Все" : oldValue
                } else { filterBeforeAttention = nil }
                sessionQueryChanged()
            }
        }
    }
    @Published var search = "" {
        didSet { if oldValue != search { sessionQueryChanged() } }
    }
    @Published var tab: IslandTab = .sessions
    let cronCatalog = CronCatalog()
    var showAgents: Bool {
        get { tab == .agents }
        set { tab = newValue ? .agents : .sessions }
    }
    @Published var expandedConnectors: Set<UUID> = []
    @Published var detectedHarnesses: [HarnessDetection] = []
    @Published var runningAgentProviders: Set<String> = []
    @Published var presenceNow = Date()
    var appOwnedTitles: [String: String] = [:]
    var appOwnedMessages: [String: String] = [:]
    var measuredSessionHeights: [String: CGFloat] = [:]
    @Published var revision = 0
    @Published var cameraWidth: CGFloat = 190
    @Published var headerHeight: CGFloat = 36
    @Published var floatingSurface = false
    @Published var trailingSurface = false
    @Published var expandedPanelWidth: CGFloat = 680
    @Published var expandedPanelHeight: CGFloat = 210
    var server: IPCServer?
    var codexObserver: CodexSessionObserver?
    var piObserver: PiSessionObserver?
    @Published private(set) var piRoamState: PiRoamUpdate.State = .disabled
    private var roamDeadlines: [String: (request: String, expiry: Date)] = [:]
    private(set) var piRoamWork: [String: PiRoamWork] = [:]
    private(set) var piRoamChildReplies: [String: [String: String]] = [:]
    let remoteConnections: RemoteConnectionManager
    private var remoteSubscription: AnyCancellable?
    var onLayout: (() -> Void)?
    var openSettings: (() -> Void)?
    var openUsage: ((String?) -> Void)?
    var openIntegrations: (() -> Void)?
    var openRemoteConnections: (() -> Void)?
    var closeSettings: (() -> Void)?
    var focusPanel: (() -> Void)?
    var timer: Timer?
    var expansionTimer: Timer?
    var revealTimer: Timer?
    private var hoverIntent: HoverIntent?
    var hoverLocation: () -> CGPoint = { NSEvent.mouseLocation }
    var hoverHitTest: ((CGPoint) -> Bool)?
    var hoverRegion: CGRect?
    var compactHoverRegion: CGRect?
    private var hoverCooldownUntil: TimeInterval = 0
    private(set) var expansionHistory: [[String: Any]] = []
    private var expansionGeneration: UInt64 = 0
    private var revealGeneration: UInt64 = 0
    private var expansionOrigin: IslandExpansionOrigin = .manual
    private var requestBrowseSessionID: String?
    private var codexServiceSessions = CodexServiceSessionFilter()
    private var observedAttention: [String: (id: String, seenAt: TimeInterval)] = [:]
    var pointerInside = false
    var reminders = FollowUpReminders()
    var presentationPolicy: PresentationPolicy?
    var transientMessage: String?
    let defaults: UserDefaults
    let soundPlayer: EventSoundPlayer
    let usage = UsageController()
    let quota: CodexQuotaController
    let history: HistoryController
    private var sessionSounds = SessionSoundPolicy()
    private var presenceObservers: [NSObjectProtocol] = []

    struct PendingRequest {
        let token = UUID().uuidString
        let expiresAt: TimeInterval
        let sessionID: String
        let requestID: String
        let message: String
        let messageIsAppOwned: Bool
        let question: Bool
        let receivedAt: Date
        let reply: (Data) -> Void
    }

    var sessionFilter: SessionFilter { SessionFilter(directories: defaults.string(forKey: "blockedDirectories") ?? "", promptPrefixes: defaults.string(forKey: "blockedPromptPrefixes") ?? "") }
    var sessions: [AgentSession] { visibleSessions(in: store.sessions.values) }
    var visibleSessionCount: Int {
        let filter = sessionFilter
        return store.sessions.values.reduce(into: 0) { if Self.isVisibleTask($1, filter: filter) { $0 += 1 } }
    }

    private func visibleSessions(in candidates: some Sequence<AgentSession>) -> [AgentSession] {
        let filter = sessionFilter
        let dates = store.phaseDates
        func priority(_ status: AgentStatus) -> Int {
            switch status {
            case .approval, .waiting: return 0
            case .working: return 1
            case .failed: return 2
            case .completed, .idle, .ended: return 3
            }
        }
        return candidates.filter { Self.isVisibleTask($0, filter: filter) }.sorted { a, b in
            let lhs = priority(a.status), rhs = priority(b.status)
            if lhs != rhs { return lhs < rhs }
            let first = dates[a.id] ?? a.createdAt, second = dates[b.id] ?? b.createdAt
            if first != second { return first > second }
            return a.id < b.id
        }
    }

    private static func isVisibleTask(_ session: AgentSession, filter: SessionFilter) -> Bool {
        AgentConnection.isTask(session) && !filter.hides(path: session.projectPath, firstPrompt: session.firstPrompt)
    }
    let sessionPresentation: SessionPresentation
    enum LivePanelPhase: Equatable { case hidden, open, closing }
    @Published private(set) var livePanelPhase: LivePanelPhase = .hidden
    private var livePanelPointerEntered = false
    private var livePanelHasFullscreenAdmission = false
    var livePanelAdmittedInFullscreen: Bool {
        livePanelHasFullscreenAdmission && sessionPresentation.mode == .liveActivity && livePanelPhase != .hidden
    }
    private(set) var menuFullscreenDisplayID: String?
    func openFromFullscreenMenu(on displayID: String) {
        guard sessionPresentation.allowsNotch else { return }
        menuFullscreenDisplayID = displayID
        setExpanded(true, reason: "menu-fullscreen")
    }
    var canExpandNotch: Bool {
        presentationPolicy?.currentDecision?.hiddenReason != .missionControl &&
        (presentationPolicy?.isFullScreen != true || livePanelAdmittedInFullscreen || menuFullscreenDisplayID != nil) &&
            (sessionPresentation.allowsNotch || (sessionPresentation.mode == .liveActivity && livePanelPhase == .open))
    }
    var canDrawPanel: Bool {
        presentationPolicy?.currentDecision?.hiddenReason != .missionControl &&
        (presentationPolicy?.isFullScreen != true || livePanelAdmittedInFullscreen || menuFullscreenDisplayID != nil) &&
            (sessionPresentation.allowsNotch || (sessionPresentation.mode == .liveActivity && livePanelPhase != .hidden))
    }
    @discardableResult
    func admitLivePanel(explicitFullscreenCard: Bool = false) -> Bool {
        guard sessionPresentation.mode == .liveActivity,
              explicitFullscreenCard || presentationPolicy?.isFullScreen != true else { return false }
        if livePanelPhase != .open { livePanelPointerEntered = false }
        livePanelHasFullscreenAdmission = explicitFullscreenCard
        livePanelPhase = .open
        return true
    }
    func releaseLivePanel() {
        livePanelHasFullscreenAdmission = false
        livePanelPointerEntered = false
        if livePanelPhase != .hidden { livePanelPhase = .hidden }
    }
    func recordPhysicalEntryIntoLivePanel() {
        guard livePanelPhase == .open, expanded, canExpandNotch else { return }
        livePanelPointerEntered = true
    }
    var refreshSessionPresentation: (() -> Void)?
    var changeSessionPresentation: ((SessionSurfaceMode) -> Void)?
    var retrySessionActivity: (() -> Void)?
    var openLivePanel: (() -> Void)?
    var utilityIsVisible: (() -> Bool)?
    private(set) var systemActivity: SessionLiveController?
    func attachSystemActivity(_ controller: SessionLiveController) {
        systemActivity = controller
        sessionPresentation.attach(controller)
    }
    private var presentationDiagnostics: [String: Any] {
        var facts = presentationPolicy?.diagnostics ?? [:]
        facts["mode"] = sessionPresentation.mode.rawValue
        // ActivityKit registration is not proof of the macOS surface being
        // visible (for example, in fullscreen or under menu-bar overflow).
        facts["native_active"] = systemActivity?.running ?? false
        facts["native_registered"] = systemActivity.map { !$0.isSystemSurfaceClear } ?? false
        facts["utility_visible"] = utilityIsVisible?() ?? sessionPresentation.utilityStatusItemVisible
        return facts
    }

    var liveSessionCounts: LiveSessionCounts {
        guard !paused else { return .init(working: 0, attention: 0) }
        let filter = sessionFilter
        // Widget content is not ordered by recency. Avoid sorting a potentially
        // long session list or parsing filters again for each row on every tick.
        return .project(store.sessions.values.lazy.filter {
            LiveSessionCounts.includesStatus($0.status) && Self.isVisibleTask($0, filter: filter)
        })
    }
    func revealLiveSessions() {
        let counts = liveSessionCounts
        search = ""
        activeFilter = counts.attention > 0 ? "Внимание" : counts.working > 0 ? "В работе" : "Все"
        presentationPolicy?.noteActivity()
        selectTab(.sessions)
    }
    var agents: [AgentConnection] {
        AgentConnection.project(detected: detectedHarnesses, sessions: store.orderedSessions,
            receipts: legacyProviderReceipts, running: runningAgentProviders, now: presenceNow, connections: connectionReceipts,
            configurations: remoteConnections.agentConfigurations(for: connectionReceipts))
    }
    var agentsSectionHeight: CGFloat { 40 }
    func displayTitle(_ session: AgentSession) -> String {
        guard let key = appOwnedTitles[session.id], session.title == key else { return session.title }
        return L10n.tr(key)
    }
    func displayMessage(_ session: AgentSession, _ message: String) -> String {
        if message.isEmpty, session.provider == "pi-roam", defaults.object(forKey: "showSubagents") as? Bool ?? true,
           let replies = piRoamChildReplies[session.id],
           let child = session.subagents.last(where: { replies[$0.id] != nil }), let text = replies[child.id] {
            return "\(child.name) · \(text)"
        }
        guard let key = appOwnedMessages[session.id], message == key else { return message }
        return L10n.tr(key)
    }
    var filtered: [AgentSession] { filtered(sessions) }
    func filtered(_ visible: [AgentSession]) -> [AgentSession] {
        visible.filter { s in
            if showingAttention { return s.needsAttention }
            if attentionIdentity(s.id) != nil { return true }
            let matchesFilter = activeFilter == "Все" || (activeFilter == "В работе" && s.status == .working) || (activeFilter == "Готово" && s.status == .completed)
            let matchesSearch = search.isEmpty || "\(s.title) \(s.provider) \(s.projectPath ?? "")".localizedCaseInsensitiveContains(search)
            return matchesFilter && matchesSearch
        }
    }
    var dominantStatus: AgentStatus { compactSummary.companion }
    let compactWingWidth: CGFloat = 26
    var compactStatusWidth: CGFloat { compactSummary.width }

    var compactSummary: CompactSummary {
        var summary = CompactSummary(channelError: serverError != nil)
        let filter = sessionFilter
        for session in store.sessions.values where Self.isVisibleTask(session, filter: filter) {
            switch session.status {
            case .working: summary.working += 1
            case .approval, .waiting:
                guard session.needsAttention else { continue }
                summary.hasApproval = summary.hasApproval || session.status == .approval
                summary.waiting += max(1, interactions(for: session.id).count)
            case .failed: summary.failed += 1
            case .completed: summary.completed += 1
            case .idle, .ended: summary.idle += 1
            }
        }
        return summary
    }
    var compactShoulderWidth: CGFloat { floatingSurface ? 10 : 3 }
    var compactHeight: CGFloat { floatingSurface ? 30 : max(33, headerHeight) }
    var desiredPanelHeight: CGFloat {
        if tab == .crons { return headerHeight + agentsSectionHeight + 320 }
        if showAgents {
            let connections = remoteConnections.connections.filter(\.showInAgents)
            let agents = self.agents
            let rows = agents.filter { $0.connectorID == nil }.count + connections.count +
                connections.filter { expandedConnectors.contains($0.id) }.reduce(0) { count, connection in
                    count + max(1, agents.filter { $0.connectorID == connection.id }.count)
                }
            return headerHeight + agentsSectionHeight + 52 + (rows == 0 ? 56 : CGFloat(rows) * 32)
        }
        if showingHistory { return headerHeight + agentsSectionHeight + 420 }
        if showingAttention {
            let items = attentionItems
            let current = items.first { $0.id == selectedAttention } ?? items.first
            let request = current?.request
            let long = (request?.questions.count ?? 0) > 1 || (request?.questions.first?.options.count ?? 0) > 3 ||
                (request?.detail.count ?? 0) > 240 || (request?.questions.first?.title.count ?? 0) > 140
            let content: CGFloat
            if items.isEmpty { content = 150 }
            else if long || request == nil { content = 450 }
            else if request?.isApproval == true { content = items.count > 1 ? 302 : 235 }
            else { content = 386 }
            return headerHeight + agentsSectionHeight + content
        }
        let sessions = self.sessions
        if sessions.isEmpty { return headerHeight + (quiet ? 204 : 180) + agentsSectionHeight }
        let filters: CGFloat = 38
        let searchHeight: CGFloat = sessions.count > 3 || !search.isEmpty ? 44 : 0
        let footer: CGFloat = quiet || sessions.contains(where: { $0.status == .completed || $0.status == .failed }) ? 32 : 0
        let visible = filtered(sessions).prefix(4)
        let cards = visible.reduce(0.0) { height, session in
            if let measured = measuredSessionHeights[session.id] { return height + measured }
            let estimate = SessionCardContent(session: session, displayTitle: displayTitle(session),
                displayMessage: session.lastMessage.map { displayMessage(session, $0) })
                .estimatedCollapsedHeight(fontSize: defaults.double(forKey: "fontSize"),
                                          showActivity: defaults.bool(forKey: "showActivity"),
                                          showModel: defaults.bool(forKey: "showModel"),
                                          showReasoning: defaults.bool(forKey: "showReasoning"))
            return height + estimate + (selectedID == session.id || pending[session.id] != nil ? 100 : 0)
        }
        let stack = visible.isEmpty ? 78 : cards + 2 + CGFloat(visible.count - 1) * Self.cardSpacing
        return headerHeight + 14 + filters + searchHeight + footer + agentsSectionHeight + stack
    }
    static let cardSpacing: CGFloat = 5

    func panelHeight(limitedTo maximum: CGFloat) -> CGFloat {
        min(maximum, desiredPanelHeight)
    }

    func selectAgents(_ value: Bool) {
        selectTab(value ? .agents : .sessions)
    }

    func selectTab(_ value: IslandTab) {
        if canExpandNotch { setExpanded(true) }
        tab = value
        onLayout?()
    }

    func setConnectorExpanded(_ id: UUID, _ value: Bool) {
        if value { expandedConnectors.insert(id) } else { expandedConnectors.remove(id) }
        if showAgents { onLayout?() }
    }

    private func sessionQueryChanged() {
        // Filters sit at the top, so their hit targets stay put while the panel
        // resizes. Do not wait for a card measurement or the next agent event.
        cancelExpansionTimer()
        cancelRevealTimer()
        if showingHistory { history.back() }
        onLayout?()
    }
    var sessionFilters: [String] {
        attentionCount > 0 ? ["Все", "В работе", "Внимание", "Готово", "history.title"] :
            ["Все", "В работе", "Готово", "history.title"]
    }
    var showingAttention: Bool { activeFilter == "Внимание" }
    private func openAttentionIfIdle() {
        guard !showingAttention else { return }
        let idle = !expanded || (expansionOrigin == .automatic && !pointerInside)
        if showingHistory || (idle && search.isEmpty) { activeFilter = "Внимание" }
    }
    private func closeEmptyAttention() {
        guard showingAttention || selectedAttention != nil, !sessions.contains(where: \.needsAttention) else { return }
        if let selection = selectedAttention {
            selectedAttention = nil
            if showingAttention && selectedID == selection.sessionID {
                selectedID = nil
                requestBrowseSessionID = nil
            }
        }
        if showingAttention {
            activeFilter = filterBeforeAttention ?? "Все"
            resumeAutoDismiss()
        }
    }
    var showingHistory: Bool { activeFilter == "history.title" }

    // Provider approval handlers can set selectedID automatically. Do not
    // mount an archive or surface old prompts on an ambient hover/reveal.
    func canBrowseSessionRequests(sessionID: String) -> Bool {
        expanded && expansionOrigin == .manual && tab == .sessions && !showingHistory &&
            selectedID == sessionID && requestBrowseSessionID == sessionID &&
            pending[sessionID] == nil && codexInteractions[sessionID]?.isEmpty != false
    }

    func measureSessionCards(_ values: [String: CGFloat]) {
        let valid = values.filter { store.sessions[$0.key] != nil && $0.value.isFinite && (30...10000).contains($0.value) }
        guard valid.contains(where: { abs((measuredSessionHeights[$0.key] ?? 0) - $0.value) > 0.5 }) else { return }
        measuredSessionHeights = measuredSessionHeights.filter { store.sessions[$0.key] != nil }
        measuredSessionHeights.merge(valid) { _, new in new }
        onLayout?()
    }
    var attentionCount: Int { attentionCount(in: sessions) }
    func attentionCount(in visible: [AgentSession]) -> Int {
        visible.reduce(0) { total, session in
            guard session.needsAttention else { return total }
            return total + max(1, interactions(for: session.id).count)
        }
    }
    var workingCount: Int { sessions.filter { $0.status == .working }.count }
    var presentationState: IslandPresentationState {
        let filter = sessionFilter
        var any = false, working = false
        for session in store.sessions.values where Self.isVisibleTask(session, filter: filter) {
            any = true
            if session.status == .working { working = true; break }
        }
        return IslandPresentationState(hasSessions: any, hasWorkingSessions: working,
            hasPendingRequest: !pending.isEmpty || !codexInteractions.isEmpty, pointerInside: pointerInside,
            isExpanded: expanded, keepOpen: defaults.bool(forKey: "keepOpen"),
            admitsNativeFullscreenSessions: livePanelAdmittedInFullscreen || menuFullscreenDisplayID != nil)
    }
    var showHover: Bool { defaults.object(forKey: "hoverExpand") as? Bool ?? true }
    var quiet: Bool { defaults.bool(forKey: "quiet") }
    var socketPath: String { ProcessInfo.processInfo.environment["SI_NOTCH_SOCKET"] ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".si-notch/run/events.sock").path }

    init(defaults: UserDefaults = .standard, soundPlayer: EventSoundPlayer? = nil) {
        self.defaults = defaults
        self.sessionPresentation = SessionPresentation(defaults: defaults)
        self.quota = CodexQuotaController(defaults: defaults)
        self.remoteConnections = RemoteConnectionManager(defaults: defaults)
        self.soundPlayer = soundPlayer ?? EventSoundPlayer(defaults: defaults)
        self.history = HistoryController(policy: HistoryPolicy(defaults: defaults))
        remoteSubscription = remoteConnections.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.revision += 1; self?.onLayout?() }
        }
        remoteConnections.onEvent = { [weak self] data, connectorID, reply in
            guard let self else { reply(nil); return }
            self.receive(data, origin: .remote(connectorID), reply: { reply($0) })
        }
        defaults.register(defaults: ["codexAutoDetect": true, "piRoamAutoDetect": false, "updateBackgroundChecks": true])
        defaults.register(defaults: PresentationPolicy.registeredDefaults)
        defaults.register(defaults: DisplayPreferences.defaults)
        defaults.register(defaults: ["hoverExpand": true, "autoExpand": true, "sound": false, "soundVolume": 0.3, "soundWorking": false, "idleMinutes": 120, "showCompanion": true, "hoverDelay": IslandTiming.hoverEnter, "revealDwell": 5.0, "completionReveal": false, "attentionReveal": true, "shortcutEnabled": true, "shortcutModifier": "ctrlAlt"])
    }

    func start() {
        usage.start()
        quota.start()
        history.start(codexSessionsRoot: defaults.bool(forKey: "codexAutoDetect") ?
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions", isDirectory: true) : nil)
        detectedHarnesses = HarnessDiscoveryService().scan().detected
        presenceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.remoteConnections.resumePendingRetries() }
        })
        refreshAgentPresence()
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            presenceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshAgentPresence() }
            })
        }
        do {
            let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/si-notchctl")
            let ipc = IPCServer(socketPath: socketPath, maxConnections: 128, onPeerMessage: { [weak self] data, executable, reply in
                let origin = AgentConnection.receivingOrigin(peerExecutable: executable, helperURL: helper)
                DispatchQueue.main.async { self?.receive(data, origin: origin, reply: { reply($0) }) }
            })
            try ipc.start()
            server = ipc
            serverError = nil
            remoteConnections.restoreConnections(localSocketPath: socketPath)
        } catch { serverError = .channel(error.localizedDescription) }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer?.tolerance = 0.2
        refreshCodexObserver()
        piObserver = PiSessionObserver { [weak self] event, bootstrap in
            Task { @MainActor in
                guard let self, self.pending[event.sessionID] == nil,
                      !bootstrap || self.store.sessions[event.sessionID] == nil,
                      let data = try? JSONEncoder().encode(event) else { return }
                self.receive(data, suppressPresentation: bootstrap, reply: { _ in })
            }
        }
        piObserver?.start()
        usage.onRoamUpdate = { [weak self] in self?.receiveRoam($0) }
        refreshRoam()
    }

    func refreshRoam() {
        let enabled = !paused && defaults.bool(forKey: "piRoamAutoDetect")
        usage.pollRoam(enabled: enabled, filter: enabled ? sessionFilter : SessionFilter())
    }

    func receiveRoam(_ update: PiRoamUpdate) {
        let enabled = !paused && defaults.bool(forKey: "piRoamAutoDetect")
        let state: PiRoamUpdate.State = enabled ? update.state : .disabled
        if piRoamState != state { piRoamState = state }
        if state == .disabled {
            dismissSessions(store.sessions.values.filter {
                $0.provider == "pi-roam" && $0.connectionID == nil && $0.id.hasPrefix("pi-roam:") && pending[$0.id] == nil
            }.map(\.id))
            return
        }
        guard !paused else { return }
        dismissSessions(update.dismissed.filter { store.sessions[$0]?.provider == "pi-roam" && pending[$0] == nil })
        for event in update.events where pending[event.sessionID] == nil {
            guard let data = try? JSONEncoder().encode(event) else { continue }
            if let request = event.attentionRequestID {
                guard let expiry = update.requestDeadlines[request], expiry > Date() else {
                    if observedAttention[event.sessionID]?.id == request { dismiss(event.sessionID) }
                    continue
                }
                roamDeadlines[event.sessionID] = (request, expiry)
            } else if event.subagent == nil { roamDeadlines[event.sessionID] = nil }
            piRoamWork[event.sessionID] = update.work[event.sessionID]
            piRoamChildReplies[event.sessionID] = update.childReplies[event.sessionID]
            receive(data, suppressPresentation: update.bootstrap, reply: { _ in })
            if store.sessions[event.sessionID] == nil {
                piRoamChildReplies[event.sessionID] = nil
                piRoamWork[event.sessionID] = nil
                roamDeadlines[event.sessionID] = nil
            }
        }
    }

    func refreshCodexObserver() {
        guard defaults.bool(forKey: "codexAutoDetect") else { codexObserver?.stop(); codexInteractions.removeAll(); localCodex.removeAll(); return }
        if codexObserver == nil {
            codexObserver = CodexSessionObserver(onHistory: { [weak self] event in
                Task { @MainActor in self?.recordHistoryContent(event) }
            }, onLocal: { [weak self] sessions, bootstrap in
                Task { @MainActor in self?.receiveLocalSessions(sessions, bootstrap: bootstrap) }
            }, onInteractions: { [weak self] id, requests in
                Task { @MainActor in self?.receiveCodexInteractions(id, requests: requests) }
            }) { [weak self] event, bootstrap in
                Task { @MainActor in
                    self?.receiveCodexObservation(event, bootstrap: bootstrap)
                }
            }
        }
        codexObserver?.start()
    }

    func recordHistoryContent(_ event: AgentEvent) {
        guard !paused else { return }
        if event.kind.historyTerminalStatus != nil { history.finish(event) }
        guard event.historyItems?.isEmpty == false,
              let session = store.sessions[event.sessionID], AgentConnection.isTask(session),
              !codexServiceSessions.hides(event),
              !sessionFilter.hides(path: event.projectPath ?? session.projectPath, firstPrompt: event.firstPrompt ?? session.firstPrompt) else { return }
        history.record(event, session: session)
    }

    func receiveCodexObservation(_ event: AgentEvent, bootstrap: Bool) {
        guard defaults.bool(forKey: "codexAutoDetect"), pending[event.sessionID] == nil else { return }
        let previous = store.sessions[event.sessionID]
        let nativeSnapshot = event.id?.hasPrefix("desktop-stream:") == true
        let rolloutStart = event.turnID.map { turn in
            event.id == "rollout:\(turn):start" || event.id == "rollout:\(turn):bootstrap"
        } ?? false
        // SessionEnd from a CLI process closes that process, not the durable
        // conversation. Only a fresh, identified turn may reopen it. Keep the
        // reducer's terminal-state protection for arbitrary late tool events.
        let reopens = previous?.status == .ended && event.turnID != nil &&
            [.working, .waiting].contains(event.kind) && (nativeSnapshot || rolloutStart) &&
            event.timestamp >= (previous?.lastEventAt ?? .distantFuture)
        let freshRolloutTurn = rolloutStart && event.kind == .working &&
            event.timestamp >= (previous?.lastEventAt ?? .distantFuture)
        guard !bootstrap || previous == nil || nativeSnapshot || freshRolloutTurn else { return }
        if reopens {
            var start = event
            start.kind = .sessionStarted; start.id = event.id.map { $0 + ":reopen" }
            start.title = nil; start.message = nil; start.firstPrompt = nil
            start.attentionRequestID = nil
            if let data = try? JSONEncoder().encode(start) { receive(data, suppressPresentation: true, reply: { _ in }) }
        }
        var update = event
        if update.id?.hasPrefix("desktop:") == true, previous != nil { update.title = nil }
        guard let data = try? JSONEncoder().encode(update) else { return }
        receive(data, suppressPresentation: bootstrap, reply: { _ in })
    }

    func receive(_ data: Data, origin: AgentConnection.Origin = .unknown,
                 suppressPresentation: Bool = false, reply: @escaping (Data) -> Void) {
        let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if raw.count == 2, raw["command"] as? String == "status", raw["protocol_version"] as? Int == 1 {
            let sessions = self.sessions
            reply(json(["ok": true, "protocol_version": 1, "received_count": receivedCount,
                        "paused": paused, "session_count": sessions.count,
                        "attention_count": attentionCount, "working_count": workingCount,
                        "visible_session_count": tab == .sessions ? filtered(sessions).count : 0, "active_filter": activeFilter, "tab": tab.rawValue,
                        "agents": agents.map { ["id": $0.id, "provider": $0.provider, "name": $0.name, "state": $0.state.rawValue,
                            "activity": $0.activity.rawValue, "active_task_count": $0.activeTaskCount,
                            "remote": $0.connectorID != nil || connectionReceipts[$0.id]?.origin.isRemote == true,
                            "last_seen": $0.lastSeen.map { $0.timeIntervalSince1970 as Any } ?? NSNull()] as [String: Any] },
                        "remote_connections": remoteConnections.connections.map { ["id": $0.id.uuidString, "name": $0.displayName,
                            "status": remoteConnections.state($0.id).statusName] },
                        "expanded": expanded, "expansion_history": expansionHistory,
                        "presentation": presentationDiagnostics,
                        "providers": providerReceipts.mapValues { $0.timeIntervalSince1970 },
                        "sessions": sessions.map { ["id": $0.id, "provider": $0.provider, "status": $0.status.rawValue,
                            "connection_id": $0.connectionID as Any? ?? NSNull(), "turn_id": $0.turnID as Any? ?? NSNull(),
                            "reasoning_effort": displayEffort($0) as Any? ?? NSNull(),
                            "last_event_at": $0.lastEventAt.timeIntervalSince1970,
                            "last_sequence": $0.lastSequence as Any? ?? NSNull(), "current_tool": $0.currentTool as Any? ?? NSNull()] }]))
            return
        }
        guard !paused else { reply(json(["ok": false, "error": "paused"])); return }
        do {
            var event = try AgentEvent.parse(data: data)
            event.provider = event.provider.lowercased()
            // Later hooks may omit profile metadata; the session's existing
            // identity remains authoritative and cannot become a legacy receipt.
            if event.connectionID == nil, let session = store.sessions[event.sessionID], session.provider == event.provider {
                event.connectionID = session.connectionID
                event.connectionName = session.connectionName
            }
            guard let connectionOrigin = connectionOrigin(for: event, from: origin) else {
                reply(json(["ok": false, "error": "connection_origin_conflict"])); return
            }
            let waitingForReply = raw["await_response"] as? Bool == true
            // The request editor reads its full preview directly from raw. Never
            // carry it over into the session's last message or tool timeline.
            if waitingForReply { event.message = nil }
            if event.provider == "codex", !waitingForReply, raw["codex_hook_transcriptless"] as? Bool == true {
                // Internal memory turns send a prompt hook but Codex excludes
                // them from user Stop hooks and does not persist a rollout.
                if event.kind == .working, CodexServiceSessionFilter.isMemoryRequest(event.firstPrompt) {
                    event.isInternalSession = true
                } else if event.kind != .working, store.sessions[event.sessionID] == nil {
                    // A hook without a prompt or rollout cannot establish
                    // whether a new session is a user task or internal work.
                    reply(json(["ok": true, "disposition": "ignoredUnknown"]))
                    return
                }
            }
            if event.provider == "codex", event.connectionID == nil, event.id?.hasPrefix("codex-hook-") == true,
               raw["codex_hook_transcriptless"] as? Bool != true, event.kind == .working || event.kind == .toolStarted {
                codexObserver?.markHookObserved(sessionID: event.sessionID)
            }
            // Background tools can continue while an async question is open.
            var inheritedAttention = false
            if event.provider == "codex", !waitingForReply, event.id?.hasPrefix("interaction-submitted:") != true,
               let request = codexInteractions[event.sessionID]?.first,
               request.expiresAt > ProcessInfo.processInfo.systemUptime,
               request.turnID == event.turnID || event.turnID == nil,
               [.working, .toolStarted, .toolFinished, .toolFailed, .waiting, .approvalRequested].contains(event.kind) {
                event.kind = request.isApproval ? .approvalRequested : .waiting
                event.attentionRequestID = request.id
            } else if event.provider == "codex", event.id?.hasPrefix("desktop-stream:") != true,
                      event.id?.hasPrefix("local-state:") != true,
                      event.turnID == nil || event.turnID == store.sessions[event.sessionID]?.turnID,
                      [.working, .toolStarted, .toolFinished, .toolFailed].contains(event.kind),
                      let attention = attentionIdentity(event.sessionID) {
                event.kind = store.sessions[event.sessionID]?.status == .approval ? .approvalRequested : .waiting
                event.attentionRequestID = attention
                inheritedAttention = true
            }
            if event.provider.lowercased() == "pi", event.id?.hasPrefix("pi-file:") != true {
                piObserver?.markHookObserved(sessionID: event.sessionID)
            }
            // Observers can identify a request without owning a response channel.
            // Such requests still reveal the common fallback, never action buttons.
            if !waitingForReply, event.id?.hasPrefix("interaction-submitted:") != true,
               event.attentionRequestID == nil, [.waiting, .approvalRequested].contains(event.kind),
               let requestID = event.approvalID {
                event.attentionRequestID = requestID
            }
            // Desktop's follower can report a stale running/waiting snapshot
            // while a PermissionRequest hook owns a live reply channel. It must
            // not remove the buttons or decide that request on the user's behalf.
            let desktopObservation = event.provider == "codex" && event.id?.hasPrefix("desktop-stream:") == true
            let replacesRequest = event.approvalID != nil && event.approvalID != pending[event.sessionID]?.requestID
            let preservesPending = !waitingForReply && pending[event.sessionID] != nil &&
                ![.sessionStarted, .completed, .failed, .sessionEnded].contains(event.kind) &&
                (desktopObservation || !replacesRequest)
            if preservesPending, let request = pending[event.sessionID] {
                event.kind = request.question ? .waiting : .approvalRequested
                event.message = nil
                event.approvalID = request.requestID
            }
            if preservesPending || inheritedAttention { event.toolName = store.sessions[event.sessionID]?.currentTool }
            if event.kind == .agentPresence {
                guard !waitingForReply else { reply(json(["ok": false, "error": "invalid_presence"])); return }
                presenceNow = Date()
                let applied = noteConnection(event, at: presenceNow, origin: connectionOrigin)
                receivedCount += 1
                if applied {
                    providerReceipts[event.provider.lowercased()] = presenceNow
                    revision += 1
                    onLayout?()
                }
                reply(json(["ok": true, "disposition": applied ? "applied" : "duplicate"]))
                return
            }
            if !waitingForReply, event.kind == .usageUpdated, event.usage?.requestID != nil {
                usage.commit(event) { [weak self] saved in
                    guard let self else { return }
                    reply(self.json(["ok": saved, "disposition": saved ? "usage_committed" : "usage_not_saved"]))
                }
                return
            }
            let previous = store.sessions[event.sessionID]
            // A durable remote outcome can arrive long after its task finished,
            // including after restart or Clear completed. Repair saved history,
            // but do not turn that receipt into a new, empty live task.
            if !waitingForReply, event.provider == "hermes", previous == nil,
               [.completed, .failed, .sessionEnded].contains(event.kind) {
                history.finish(event)
                receivedCount += 1
                reply(json(["ok": true, "disposition": "historical"]))
                return
            }
            if waitingForReply {
                let rid = raw["request_id"] as? String ?? ""
                let timeout = raw["response_timeout"] as? Double ?? 60
                guard [.approvalRequested, .waiting].contains(event.kind),
                      !rid.isEmpty, rid.count <= 160,
                      rid.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 58, 95].contains($0) }),
                      timeout.isFinite, (0.1...110).contains(timeout) else {
                    reply(json(["ok": false, "decision": "invalid_request", "request_id": rid])); return
                }
                guard pending[event.sessionID] != nil || pending.count < AgentInteraction.maximumPending else {
                    reply(json(["ok": false, "decision": "busy", "request_id": rid])); return
                }
                event.approvalID = event.approvalID ?? rid
            }
            let oldStatus = store.sessions[event.sessionID]?.status
            let oldAttention = attentionIdentity(event.sessionID)
            let previousObservedAttention = observedAttention[event.sessionID]?.id
            var nextStore = store
            let disposition = nextStore.apply(event)
            receivedCount += 1
            guard disposition != .invalid else { reply(json(["ok": false, "error": "session_provider_conflict"])); return }
            guard disposition == .applied else {
                reply(json(["ok": true, "disposition": String(describing: disposition)]))
                return
            }
            if codexServiceSessions.hides(event) {
                // Native source classifies the whole session, including a card
                // discovered before provenance arrived. Prompt-only suggestions
                // can instead be a background turn reusing a genuine user task.
                let hasUserTask = event.isInternalSession != true &&
                    (previous?.firstPrompt.map { !CodexServiceSessionFilter.isSuggestionRequest($0) } ?? false)
                if !hasUserTask {
                    dismiss(event.sessionID)
                }
                reply(json(["ok": !waitingForReply, "disposition": "filtered", "decision": "filtered",
                            "request_id": raw["request_id"] as? String ?? ""]))
                return
            }
            if sessionFilter.hides(path: event.projectPath ?? previous?.projectPath, firstPrompt: previous?.firstPrompt ?? event.firstPrompt) {
                dismiss(event.sessionID)
                reply(json(["ok": !waitingForReply, "disposition": "filtered", "decision": "filtered", "request_id": raw["request_id"] as? String ?? ""]))
                return
            }
            if previous == nil, store.sessions.count == store.maximumSessions {
                for id in store.sessions.keys where nextStore.sessions[id] == nil { forgetCard(id) }
            }
            store = nextStore
            if let request = codexInteractions[event.sessionID]?.first,
               [.completed, .failed, .sessionEnded].contains(event.kind) ||
                (event.kind == .working && event.turnID != nil && request.turnID != event.turnID) {
                codexInteractions[event.sessionID] = nil
            }
            // Roam owns its transcripts and counters. Never archive live previews here.
            let localRoam = event.provider == "pi-roam" && event.id?.hasPrefix("pi-roam:") == true
            if !localRoam { usage.record(event) }
            if !localRoam, !suppressPresentation, !waitingForReply, !preservesPending,
               let session = store.sessions[event.sessionID] {
                history.record(event, session: session)
            }
            if !suppressPresentation {
                presenceNow = Date()
                providerReceipts[event.provider.lowercased()] = presenceNow
                if event.connectionID == nil { legacyProviderReceipts[event.provider] = presenceNow }
                _ = noteConnection(event, at: presenceNow, origin: connectionOrigin)
            }
            if store.sessions[event.sessionID] != nil, let item = SessionActivity(event) {
                var history = activity[event.sessionID] ?? []
                if history.last?.kind != item.kind || history.last?.turnID != item.turnID ||
                    history.last?.tool != item.tool || history.last?.message != item.message {
                    history.append(item)
                    activity[event.sessionID] = Array(history.suffix(12))
                }
            }
            if raw["title"] != nil { appOwnedTitles[event.sessionID] = nil }
            if raw["message"] != nil { appOwnedMessages[event.sessionID] = nil }
            let supersedesDecision: Set<AgentEventKind> = [.sessionStarted, .working, .toolStarted, .toolFinished, .toolFailed, .waiting, .approvalRequested, .completed, .failed, .sessionEnded]
            if !preservesPending && supersedesDecision.contains(event.kind) { cancelRequest(event.sessionID) }
            if waitingForReply && [.approval, .waiting].contains(store.sessions[event.sessionID]?.status ?? .idle), let rid = raw["request_id"] as? String, !rid.isEmpty, rid.count <= 160 {
                let requestedTimeout = raw["response_timeout"] as? Double ?? 60
                guard requestedTimeout.isFinite, (0.1...110).contains(requestedTimeout) else { reply(json(["ok": false, "decision": "invalid_timeout", "request_id": rid])); return }
                pending[event.sessionID] = PendingRequest(expiresAt: ProcessInfo.processInfo.systemUptime + requestedTimeout, sessionID: event.sessionID, requestID: rid, message: raw["message"] as? String ?? raw["prompt"] as? String ?? "Агент ожидает ответа", messageIsAppOwned: raw["message"] == nil && raw["prompt"] == nil, question: raw["question"] as? Bool == true, receivedAt: Date(), reply: reply)
                if showingHistory { activeFilter = "Внимание" }
            } else { reply(json(["ok": true, "disposition": String(describing: disposition)])) }
            if let status = store.sessions[event.sessionID]?.status, ![.approval, .waiting].contains(status) { cancelRequest(event.sessionID) }
            // onLayout refreshes the policy synchronously after the event.
            presentationPolicy?.noteActivity(refreshImmediately: onLayout == nil)
            let newStatus = store.sessions[event.sessionID]?.status
            if let id = event.attentionRequestID, !inheritedAttention {
                observedAttention[event.sessionID] = (id, ProcessInfo.processInfo.systemUptime)
            } else if event.id?.hasPrefix("desktop-stream:") == true || event.id?.hasPrefix("local-state:") == true ||
                        (event.provider != "codex" && event.kind == .working) ||
                        [.sessionStarted, .completed, .failed, .sessionEnded].contains(event.kind) {
                observedAttention[event.sessionID] = nil
            }
            let newAttention = attentionIdentity(event.sessionID)
            if !suppressPresentation, let status = newStatus,
               oldStatus != newStatus || oldAttention != newAttention || event.attentionRequestID != previousObservedAttention {
                reminders.update(id: event.sessionID, status: status, now: ProcessInfo.processInfo.systemUptime,
                    delay: defaults.double(forKey: "followupMinutes") * 60, includeCompleted: defaults.bool(forKey: "followupCompleted"))
                let repeatedObservation = event.attentionRequestID != nil && event.attentionRequestID == previousObservedAttention
                let needsAnswer = newAttention != nil && !repeatedObservation && defaults.bool(forKey: "attentionReveal")
                let completed = status == .completed && oldStatus != status && defaults.bool(forKey: "completionReveal")
                if (needsAnswer || completed), !quiet, defaults.bool(forKey: "autoExpand"),
                   presentationPolicy?.canAutomaticallyReveal(for: store.sessions[event.sessionID]) ?? true {
                    if needsAnswer {
                        showAgents = false
                        openAttentionIfIdle()
                    }
                    reveal(reason: needsAnswer ? "response-needed" : "completed")
                }
            }
            closeEmptyAttention()
            if oldAttention != nil, newAttention == nil { resumeAutoDismiss() }
            if let status = newStatus,
               let cue = sessionSounds.consume(event, status: status, restoring: suppressPresentation) {
                soundPlayer.play(cue: cue, sessionID: event.sessionID,
                    enabled: defaults.bool(forKey: "sound"), quiet: quiet,
                    volume: defaults.double(forKey: "soundVolume"),
                    workingEnabled: defaults.bool(forKey: "soundWorking"))
            }
            revision += 1
            onLayout?()
        } catch { reply(json(["ok": false, "error": "invalid_event", "message": L10n.eventError(error)])) }
    }

    private func connectionOrigin(for event: AgentEvent, from source: AgentConnection.Origin) -> AgentConnection.Origin? {
        guard let id = event.connectionID else {
            // SSH events need a profile identity; otherwise they could mutate a
            // local legacy session or lend remote presence to a local app.
            if source.isRemote { return nil }
            return source
        }
        let configurations = remoteConnections.agentConfigurations.filter { $0.provider == event.provider && $0.connectionID == id }
        guard configurations.count <= 1 else { return nil }
        let owners = Set(configurations.map(\.connectorID))
        switch source {
        case .local:
            guard owners.isEmpty else { return nil }
        case .remoteUnmanaged:
            guard owners.isEmpty else { return nil }
        case .remote(let connectorID):
            guard remoteConnections.connections.contains(where: { $0.id == connectorID }),
                  owners.isEmpty || owners == [connectorID] else { return nil }
        case .unknown:
            guard owners.count <= 1 else { return nil }
        }
        if let previous = connectionReceipts[event.provider + "/" + id], previous.origin != .unknown {
            guard previous.origin == source else { return nil }
        }
        return source
    }

    private func noteConnection(_ event: AgentEvent, at receivedAt: Date, origin: AgentConnection.Origin) -> Bool {
        guard let connectionID = event.connectionID else { return false }
        let provider = event.provider.lowercased()
        let key = provider + "/" + connectionID
        if let previous = connectionReceipts[key] {
            guard event.timestamp >= previous.eventAt,
                  event.id == nil || event.id != previous.eventID else { return false }
        }
        if connectionReceipts[key] == nil, connectionReceipts.count >= 1024,
           let oldest = connectionReceipts.min(by: { $0.value.lastSeen < $1.value.lastSeen })?.key {
            connectionReceipts.removeValue(forKey: oldest)
        }
        let name = event.connectionName?.trimmingCharacters(in: .whitespacesAndNewlines)
        connectionReceipts[key] = AgentConnection.Observation(provider: provider, connectionID: connectionID,
            name: name.flatMap { $0.isEmpty ? nil : $0 } ?? connectionReceipts[key]?.name ?? provider, lastSeen: receivedAt,
            eventAt: event.timestamp, eventID: event.id, origin: origin)
        return true
    }

    func tick(at monotonicNow: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        refreshRoam()
        // Passive requests are not IPC decisions. They still expire while a
        // new catalog snapshot is queued behind a slow historical import.
        let now = Date()
        for (id, deadline) in roamDeadlines where deadline.expiry <= now {
            roamDeadlines[id] = nil
            if observedAttention[id]?.id == deadline.request, pending[id] == nil,
               store.sessions[id]?.provider == "pi-roam" { dismiss(id) }
        }
        defer { refreshSessionPresentation?() }
        var changed = false
        let ordered = store.orderedSessions
        let before = visibleSessions(in: ordered)
        // Freshness is the only clock-dependent input of AgentConnection.project.
        // Don't rebuild and sort the full list twice on every idle tick.
        func freshnessChanged(_ seen: Date) -> Bool {
            AgentConnection.isFresh(seen, at: now) != AgentConnection.isFresh(seen, at: presenceNow)
        }
        if legacyProviderReceipts.values.contains(where: freshnessChanged) ||
           connectionReceipts.values.contains(where: { freshnessChanged($0.lastSeen) }) { presenceNow = now }
        let foreground: Set<String>
        if defaults.bool(forKey: "suppressWhenTargetAppFrontmost"),
           let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            foreground = Set(before.lazy.filter { $0.terminalBundleID == frontBundle }.map(\.id))
        } else {
            foreground = []
        }
        let due = reminders.due(now: monotonicNow,
            states: Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.status) }), foregroundIDs: foreground)
        let eligibleReminder = due.contains { id in
            guard let session = store.sessions[id] else { return false }
            let enabled = session.status == .completed
                ? defaults.bool(forKey: "followupCompleted") && defaults.bool(forKey: "completionReveal")
                : defaults.bool(forKey: "attentionReveal")
            let actionable = session.status == .completed || attentionIdentity(id, at: monotonicNow) != nil
            return enabled && actionable && (presentationPolicy?.canAutomaticallyReveal(for: session) ?? true)
        }
        if !quiet && !expanded && defaults.bool(forKey: "autoExpand") && defaults.double(forKey: "followupMinutes") > 0 && eligibleReminder { presentationPolicy?.noteActivity(); reveal(reason: "reminder") }
        for (id, request) in pending where monotonicNow >= request.expiresAt {
            expireRequest(id, expectedToken: request.token)
            changed = true
        }
        for (id, requests) in codexInteractions where requests.contains(where: { $0.expiresAt <= monotonicNow }) {
            let remaining = requests.filter { $0.expiresAt > monotonicNow }
            if requests.contains(where: \.local), let snapshot = localCodex[id] {
                localCodex[id] = snapshot.excludingAnswered(answeredLocalRequests, at: monotonicNow)
            }
            receiveCodexInteractions(id, requests: remaining)
            // Only retire the wait owned by this request and turn. A newer
            // question, a separate permission hook or a failure must survive.
            if remaining.isEmpty, pending[id] == nil, let session = store.sessions[id],
               let owner = observedAttention[id]?.id,
               requests.contains(where: { $0.id == owner && $0.turnID == session.turnID }),
               session.status == .waiting || session.status == .approval {
                if let thread = configuredThread(session) {
                    let event = AgentEvent(sessionID: id, provider: "codex", kind: thread.attention ?? .working,
                        id: "local-state:" + UUID().uuidString, turnID: thread.turn, attentionRequestID: thread.attentionID)
                    if let data = try? JSONEncoder().encode(event) {
                        receive(data, suppressPresentation: true, reply: { _ in })
                    }
                } else {
                    observedAttention[id] = nil
                    store.expireInteraction(sessionID: id)
                    reminders.cancel(id)
                    closeEmptyAttention()
                }
            }
            changed = true
        }
        // Only the local desktop observer refreshes its passive wait. Hook-only
        // providers send one prompt and a separate resolution, with no heartbeat.
        for session in ordered where session.status == .waiting && session.needsAttention && usesAttentionLease(session) {
            let id = session.id
            guard store.sessions[id]?.status == .waiting, pending[id] == nil, codexInteractions[id] == nil,
                  configuredThread(session)?.attention == nil else { continue }
            let stale = observedAttention[id].map { monotonicNow - $0.seenAt >= 45 }
                ?? (now.timeIntervalSince(session.updatedAt) >= 300)
            if stale {
                store.expireInteraction(sessionID: id)
                reminders.cancel(id)
                changed = true
            }
        }
        // Retain the observer identity so a delayed heartbeat cannot replay a reveal.
        observedAttention = observedAttention.filter { store.sessions[$0.key] != nil }
        if changed { closeEmptyAttention(); resumeAutoDismiss() }
        let timeout = defaults.integer(forKey: "idleMinutes")
        // A mutating call on @Published sends objectWillChange even if the
        // reducer leaves every session untouched. Publish actual changes only.
        var nextStore = store
        let expired = timeout > 0 ? nextStore.expireStaleSessions(now: now, timeout: Double(timeout) * 60) : []
        let pruned = nextStore.pruneSessions(now: now, retention: 24 * 60 * 60)
        let changedStore = !expired.isEmpty || !pruned.isEmpty
        if changedStore {
            store = nextStore
            for id in expired { cancelRequest(id) }
            for id in pruned { forgetCard(id) }
            closeEmptyAttention()
        }
        let after = changedStore || changed ? sessions : before
        if let selectedID, !after.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
            requestBrowseSessionID = nil
            changed = true
        }
        if changed || (changedStore && before.map(\.id) != after.map(\.id)) { revision += 1; onLayout?() }
    }

    private func refreshAgentPresence() {
        let applications = NSWorkspace.shared.runningApplications
        let running = AgentConnection.runningProviders(detected: detectedHarnesses,
            applicationPaths: Set(applications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path }),
            bundleIdentifiers: Set(applications.compactMap(\.bundleIdentifier)))
        if running != runningAgentProviders { runningAgentProviders = running; onLayout?() }
    }

    func respond(_ id: String, expectedToken: String, decision: String, answer: String? = nil) {
        guard let request = pending[id], request.token == expectedToken else { return }
        guard ProcessInfo.processInfo.systemUptime < request.expiresAt else { expireRequest(id, expectedToken: expectedToken); return }
        guard [.approval, .waiting].contains(store.sessions[id]?.status ?? .idle) else { cancelRequest(id); return }
        guard decision == "deny" || (decision == "allow" && !request.question) ||
              (decision == "answer" && request.question && answer?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
               (answer?.utf8.count ?? 0) <= AgentInteraction.maxAnswerBytes) else { return }
        pending.removeValue(forKey: id)
        var response: [String: Any] = ["ok": true, "decision": decision, "request_id": request.requestID]
        if let answer { response["answer"] = answer }
        observedAttention[id] = nil
        let messageKey = decision == "deny" ? "Вы отклонили действие" : decision == "answer" ? "Вы выбрали ответ. Ожидаем событие агента." : "Вы разрешили этот запрос. Ожидаем событие агента."
        if !restoreIndependentQuestion(id) {
            inject(["event": "waiting", "session_id": id, "provider": store.sessions[id]?.provider ?? "custom",
                    "id": "interaction-submitted:\(request.token)", "message": messageKey], appOwnedMessageKey: messageKey)
        }
        request.reply(json(response))
        resumeAutoDismiss()
    }
    private func expireRequest(_ id: String, expectedToken: String) {
        guard let request = pending[id], request.token == expectedToken else { return }
        pending.removeValue(forKey: id)
        observedAttention[id] = nil
        if !restoreIndependentQuestion(id) {
            store.expireInteraction(sessionID: id)
            reminders.cancel(id)
            closeEmptyAttention()
            resumeAutoDismiss()
            onLayout?()
        }
        request.reply(json(["ok": false, "decision": "timeout", "request_id": request.requestID]))
    }
    // A hook temporarily owns the reply controls. Its deadline and decision
    // apply only to that hook, even if the same turn also has an async question.
    private func restoreIndependentQuestion(_ id: String) -> Bool {
        guard let session = store.sessions[id], session.provider == "codex",
              let request = codexInteractions[id]?.first(where: {
                  $0.turnID == session.turnID && $0.method == "thread-follower-steer-turn" &&
                      $0.expiresAt > ProcessInfo.processInfo.systemUptime
              }) ?? configuredThread(session)?.requests.first(where: { $0.expiresAt > ProcessInfo.processInfo.systemUptime }) else { return false }
        let event = AgentEvent(sessionID: id, provider: "codex", kind: .waiting,
            turnID: request.turnID, attentionRequestID: request.id)
        guard let data = try? JSONEncoder().encode(event) else { return false }
        receive(data, suppressPresentation: true, reply: { _ in })
        return true
    }
    func interactions(for id: String) -> [AgentInteraction] {
        // A live hook owns its reply channel; do not show a second set of
        // Desktop controls for the same permission request.
        if let request = pending[id] {
            guard ProcessInfo.processInfo.systemUptime < request.expiresAt else { return [] }
            let message = request.messageIsAppOwned ? L10n.tr(request.message) : request.message
            return [AgentInteraction(id: request.token, sessionID: id, detail: request.question ? "" : message,
                questions: request.question ? [.init(id: "answer", title: message, options: [], optionDescriptions: [], secret: false)] : [],
                actions: request.question ? [.init(id: "deny", label: "interaction.deny", destructive: true)] : [.init(id: "allow", label: "interaction.allowOnce", destructive: false),
                    .init(id: "deny", label: "interaction.deny", destructive: true)], expiresAt: request.expiresAt)]
        }
        let now = ProcessInfo.processInfo.systemUptime
        return codexInteractions[id]?.compactMap { $0.expiresAt > now ? $0.presentation : nil } ?? []
    }

    func respondToInteraction(_ request: AgentInteraction, action: String? = nil, answers: [String: String] = [:]) {
        guard let status = store.sessions[request.sessionID]?.status, status == .waiting || status == .approval,
              interactions(for: request.sessionID).contains(request),
              request.expiresAt > ProcessInfo.processInfo.systemUptime,
              request.actions.contains(where: { $0.id == action }) || (action == nil && request.accepts(answers: answers)) else { return }
        if let hook = pending[request.sessionID], hook.token == request.id {
            respond(request.sessionID, expectedToken: hook.token,
                decision: action ?? "answer", answer: answers["answer"])
        } else if let native = codexInteractions[request.sessionID]?.first(where: { $0.id == request.id }) {
            respondToCodex(native, action: action, answers: answers)
        }
    }

    func configuredThread(_ session: AgentSession) -> CodexLocalSession? {
        guard session.provider == "codex", session.connectionID == nil,
              let current = localCodex[session.id], current.turn == session.turnID else { return nil }
        return current
    }

    // The selection belongs to the thread. Tool hooks can report their own
    // turn after a restart. Never use these labels to route a reply.
    func selectedThreadSettings(_ session: AgentSession) -> (model: String?, effort: String?)? {
        guard session.provider == "codex", session.connectionID == nil, session.status.isActive,
              let thread = localCodex[session.id], thread.id == session.id else { return nil }
        return (thread.model, thread.effort)
    }

    func displayEffort(_ session: AgentSession) -> String? {
        selectedThreadSettings(session)?.effort ?? session.reasoningEffort
    }

    func receiveLocalSessions(_ received: [String: CodexLocalSession], bootstrap: Bool) {
        guard defaults.bool(forKey: "codexAutoDetect"), !paused else { return }
        let snapshots = received.mapValues { $0.excludingAnswered(answeredLocalRequests) }
        let previous = localCodex
        guard previous != snapshots else { return }
        localCodex = snapshots
        for id in Set(previous.keys).union(snapshots.keys) where snapshots[id] != previous[id] {
            let current = snapshots[id]
            let old = previous[id]
            let session = store.sessions[id]
            guard session?.connectionID == nil, session == nil || session?.provider == "codex",
                  codexInteractions[id]?.contains(where: { !$0.local }) != true else { continue }
            if current == nil || current?.turn != old?.turn {
                if codexInteractions[id]?.first?.local == true { receiveCodexInteractions(id, requests: []) }
                // Clear only the local wait we installed. A hook or a more
                // recent Desktop request may already own the same session.
                if let old, let owner = old.attentionID, observedAttention[id]?.id == owner,
                   let session, session.turnID == old.turn, pending[id] == nil,
                   session.status == .waiting || session.status == .approval {
                    let event = AgentEvent(sessionID: id, provider: "codex", kind: .working,
                        id: "local-state:" + UUID().uuidString, turnID: old.turn)
                    if let data = try? JSONEncoder().encode(event) {
                        receive(data, suppressPresentation: true, reply: { _ in })
                    }
                }
            }
            guard let current else { continue }
            if let session, let turn = session.turnID, turn != current.turn { continue }
            if let session, !session.status.isActive { continue }
            guard !sessionFilter.hides(path: session?.projectPath ?? current.path, firstPrompt: session?.firstPrompt) else { continue }
            let localWait = old?.attentionID != nil && old?.attentionID == observedAttention[id]?.id
            let passiveWait = session?.status == .waiting && session?.lastEventID?.hasPrefix("desktop-stream:") == true &&
                observedAttention[id] == nil
            let resolved = (localWait || passiveWait) && current.attention == nil
            let actionable = current.requests.filter { $0.expiresAt > ProcessInfo.processInfo.systemUptime }
            if actionable.isEmpty, codexInteractions[id]?.first?.local == true {
                receiveCodexInteractions(id, requests: [])
            }
            if pending[id] == nil, session == nil || session?.turnID == nil || resolved ||
               (current.attention != nil && actionable.isEmpty && old?.attentionID != current.attentionID) {
                let event = AgentEvent(sessionID: id, provider: "codex", kind: current.attention ?? .working,
                    id: "local-state:" + UUID().uuidString, title: session == nil ? current.title : nil,
                    projectPath: current.path, targetURL: "codex://threads/\(id)", modelName: current.model,
                    turnID: current.turn, attentionRequestID: current.attentionID)
                if let data = try? JSONEncoder().encode(event) {
                    receive(data, suppressPresentation: bootstrap || current.attention == nil, reply: { _ in })
                }
            }
            if !actionable.isEmpty, store.sessions[id]?.status.isActive == true {
                receiveCodexInteractions(id, requests: actionable, restoring: bootstrap)
            }
        }
        onLayout?()
    }

    func receiveCodexInteractions(_ id: String, requests: [CodexInteraction], restoring: Bool = false) {
        guard defaults.bool(forKey: "codexAutoDetect") else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let requests = requests.filter { $0.expiresAt > now && $0.sessionID == id }
        let previous = codexInteractions[id] ?? []
        guard previous != requests else { return }
        codexInteractions[id] = requests.isEmpty ? nil : requests
        let active = Set(codexInteractions.values.flatMap { $0.map(\.id) })
        interactionErrors.formIntersection(active)
        if requests.isEmpty, pending[id] == nil, let session = store.sessions[id], session.status == .waiting,
           configuredThread(session)?.attention == nil, let owner = observedAttention[id]?.id,
           previous.contains(where: { !$0.local && $0.id == owner && $0.turnID == session.turnID }) {
            store.expireInteraction(sessionID: id)
            reminders.cancel(id)
            observedAttention[id] = nil
            closeEmptyAttention()
        }
        if let request = requests.first, pending[id] == nil, let session = store.sessions[id],
           session.provider == "codex", !sessionFilter.hides(path: session.projectPath, firstPrompt: session.firstPrompt) {
            let event = AgentEvent(sessionID: id, provider: "codex",
                kind: request.isApproval ? .approvalRequested : .waiting, turnID: request.turnID, attentionRequestID: request.id)
            if let data = try? JSONEncoder().encode(event) {
                receive(data, suppressPresentation: restoring, reply: { _ in })
            }
            // Subsequent questions can arrive while the first one is still open.
            for extra in requests.dropFirst() where !previous.contains(where: { $0.id == extra.id }) {
                var additional = event
                additional.attentionRequestID = extra.id
                if let cue = sessionSounds.consume(additional, status: .waiting, restoring: restoring) {
                    soundPlayer.play(cue: cue, sessionID: id, enabled: defaults.bool(forKey: "sound"),
                        quiet: quiet, volume: defaults.double(forKey: "soundVolume"))
                }
            }
        }
        revision += 1
        onLayout?()
        if requests.isEmpty { resumeAutoDismiss() }
    }
    func respondToCodex(_ request: CodexInteraction, action: String? = nil, answers: [String: String] = [:]) {
        guard codexInteractions[request.sessionID]?.contains(request) == true,
              request.expiresAt > ProcessInfo.processInfo.systemUptime,
              !(codexInteractions[request.sessionID] ?? []).contains(where: { interactionSubmitting.contains($0.id) }),
              !interactionErrors.contains(request.id) else { return }
        interactionSubmitting.insert(request.id)
        let completion: (Bool) -> Void = { [weak self] success in
            guard let self else { return }
            self.interactionSubmitting.remove(request.id)
            if success, request.local, !request.isApproval {
                self.answeredLocalRequests.insert(request.id)
                self.receiveLocalSessions(self.localCodex, bootstrap: false)
            }
            if !success, self.codexInteractions[request.sessionID]?.contains(where: { $0.id == request.id }) == true {
                self.interactionErrors.insert(request.id)
            }
        }
        if let codexResponder { codexResponder(request, action, answers, completion) }
        else if let codexObserver { codexObserver.respond(request, action: action, answers: answers, completion: completion) }
        else { completion(false) }
    }
    func cancelRequest(_ id: String) {
        guard pending[id] != nil else { return } // Avoid an empty @Published write and draft pruning.
        if let p = pending.removeValue(forKey: id) { p.reply(json(["ok": false, "decision": "cancelled", "request_id": p.requestID])) }
    }
    private func usesAttentionLease(_ session: AgentSession) -> Bool {
        session.provider == "codex" && session.connectionID == nil
    }

    func attentionIdentity(_ id: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String? {
        if let request = pending[id], now < request.expiresAt { return "reply:\(request.requestID)" }
        if let request = codexInteractions[id]?.first(where: { now < $0.expiresAt }) { return request.id }
        if let session = store.sessions[id], session.status == .waiting || session.status == .approval,
           let current = configuredThread(session), current.attention != nil { return current.attentionID }
        guard let request = observedAttention[id], let session = store.sessions[id],
              [.waiting, .approval].contains(session.status) else { return nil }
        if let deadline = roamDeadlines[id], deadline.request == request.id, deadline.expiry <= Date() { return nil }
        if session.status == .waiting || session.provider == "pi-roam", !usesAttentionLease(session), pending[id] == nil, codexInteractions[id] == nil {
            return request.id
        }
        guard (0..<45).contains(now - request.seenAt) else { return nil }
        return request.id
    }
    private func resumeAutoDismiss() {
        guard expanded, expansionOrigin == .automatic, !pointerInside,
              pending.isEmpty, codexInteractions.isEmpty, !sessions.contains(where: { attentionIdentity($0.id) != nil }) else { return }
        scheduleRevealDismiss(after: 0.45)
    }
    func dismiss(_ id: String) { dismissSessions([id]) }
    private func forgetCard(_ id: String) {
        roamDeadlines[id] = nil
        piRoamWork[id] = nil
        piRoamChildReplies[id] = nil
        activity[id] = nil
        appOwnedTitles[id] = nil
        appOwnedMessages[id] = nil
        measuredSessionHeights[id] = nil
    }
    private func dismissSessions(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for id in ids {
            reminders.cancel(id)
            cancelRequest(id)
            codexInteractions[id] = nil
            observedAttention[id] = nil
            store.removeSession(id: id)
            forgetCard(id)
            if selectedID == id { selectedID = nil; requestBrowseSessionID = nil }
        }
        closeEmptyAttention()
        revision += 1
        onLayout?()
    }
    func reconcileFilters() {
        for session in store.orderedSessions where sessionFilter.hides(path: session.projectPath, firstPrompt: session.firstPrompt) {
            dismiss(session.id)
        }
    }
    func clearFinished() {
        let ids = sessions.filter { [.completed, .failed, .ended].contains($0.status) }.map(\.id)
        guard !ids.isEmpty else { return }
        // Clear is a deliberate interaction with an open panel. Preserve that
        // ownership even when the last session disappears in session-only mode.
        if expanded { setExpanded(true, origin: .manual) }
        dismissSessions(ids)
    }
    func inject(_ object: [String: Any], appOwnedTitleKey: String? = nil, appOwnedMessageKey: String? = nil) {
        receive(json(object), reply: { _ in })
        if let id = object["session_id"] as? String {
            if let appOwnedTitleKey { appOwnedTitles[id] = appOwnedTitleKey }
            if let appOwnedMessageKey { appOwnedMessages[id] = appOwnedMessageKey }
        }
    }
    func json(_ object: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8) }
    func setExpanded(_ value: Bool, origin: IslandExpansionOrigin = .manual, reason: String? = nil) {
        guard !value || (canExpandNotch && (origin == .manual || sessionPresentation.allowsNotch)) else { return }
        if !value {
            menuFullscreenDisplayID = nil
            requestBrowseSessionID = nil
        }
        if !value && livePanelPhase == .open {
            livePanelPointerEntered = false
            livePanelPhase = .closing
        }
        cancelExpansionTimer()
        cancelRevealTimer()
        if value { expansionOrigin = origin }
        if value && !expanded && (!pending.isEmpty || !codexInteractions.isEmpty) {
            showAgents = false
            openAttentionIfIdle()
            // Preserve an active draft. A stale selection must never cover
            // the actionable question that just reopened the panel.
            if showingAttention {
                let items = attentionItems
                if !items.contains(where: { $0.id == selectedAttention && $0.request != nil }) {
                    selectedAttention = items.first?.id
                }
            }
        }
        guard expanded != value else { presentationPolicy?.expansionChanged(value, origin: origin); return }
        if !value {
            let overPill = compactHoverRegion?.contains(hoverLocation()) ?? pointerInside
            hoverCooldownUntil = overPill ? ProcessInfo.processInfo.systemUptime + 0.6 : 0
        }
        expansionHistory.append(["time": Date().timeIntervalSince1970, "expanded": value,
                                 "origin": String(describing: origin), "reason": reason ?? String(describing: origin)])
        expansionHistory = Array(expansionHistory.suffix(24))
        // AppKit owns the outer geometry. Do not run a second SwiftUI layout
        // transition while the hosting view is being resized by its window.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { expanded = value }
        if origin != .automatic {
            soundPlayer.play(cue: value ? .expand : .collapse, sessionID: "island-ui",
                enabled: defaults.bool(forKey: "sound"), quiet: quiet,
                volume: defaults.double(forKey: "soundVolume"))
        }
        presentationPolicy?.expansionChanged(value, origin: origin)
        onLayout?()
        if value && origin == .manual && canExpandNotch { focusPanel?() }
    }
    private func cancelExpansionTimer() {
        expansionGeneration &+= 1
        expansionTimer?.invalidate()
        expansionTimer = nil
        hoverIntent = nil
    }
    private func cancelRevealTimer() {
        revealGeneration &+= 1
        revealTimer?.invalidate()
        revealTimer = nil
    }
    func reveal(reason: String = "response-needed") {
        guard sessionPresentation.allowsNotch && canExpandNotch else { return }
        if expanded, expansionOrigin != .automatic { return }
        setExpanded(true, origin: .automatic, reason: reason)
        guard pending.isEmpty, codexInteractions.isEmpty else { return }
        scheduleRevealDismiss(after: max(2, defaults.double(forKey: "revealDwell")))
    }
    private func scheduleRevealDismiss(after delay: TimeInterval) {
        cancelRevealTimer()
        let generation = revealGeneration
        revealTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.revealGeneration == generation, self.expanded,
                      !self.pointerInside, self.pending.isEmpty, self.codexInteractions.isEmpty,
                      !self.defaults.bool(forKey: "keepOpen") else { return }
                self.setExpanded(false, origin: .automatic, reason: "dwell-expired")
            }
        }
    }
    func hover(_ inside: Bool) {
        let inside = inside && canExpandNotch && containsHoverLocation(hoverLocation())
        guard pointerInside != inside else { return }
        pointerInside = inside
        cancelExpansionTimer()
        if inside && !showHover { return }
        let generation = expansionGeneration
        if inside {
            guard !expanded else { return }
            guard ProcessInfo.processInfo.systemUptime >= hoverCooldownUntil else { return }
            hoverIntent = HoverIntent(location: hoverLocation(), at: ProcessInfo.processInfo.systemUptime)
            let timer = Timer(timeInterval: HoverIntent.sampleInterval, repeats: true) { [weak self] timer in
                Task { @MainActor in
                    guard let self, self.expansionGeneration == generation else { timer.invalidate(); return }
                    guard self.showHover, self.pointerInside, !self.expanded else { self.cancelExpansionTimer(); return }
                    let location = self.hoverLocation()
                    guard self.containsHoverLocation(location) else { self.hover(false); return }
                    if self.hoverIntent?.sample(location: location, at: ProcessInfo.processInfo.systemUptime,
                                                delay: self.defaults.double(forKey: "hoverDelay")) == true {
                        self.setExpanded(true, origin: .hover)
                    }
                }
            }
            expansionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else if canCollapseAfterPointerLeave {
            expansionTimer = Timer.scheduledTimer(withTimeInterval: IslandTiming.hoverExit, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.expansionGeneration == generation,
                          self.canCollapseAfterPointerLeave else { return }
                    self.setExpanded(false, origin: self.expansionOrigin == .automatic ? .automatic : .hover)
                }
            }
        }
    }
    private func containsHoverLocation(_ location: CGPoint) -> Bool {
        hoverHitTest?(location) ?? hoverRegion?.contains(location) ?? true
    }
    func hoverMovement(to location: CGPoint) {
        guard pointerInside, !expanded else { return }
        guard containsHoverLocation(location) else { hover(false); return }
        // Observe motion between timer ticks as well, so crossing and returning
        // within a sample interval cannot count as a stationary pause.
        _ = hoverIntent?.sample(location: location, at: ProcessInfo.processInfo.systemUptime,
                                delay: defaults.double(forKey: "hoverDelay"))
    }
    private var canCollapseAfterPointerLeave: Bool {
        // Do not interpret moving away from the separate system card as
        // leaving Sessions. Ordinary hover-close applies after actual pointer
        // movement through the visible expanded window, not its future frame.
        if sessionPresentation.mode == .liveActivity {
            guard livePanelPointerEntered, defaults.bool(forKey: "collapseOnMouseLeave") else { return false }
        }
        return presentationPolicy?.canCollapseOnMouseLeave ??
            (expanded && !pointerInside && pending.isEmpty && codexInteractions.isEmpty && !defaults.bool(forKey: "keepOpen"))
    }
    func activateSession(_ session: AgentSession) {
        if defaults.bool(forKey: "disableClickJump") {
            selectSession(selectedID == session.id ? nil : session.id)
        } else { jump(session) }
    }
    func jump(_ session: AgentSession) {
        guard !defaults.bool(forKey: "disableClickJump") else { return }
        navigationGeneration += 1
        let generation = navigationGeneration
        navigationNoticeTimer?.invalidate(); navigationNoticeTimer = nil
        navigationErrorID = nil
        navigationNoticeKey = nil
        if isRemoteSession(session) {
            showNavigationNotice(session.id, key: "session.remote", generation: generation)
            return
        }
        guard let destination = SessionDestination.resolve(session) else {
            showNavigationNotice(session.id, key: "session.noLocalTarget", generation: generation)
            return
        }
        sessionNavigator.open(destination) { [weak self] success in
            guard let self, self.navigationGeneration == generation else { return }
            if success {
                self.reminders.cancel(session.id)
            } else {
                self.showNavigationNotice(session.id, key: "session.openFailed", generation: generation)
            }
        }
    }
    func isRemoteSession(_ session: AgentSession) -> Bool {
        guard let id = session.connectionID else { return false }
        if connectionReceipts[session.provider + "/" + id]?.origin.isRemote == true { return true }
        return remoteConnections.agentConfigurations.contains { $0.provider == session.provider && $0.connectionID == id }
    }
    private func showNavigationNotice(_ id: String, key: String, generation: Int) {
        navigationNoticeTimer?.invalidate()
        navigationErrorID = id; navigationNoticeKey = key
        navigationNoticeTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.navigationGeneration == generation else { return }
                self.navigationErrorID = nil; self.navigationNoticeKey = nil
                self.navigationNoticeTimer = nil
                self.onLayout?()
            }
        }
        onLayout?()
    }
    func selectSession(_ id: String?) {
        presentationPolicy?.noteActivity()
        if expanded {
            expansionOrigin = .manual
            cancelRevealTimer()
            presentationPolicy?.expansionChanged(true, origin: .manual)
        }
        requestBrowseSessionID = expanded ? id : nil
        selectedID = id
        if let id { reminders.cancel(id) }
        onLayout?()
    }
    func moveSelection(_ delta: Int) {
        guard tab == .sessions, !showingHistory else { return }
        if showingAttention {
            let items = attentionItems
            guard !items.isEmpty else { return }
            let current = items.firstIndex { $0.id == selectedAttention } ?? 0
            selectAttention(items[min(items.count - 1, max(0, current + delta))].id)
            return
        }
        let items = filtered
        guard !items.isEmpty else { return }
        let index = selectedID.flatMap { id in items.firstIndex { $0.id == id } } ?? (delta > 0 ? -1 : items.count)
        selectSession(items[min(items.count - 1, max(0, index + delta))].id)
    }
    /// Task shortcuts only act on the currently visible list. A remembered
    /// selection from another tab or filter must never launch a hidden task.
    func handlePanelKey(_ keyCode: UInt16, characters: String?) -> Bool {
        guard expanded else { return false }
        if keyCode == 53 { setExpanded(false); return true }
        guard tab == .sessions, !showingHistory else { return false }
        if showingAttention {
            let items = attentionItems
            if [125, 126].contains(keyCode) { moveSelection(keyCode == 125 ? 1 : -1); return true }
            guard let characters, let number = Int(characters), (0...9).contains(number) else { return false }
            let index = number == 0 ? 9 : number - 1
            guard items.indices.contains(index) else { return false }
            selectAttention(items[index].id)
            return true
        }
        let items = filtered
        switch keyCode {
        case 125, 126:
            guard !items.isEmpty else { return false }
            moveSelection(keyCode == 125 ? 1 : -1)
        case 36, 76:
            guard !defaults.bool(forKey: "disableClickJump"),
                  let id = selectedID, let session = items.first(where: { $0.id == id }) else { return false }
            jump(session)
        default:
            guard let characters, let number = Int(characters), (1...9).contains(number),
                  items.indices.contains(number - 1) else { return false }
            selectSession(items[number - 1].id)
        }
        return true
    }

    func shutdown() {
        usage.onRoamUpdate = nil
        history.shutdown()
        usage.shutdown(); quota.stop()
        remoteConnections.disconnectAll(); codexObserver?.stop(); piObserver?.stop(); timer?.invalidate()
        for observer in presenceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        presenceObservers.removeAll()
        cancelExpansionTimer(); cancelRevealTimer()
        navigationNoticeTimer?.invalidate(); navigationNoticeTimer = nil
        for id in Array(pending.keys) { cancelRequest(id) }
        server?.stop()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: AppModel
    var panel: IslandPanel!
    var statusItem: NSStatusItem!
    private var utilityStatusItemObservation: AnyCancellable?
    private var reconciliationDemandObservation: AnyCancellable?
    private(set) var statusIconStyle: CompanionStyle?
    private var statusCustomPet: CustomCompanion?
    var settingsWindow: NSWindow?
    private var allowLegacyOverlay = true
    private var transientCloseWatchdog: Task<Void, Never>?
    private var widgetHandoff: Task<Void, Never>?
    private var widgetHandoffDeadline: Task<Void, Never>?
    private var widgetFullscreenDisplayID: String?
    private var startupReopenDeadline: Task<Void, Never>?
    private let liveLifecycleLog = Logger(subsystem: "io.github.eugeneb1ack.si-notch", category: "LiveActivityLifecycle")
    private let liveHandoffLog = Logger(subsystem: "io.github.eugeneb1ack.si-notch", category: "LiveActivityHandoff")
    private var deferredSessionsLink = false
    var settingsPresented = false
    private var settingsTab = 0
    private var settingsProvider = "codex"
    var hotKey: EventHotKeyRef?
    var eventHandler: EventHandlerRef?
    var panelKeyMonitor: Any?
    var observers: [NSObjectProtocol] = []
    private var frameAnimation: IslandWindowAnimator?
    private let fullScreenSpaceProbe = FullscreenSpaceProbe()
    // Populated only by the development QA exporter; no production logging.
    var onAnimationFrame: ((IslandWindowAnimator.FrameTiming) -> Void)?
    private var targetPanelFrame: NSRect?
    private var targetScreenID: String?
    private var targetBelowMenu = false
    private var targetExpanded = false
    private var shortcutConfiguration: String?

    init(model: AppModel? = nil) {
        self.model = model ?? AppModel(defaults: CommandLine.arguments.contains(where: { ["--qa-interactions", "--qa-showcase-only", "--qa-attention-only"].contains($0) })
            ? UserDefaults(suiteName: "si-notch.interaction-qa.\(UUID().uuidString)")! : .standard)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = Self.sessionsPanelBehavior(inFullscreen: false)
        panel.isMovable = false; panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.animationBehavior = .none
        let host = TrackingHost(rootView: IslandView(model: model))
        // SwiftUI content must not impose a new window minimum/ideal size midway
        // through the AppKit frame animation.
        host.sizingOptions = []
        host.onHover = { [weak model] inside in model?.hover(inside) }
        host.onPhysicalMovementInsideWindow = { [weak model] in model?.recordPhysicalEntryIntoLivePanel() }
        host.onPointerMove = { [weak model] location in model?.hoverMovement(to: location) }
        model.hoverHitTest = { [weak host] location in host?.containsHoverPoint(location) ?? false }
        panel.contentView = host
        model.onLayout = { [weak self] in self?.sessionLayoutChanged() }
        model.refreshSessionPresentation = { [weak self] in self?.reconcileSessionActivity() }
        model.changeSessionPresentation = { [weak self] mode in self?.selectSessionSurface(mode) }
        model.retrySessionActivity = { [weak self] in self?.reconcileSessionActivity(explicit: true) }
        model.openLivePanel = { [weak self] in self?.openActivitySessions() }
        model.sessionPresentation.onNotchVisibilityChanged = { [weak self] in self?.synchronizeSessionSurface() }
        model.sessionPresentation.foregroundSnapshot = { [weak self] in
            guard let self else { return (counts: .init(working: 0, attention: 0), foreground: false) }
            return (self.model.liveSessionCounts, self.sessionActivityIsForeground)
        }
        model.openSettings = { [weak self] in self?.showSettings() }
        model.openUsage = { [weak self] id in
            guard let self else { return }
            self.model.usage.selectedID = id
            self.showSettings(); self.setSettingsContent(tab: 8)
        }
        model.openIntegrations = { [weak self] in
            guard let self else { return }
            self.showSettings()
            self.setSettingsContent(tab: 1, provider: "codex")
        }
        model.openRemoteConnections = { [weak self] in
            self?.showSettings()
            self?.setSettingsContent(tab: 10, provider: "hermes")
        }
        model.closeSettings = { [weak self] in self?.settingsWindow?.close() }
        model.focusPanel = { [weak self] in
            guard let self, self.model.canExpandNotch, self.panel.isVisible else { return }
            self.panel.makeKey()
        }
        installMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // There may be a surviving native activity while the process starts.
        // Subscribe once the system state has been reconciled below.
        statusItem.isVisible = false
        refreshStatusIcon()
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshStatusIcon() }
            })
        rebuildMenu()
        layout()
        if let i = CommandLine.arguments.firstIndex(of: "--qa-export"), CommandLine.arguments.indices.contains(i + 1) {
            panel.orderFrontRegardless()
            QAExporter.run(delegate: self, directory: URL(fileURLWithPath: CommandLine.arguments[i + 1], isDirectory: true))
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--qa-interactions"), CommandLine.arguments.indices.contains(i + 2) {
            QAInteractionSession.start(delegate: self, socket: CommandLine.arguments[i + 1], sessionID: CommandLine.arguments[i + 2])
            return
        }
        #if SI_NATIVE_LIVE_ACTIVITY
        if #available(macOS 27.3, *) {
            let controller = SessionLiveController(backend: NativeSessionBackend(defaults: model.defaults))
            model.attachSystemActivity(controller)
        }
        #endif
        model.utilityIsVisible = { [weak self] in self?.statusItem?.isVisible ?? false }
        utilityStatusItemObservation = model.sessionPresentation.$utilityStatusItemVisible.sink { [weak self] visible in
            self?.refreshStatusIcon()
            self?.statusItem?.isVisible = visible
        }
        model.presentationPolicy = PresentationPolicy(defaults: model.defaults,
            state: { [weak self] in
                guard let self else { return IslandPresentationState() }
                var state = self.model.presentationState
                state.isSettingsVisible = self.settingsPresented
                return state
            }, panel: { [weak self] in self?.panel },
            onVisibilityChange: { [weak self] in self?.applyIslandVisibility($0) },
            onAutoDismiss: { [weak model] in model?.setExpanded(false, origin: .automatic) },
            fullScreen: { [weak self] in self?.isFullScreen() == true },
            missionControl: { [weak self] in
                guard let self, let screen = self.selectedScreen() else { return false }
                return self.fullScreenSpaceProbe.isInMissionControl(on: screen)
            },
            onFullScreenChange: { [weak self] in self?.fullScreenChanged($0) })
        fullScreenSpaceProbe.onOcclusionChange = { [weak self] in
            self?.model.presentationPolicy?.refresh()
        }
        if let policy = model.presentationPolicy {
            reconciliationDemandObservation = model.sessionPresentation.$mode
                .combineLatest(model.$livePanelPhase)
                .map { Self.requiresPeriodicPresentation(mode: $0.0, phase: $0.1) }
                .removeDuplicates()
                .sink { [weak policy] in policy?.setPeriodicReconciliationEnabled($0) }
        }
        model.presentationPolicy?.start()
        model.start()
        UpdateBackgroundChecker.shared.start()
        installShortcut()
        panelKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, self.model.expanded,
                  !(self.panel.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
            return self.model.handlePanelKey(event.keyCode, characters: event.charactersIgnoringModifiers) ? nil : event
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in
            self?.invalidateFullscreenAccess()
            self?.fullScreenSpaceProbe.reset()
            self?.layout(allowAnimation: false)
            self?.model.presentationPolicy?.refresh()
        } })
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    if name == NSWorkspace.activeSpaceDidChangeNotification { self?.invalidateFullscreenAccess() }
                    self?.layout(allowAnimation: false)
                }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.layout(allowAnimation: false) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in
            self?.model.reconcileFilters(); self?.model.refreshCodexObserver(); self?.reconcileSessionActivity(); self?.layout(); self?.rebuildMenu(); self?.installMainMenu(); self?.installShortcut()
            self?.settingsWindow?.title = L10n.tr("si-notch · Настройки")
        } })
        let source = SessionActivityLaunch.source(event: NSAppleEventManager.shared().currentAppleEvent,
            isDefault: (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? NSNumber)?.boolValue == true,
            hidden: NSApp.isHidden, arguments: CommandLine.arguments)
        if deferredSessionsLink { deferredSessionsLink = false; openActivitySessions(activateFromWidget: true) }
        else if CommandLine.arguments.contains("--settings") { showSettings() }
        else if model.sessionPresentation.mode == .liveActivity {
            liveLifecycleLog.info("Native activity startup: \(source.rawValue, privacy: .public)")
            if source == .ordinaryOpen && !sessionActivityIsForeground {
                requestNativeStartupForeground()
            } else {
                reconcileSessionActivity()
            }
        } else if source == .ordinaryOpen && !model.defaults.bool(forKey: "agentDiscoveryPresented") {
            model.defaults.set(true, forKey: "agentDiscoveryPresented")
            model.openIntegrations?()
        }
    }

    private func requestNativeStartupForeground() {
        guard startupReopenDeadline == nil, model.sessionPresentation.mode == .liveActivity,
              model.sessionPresentation.isSupported, model.systemActivity?.running == false else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        configuration.allowsRunningApplicationSubstitution = false
        // LSUIElement does not activate a cold app on default open. A public
        // foreground reopen targets the same now-running bundle. Suppress its
        // one echo so this user action shows only the native indicator.
        startupReopenDeadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.startupReopenDeadline = nil
        }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] running, error in
            Task { @MainActor in
                guard let self else { return }
                guard error == nil, running?.processIdentifier == getpid() else {
                    self.startupReopenDeadline?.cancel()
                    self.startupReopenDeadline = nil
                    self.liveLifecycleLog.error("Native activity startup: foreground reopen failed")
                    return
                }
                self.reconcileSessionActivity()
            }
        }
    }

    func sessionLayoutChanged() {
        reconcileSessionActivity()
        // The system item still needs fresh counts, but a closed transient
        // panel cannot change visibility in response to an agent update.
        guard Self.requiresPeriodicPresentation(mode: model.sessionPresentation.mode, phase: model.livePanelPhase) else { return }
        model.presentationPolicy?.refresh()
        layout()
    }

    static func requiresPeriodicPresentation(mode: SessionSurfaceMode, phase: AppModel.LivePanelPhase) -> Bool {
        mode != .liveActivity || phase != .hidden
    }

    // These entry points only navigate. Shell URLs cannot mutate any agent.
    static func acceptsSessionsURL(_ url: URL) -> Bool {
        let value = url.absoluteString
        return value == "si-notch://sessions" || value == "si-notch://sessions/"
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if model.sessionPresentation.mode == .liveActivity,
           urls.compactMap(LiveSessionsLink.token(from:)).contains(where: { model.systemActivity?.acceptsWidgetNavigation($0) == true }) {
            // An Activity can open this temporary fullscreen panel only with
            // its own live card link; the legacy app URL remains desktop-only.
            routeWidgetSessions(allowFullscreenCard: true)
        } else if urls.contains(where: Self.acceptsSessionsURL) {
            routeWidgetSessions()
        }
    }

    #if SI_NATIVE_LIVE_ACTIVITY
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard #available(macOS 27.3, *),
              userActivity.activityType == NSUserActivityTypeLiveActivity else { return false }
        routeWidgetSessions()
        return true
    }
    #endif

    private func routeWidgetSessions(allowFullscreenCard: Bool = false) {
        guard model.presentationPolicy != nil else { deferredSessionsLink = true; return }
        openActivitySessions(activateFromWidget: true, allowFullscreenCard: allowFullscreenCard)
    }

    private var sessionActivityIsForeground: Bool {
        NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
    }

    private func reconcileSessionActivity(explicit: Bool = false) {
        guard model.sessionPresentation.mode == .liveActivity || model.sessionPresentation.status == .returningToNotch else { return }
        model.sessionPresentation.reconcile(model.liveSessionCounts, foreground: sessionActivityIsForeground, explicit: explicit)
    }
    func applicationDidBecomeActive(_ notification: Notification) { reconcileSessionActivity() }
    func applicationDidResignActive(_ notification: Notification) { reconcileSessionActivity() }
    private func openActivitySessions(activateFromWidget: Bool = false, allowFullscreenCard: Bool = false) {
        guard widgetHandoff == nil else { return }
        // LaunchServices can activate the host and bring its last Settings
        // window forward before it delivers the widget URL. An Open Sessions
        // action owns only the session panel, even if fullscreen blocks it.
        if let settingsWindow, settingsPresented || settingsWindow.isVisible || settingsWindow.isMiniaturized {
            settingsWindow.close()
        }
        model.presentationPolicy?.refresh()
        let cardScreen = allowFullscreenCard ? clickedNativeFullscreenScreen() : nil
        guard cardScreen != nil || !blocksOrdinarySessionsInFullscreen else { return }
        if model.sessionPresentation.mode != .liveActivity {
            model.revealLiveSessions()
            return
        }
        // Desktop navigation may focus the app as before. A fullscreen card
        // only orders a nonactivating panel on the already-active Space.
        if activateFromWidget && cardScreen == nil && !NSApp.isActive { NSApp.activate() }
        if activateFromWidget {
            if model.livePanelPhase == .open && model.systemActivity?.isSystemSurfaceClear == true {
                if model.tab != .sessions { model.revealLiveSessions() }
                return
            }
            // A currently open panel may have been reached through the
            // shortcut rather than following a native card.
            if model.livePanelPhase != .hidden { dismissTransientLivePanel(restoreNative: false) }
            widgetFullscreenDisplayID = cardScreen.map(screenID(_:))
            model.presentationPolicy?.refresh()
            beginWidgetHandoff()
            return
        }
        if model.livePanelPhase != .open || model.tab != .sessions { model.revealLiveSessions() }
        openTransientLivePanel(activateFromWidget: activateFromWidget)
    }

    private func beginWidgetHandoff() {
        guard widgetHandoff == nil else { return }
        guard let priorIDs = model.sessionPresentation.prepareWidgetNavigation() else {
            widgetFullscreenDisplayID = nil
            return
        }
        liveHandoffLog.info("Waiting for ActivityKit dismissal before showing Sessions")
        widgetHandoff = Task { @MainActor [weak self] in
            guard let self else { return }
            let ready = await self.model.sessionPresentation.waitForWidgetNavigation(priorIDs)
            guard !Task.isCancelled else { return }
            self.model.presentationPolicy?.refresh()
            guard !Task.isCancelled, ready, self.model.sessionPresentation.mode == .liveActivity,
                  self.widgetFullscreenDisplayID != nil ? self.widgetFullscreenSpaceStillActive : !self.blocksOrdinarySessionsInFullscreen else {
                self.cancelWidgetHandoff()
                return
            }
            self.widgetHandoff = nil
            self.widgetHandoffDeadline?.cancel()
            self.widgetHandoffDeadline = nil
            self.model.revealLiveSessions()
            self.openTransientLivePanel(activateFromWidget: true, explicitFullscreenCard: self.widgetFullscreenDisplayID != nil)
        }
        widgetHandoffDeadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            // Never stack the surfaces if the OS has not confirmed dismissal.
            self.liveHandoffLog.error("ActivityKit dismissal did not settle; Sessions stayed closed")
            self.cancelWidgetHandoff()
        }
    }

    private func cancelWidgetHandoff(restoreNative: Bool = true) {
        guard let handoff = widgetHandoff else { return }
        widgetHandoff = nil
        handoff.cancel()
        widgetHandoffDeadline?.cancel()
        widgetHandoffDeadline = nil
        widgetFullscreenDisplayID = nil
        model.sessionPresentation.endSessionsPanel()
        if restoreNative { reconcileSessionActivity() }
    }

    private func openTransientLivePanel(activateFromWidget: Bool = false, explicitFullscreenCard: Bool = false) {
        guard widgetHandoff == nil,
              explicitFullscreenCard ? widgetFullscreenSpaceStillActive : !blocksOrdinarySessionsInFullscreen,
              model.sessionPresentation.beginSessionsPanel() else {
            if explicitFullscreenCard {
                widgetFullscreenDisplayID = nil
                model.sessionPresentation.endSessionsPanel()
                reconcileSessionActivity()
            }
            return
        }
        let prior = model.livePanelPhase
        guard model.admitLivePanel(explicitFullscreenCard: explicitFullscreenCard) else {
            widgetFullscreenDisplayID = nil
            model.sessionPresentation.endSessionsPanel()
            reconcileSessionActivity()
            return
        }
        panel.collectionBehavior = Self.sessionsPanelBehavior(inFullscreen: explicitFullscreenCard)
        liveHandoffLog.info("Opening the existing Sessions panel")
        transientCloseWatchdog?.cancel()
        transientCloseWatchdog = nil
        // Give the existing animator a transparent compact frame to start from.
        // Reopening during collapse instead retargets from the current frame.
        if prior == .hidden {
            layout(allowAnimation: false)
            guard model.canDrawPanel else { dismissTransientLivePanel(); return }
            panel.orderFrontRegardless()
        }
        model.presentationPolicy?.noteActivity()
        model.setExpanded(true)
        if activateFromWidget && !explicitFullscreenCard && model.canExpandNotch {
            panel.makeKeyAndOrderFront(nil)
        } else {
            model.focusPanel?()
        }
    }
    private func selectSessionSurface(_ mode: SessionSurfaceMode) {
        if model.sessionPresentation.mode != mode {
            cancelWidgetHandoff(restoreNative: false)
            dismissTransientLivePanel(restoreNative: false)
        }
        model.sessionPresentation.select(mode)
        refreshStatusIcon()
        reconcileSessionActivity(explicit: true)
    }
    private func synchronizeSessionSurface() {
        guard panel != nil else { return }
        let allowed = model.sessionPresentation.allowsNotch
        guard allowed != allowLegacyOverlay else { return }
        allowLegacyOverlay = allowed
        if !allowed {
            dismissTransientLivePanel()
            frameAnimation?.stop()
            frameAnimation = nil
            panel.orderOut(nil)
            panel.level = .statusBar
            if let host = panel.contentView as? TrackingHost<IslandView> {
                host.tracksHiddenHover = false
                host.resetHover(requiringExit: false)
            }
            model.setExpanded(false, origin: .automatic)
            model.hover(false)
        }
        // Keep the Space observer alive in both modes. It admits explicit
        // desktop actions and immediately suppresses a panel on fullscreen entry.
        model.presentationPolicy?.refresh(forceVisibilityUpdate: true)
    }
    private func dismissTransientLivePanel(restoreNative: Bool = true) {
        transientCloseWatchdog?.cancel()
        transientCloseWatchdog = nil
        guard model.livePanelPhase != .hidden else { return }
        frameAnimation?.stop()
        frameAnimation = nil
        // Restore while the app is still legitimately foreground. Make the
        // fading surface fully transparent first; the two never draw together.
        // Changing the model can synchronously order out the panel, so do not
        // publish its closed phase or run layout before requesting restoration.
        panel.alphaValue = 0
        model.sessionPresentation.endSessionsPanel()
        if restoreNative { reconcileSessionActivity() }
        model.releaseLivePanel()
        model.setExpanded(false, origin: .automatic)
        model.hover(false)
        panel.orderOut(nil)
        panel.collectionBehavior = Self.sessionsPanelBehavior(inFullscreen: false)
        panel.alphaValue = 1
        widgetFullscreenDisplayID = nil
    }
    private func finishLivePanelCollapse() {
        if model.livePanelPhase == .closing { dismissTransientLivePanel() }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        startupReopenDeadline?.cancel()
        startupReopenDeadline = nil
        model.sessionPresentation.cancelForegroundRetry()
        cancelWidgetHandoff(restoreNative: false)
        dismissTransientLivePanel(restoreNative: false)
        guard let activity = model.systemActivity, activity.hasPendingWork else { return .terminateNow }
        activity.stop()
        // A stalled system service must not prevent logout or an app update.
        var answered = false
        let reply: @MainActor () -> Void = {
            if !answered { answered = true; sender.reply(toApplicationShouldTerminate: true) }
        }
        Task { @MainActor in await activity.waitForWrites(); reply() }
        Task { @MainActor in try? await Task.sleep(nanoseconds: 2_000_000_000); reply() }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { frameAnimation?.stop(); model.presentationPolicy?.stop(); fullScreenSpaceProbe.reset(); model.shutdown(); if let panelKeyMonitor { NSEvent.removeMonitor(panelKeyMonitor) }; if let hotKey { UnregisterEventHotKey(hotKey) }; if let eventHandler { RemoveEventHandler(eventHandler) } }
    private func isFullScreen(on target: NSScreen? = nil) -> Bool {
        guard let screen = target ?? selectedScreen() else { return false }
        let space: FullScreenDetector.SpaceEvidence
        if fullScreenSpaceProbe.read(on: screen) == .fullScreen {
            space = NSScreen.screens.count == 1 || NSScreen.screensHaveSeparateSpaces
                ? .fullScreenOnDisplay : .sharedFullScreenSpace
        } else { space = .unknown }
        return FullScreenDetector.isFullScreen(on: screen, space: space)
    }
    private var blocksOrdinarySessionsInFullscreen: Bool {
        if model.presentationPolicy?.isFullScreen == true { return true }
        guard model.sessionPresentation.mode == .liveActivity else { return false }
        if let cursorScreen, fullScreenSpaceProbe.read(on: cursorScreen) == .fullScreen { return true }
        return !model.defaults.bool(forKey: "hideInFullScreen") &&
            (selectedScreen().map(isConfirmedNativeFullscreen(on:)) ?? false)
    }

    private func isConfirmedNativeFullscreen(on screen: NSScreen) -> Bool {
        let displays = NSScreen.screens
        return (displays.count == 1 || NSScreen.screensHaveSeparateSpaces) &&
            fullScreenSpaceProbe.read(on: screen) == .fullScreen
    }

    private var cursorScreen: NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(location) })
    }

    private func clickedNativeFullscreenScreen() -> NSScreen? {
        guard let screen = cursorScreen, isConfirmedNativeFullscreen(on: screen) else { return nil }
        return screen
    }

    private var widgetFullscreenSpaceStillActive: Bool {
        guard widgetFullscreenDisplayID != nil, let screen = selectedScreen() else { return false }
        return isConfirmedNativeFullscreen(on: screen)
    }

    private func invalidateFullscreenAccess() {
        if model.menuFullscreenDisplayID != nil { model.setExpanded(false, origin: .automatic) }
        invalidateWidgetFullscreenAccess()
    }

    private func invalidateWidgetFullscreenAccess() {
        guard widgetFullscreenDisplayID != nil else { return }
        cancelWidgetHandoff()
        dismissTransientLivePanel()
        widgetFullscreenDisplayID = nil
    }

    static func sessionsPanelBehavior(inFullscreen fullscreen: Bool) -> NSWindow.CollectionBehavior {
        // Show Desktop can slide a transient panel offscreen as it expands
        // without changing its AppKit frame. Keep the overlay stationary.
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        if fullscreen { behavior.insert(.canJoinAllApplications) }
        return behavior
    }

    func selectedScreen() -> NSScreen? {
        if let scopedDisplay = model.menuFullscreenDisplayID ?? widgetFullscreenDisplayID {
            return NSScreen.screens.first(where: { screenID($0) == scopedDisplay })
        }
        let preferred = model.defaults.string(forKey: "screenID")
        if let preferred, let screen = NSScreen.screens.first(where: { screenID($0) == preferred }) { return screen }
        if model.defaults.bool(forKey: "followFocus"), let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) { return screen }
        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
    }
    func layout(allowAnimation: Bool = true) {
        let isLive = model.sessionPresentation.mode == .liveActivity
        guard !isLive || model.canDrawPanel, let screen = selectedScreen() else { return }
        if !isLive {
            let behavior = Self.sessionsPanelBehavior(inFullscreen: model.menuFullscreenDisplayID != nil)
            if panel.collectionBehavior != behavior { panel.collectionBehavior = behavior }
        }
        if model.livePanelPhase == .closing && transientCloseWatchdog == nil {
            // A display link stops ticking if this window becomes fully occluded.
            transientCloseWatchdog = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                self?.finishLivePanelCollapse()
            }
        }
        let geometry = NotchGeometry(screenFrame: screen.frame, topInset: screen.safeAreaInsets.top,
                                     auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
                                     auxiliaryTopRightArea: screen.auxiliaryTopRightArea,
                                     backingScaleFactor: screen.backingScaleFactor)
        let placement = IslandPlacement(geometry: geometry,
            belowMenu: model.defaults.string(forKey: "displayMode") == "belowMenu",
            menuBarHeight: max(NSStatusBar.system.thickness, screen.frame.maxY - screen.visibleFrame.maxY))
        if model.floatingSurface != placement.isFloating { model.floatingSurface = placement.isFloating }
        if model.trailingSurface != placement.isTrailing { model.trailingSurface = placement.isTrailing }
        if model.cameraWidth != placement.cameraWidth { model.cameraWidth = placement.cameraWidth }
        if model.headerHeight != placement.headerHeight { model.headerHeight = placement.headerHeight }
        panel.hasShadow = placement.isFloating
        let width = min(screen.frame.width - 24, max(360, model.defaults.double(forKey: "panelWidth")))
        if model.expandedPanelWidth != width { model.expandedPanelWidth = width }
        // The closed island has no cards. Keep its previous expanded height
        // for the collapse and measure the latest content on the next open.
        if model.expanded {
            let maxHeight = max(345, model.defaults.double(forKey: "panelHeight"))
            let height = model.panelHeight(limitedTo: min(screen.frame.height - 80, maxHeight))
            if model.expandedPanelHeight != height { model.expandedPanelHeight = height }
        }
        let height = model.expandedPanelHeight
        let menuMode = placement.isFloating
        let rightWidth = model.compactStatusWidth
        let compactFrame = placement.compactFrame(leftWidth: model.compactWingWidth, rightWidth: rightWidth)
        let rect = model.expanded
            ? placement.expandedFrame(width: width, height: height)
            : compactFrame
        // Compact activation always follows the destination immediately. An
        // already open panel may retain an ongoing interaction across a resize.
        model.hoverRegion = rect
        model.compactHoverRegion = compactFrame
        if let host = panel.contentView as? TrackingHost<IslandView> {
            host.hiddenInteractionFrame = placement.fullScreenRevealFrame(
                leftWidth: model.compactWingWidth, rightWidth: rightWidth)
            host.allowsHoverDuringDrag = model.expanded
            host.updateInteraction(frame: rect,
                shape: .surface(progress: model.expanded ? 1 : 0, shoulder: model.compactShoulderWidth,
                                floating: placement.isFloating, reduceMotion: true),
                preservingHover: model.expanded && targetExpanded && targetScreenID == screenID(screen) &&
                    targetBelowMenu == menuMode)
        }
        let currentScreenID = screenID(screen)
        let animate = allowAnimation && targetPanelFrame != nil && panel.isVisible &&
            targetScreenID == currentScreenID && targetBelowMenu == menuMode &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Events and preferences may request the same destination while the
        // visible window is still travelling. Do not restart that animation.
        if targetPanelFrame == rect && animate && (panel.frame == rect || frameAnimation?.isRunning == true) { return }
        let velocity = frameAnimation?.isRunning == true ? frameAnimation!.velocity : .init()
        let transition: IslandFrameMotion.Transition
        if model.expanded != targetExpanded { transition = model.expanded ? .expand : .collapse }
        else if let animation = frameAnimation, animation.isRunning { transition = animation.transition }
        else { transition = .resize }
        frameAnimation?.stop()
        frameAnimation = nil
        targetPanelFrame = rect
        targetScreenID = currentScreenID
        targetBelowMenu = menuMode
        targetExpanded = model.expanded
        guard panel.frame != rect else { finishLivePanelCollapse(); return }
        // A system reposition is not an animation origin. Reattach first so the
        // next hover expands down from the screen edge rather than from a gap.
        guard animate, abs(panel.frame.maxY - rect.maxY) < 0.5 else {
            panel.setFrame(rect, display: true, animate: false)
            finishLivePanelCollapse()
            return
        }
        // Retain an explicitly cancellable animation so reversal, display changes,
        // and Reduce Motion start from the real current frame without a late snap.
        let animation = IslandWindowAnimator(window: panel, destination: rect,
            transition: transition, framesPerSecond: screen.maximumFramesPerSecond,
            initialVelocity: velocity, onFrame: onAnimationFrame, onSettled: { [weak self] in self?.finishLivePanelCollapse() })
        frameAnimation = animation
        animation.start()
    }
    func applyIslandVisibility(_ visible: Bool) {
        let host = panel.contentView as? TrackingHost<IslandView>
        host?.tracksHiddenHover = false
        // The visibility decision includes any explicit, display-scoped menu opening.
        if visible && model.canDrawPanel {
            // A transient Live panel is ordered by the explicit user route to
            // let frame animation begin at the cutout rather than jump.
            if model.sessionPresentation.allowsNotch {
                layout(allowAnimation: false)
                panel.orderFrontRegardless()
            }
        } else {
            if model.presentationPolicy?.currentDecision?.hiddenReason == .missionControl, model.livePanelPhase == .open {
                dismissTransientLivePanel()
            } else if model.livePanelPhase == .closing {
                finishLivePanelCollapse()
            } else {
                panel.orderOut(nil)
            }
            panel.level = .statusBar
            model.hover(false)
            if model.presentationPolicy?.currentDecision?.hiddenReason == .noSessions {
                model.setExpanded(false, origin: .automatic)
            }
            layout(allowAnimation: false)
        }
    }
    func fullScreenChanged(_ active: Bool) {
        // Selecting the menu on a different display can itself switch the probe
        // to a fullscreen Space. A real Space/display change revokes this grant.
        if active && model.menuFullscreenDisplayID != nil { return }
        // Entering a fullscreen Space must also dismiss an already-open panel.
        // A pointer parked at the camera must not wake a hidden overlay.
        if widgetFullscreenDisplayID != nil && (widgetHandoff != nil || model.livePanelAdmittedInFullscreen) {
            invalidateWidgetFullscreenAccess()
        } else if active {
            cancelWidgetHandoff()
            dismissTransientLivePanel()
        }
        model.hover(false)
        model.setExpanded(false, origin: .automatic)
        (panel.contentView as? TrackingHost<IslandView>)?.resetHover(requiringExit: active)
    }
    func screenID(_ s: NSScreen) -> String { String(describing: s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? "main") }
    func refreshStatusIcon() {
        guard let button = statusItem?.button else { return }
        let selection = model.defaults.string(forKey: "companionStyle") ?? ""
        let style = CompanionStyle(rawValue: selection) ?? .robot
        let pet = selection.hasPrefix("custom:") ? CustomCompanionLibrary.shared.selected(selection)?.pet : nil
        guard statusIconStyle != style || pet != statusCustomPet else { return }
        if let pet, let image = CompanionRaster.image(sprite: pet.sprite(status: .idle, time: 0, greeting: false, reduceMotion: true),
                                                      pose: .target(.idle), customColors: pet.colors) {
            button.image = NSImage(cgImage: image, size: NSSize(width: 18, height: 18))
        } else {
            button.image = StatusBarIcon.make(style: style)
        }
        statusIconStyle = style
        statusCustomPet = pet
    }

    func windowDidMove(_ notification: Notification) {
        guard notification.object as? IslandPanel === panel, let targetPanelFrame,
              abs(panel.frame.maxY - targetPanelFrame.maxY) >= 0.5 else { return }
        // Repair actual frame changes without ordering a hidden panel front.
        layout(allowAnimation: false)
    }
    func rebuildMenu() {
        let m = NSMenu()
        @discardableResult
        func item(_ title: String, _ symbol: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let entry = m.addItem(withTitle: title, action: action, keyEquivalent: key)
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            return entry
        }
        item(L10n.tr("Открыть si-notch"), "macbook", #selector(openIslandFromMenu))
        item(L10n.tr("companion.title") + "…", "pawprint.fill", #selector(showCompanions))
        item(L10n.tr("settings.usage"), "chart.bar", #selector(showUsage))
        m.addItem(.separator())
        item(L10n.tr("Настройки…"), "gearshape", #selector(showSettings), key: ",")
        let available = model.defaults.string(forKey: "updateAvailableVersion") ?? ""
        item(available.isEmpty ? L10n.tr("updates.menuCheck") : L10n.tr("updates.menuAvailable", available),
                 "arrow.triangle.2.circlepath", #selector(showUpdates))
        let plugins = PluginUpdateCatalog.displayed(
            data: model.defaults.data(forKey: "updatePluginCatalog") ?? Data(), availableVersion: available,
            channel: UpdateChannel(rawValue: model.defaults.string(forKey: "updateChannel") ?? "stable") ?? .stable)
        if !plugins.isEmpty {
            let item = m.addItem(withTitle: L10n.tr("updates.plugins.title"), action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for plugin in plugins {
                let link = submenu.addItem(withTitle: "\(plugin.name) \(plugin.version) · \(L10n.tr(plugin.change.labelKey))",
                                           action: #selector(openPluginInstallation(_:)), keyEquivalent: "")
                link.representedObject = plugin
                link.target = self
            }
            item.submenu = submenu
        }
        m.addItem(.separator())
        item(model.paused ? L10n.tr("Возобновить события") : L10n.tr("Приостановить события"),
                 model.paused ? "play" : "pause", #selector(togglePause))
        item(L10n.tr("Тихий режим"), "moon", #selector(toggleQuiet)).state = model.quiet ? .on : .off
        item(L10n.tr("Убрать завершённые"), "checkmark.circle", #selector(clearFinished))
        m.addItem(.separator())
        item(L10n.tr("Выйти из si-notch"), "power", #selector(quit), key: "q")
        for i in m.items { i.target = self }
        statusItem.menu = m
    }
    @objc func openPluginInstallation(_ sender: NSMenuItem) {
        guard let plugin = sender.representedObject as? PluginUpdate, plugin.isValid else { return }
        NSWorkspace.shared.open(plugin.installURL)
    }
    @objc func showUsage() { model.openUsage?(nil) }
    @objc func showCompanions() { openSettingsSection(4) }
    @objc func showUpdates() { openSettingsSection(9) }

    private func openSettingsSection(_ tab: Int) {
        guard settingsWindow?.attachedSheet == nil else {
            settingsWindow?.makeKeyAndOrderFront(nil)
            return
        }
        let needsChange = settingsWindow?.contentView != nil && settingsTab != tab
        settingsTab = tab
        showSettings()
        if needsChange { setSettingsContent() }
    }
    @objc func openIslandFromMenu() {
        model.presentationPolicy?.refresh()
        guard model.sessionPresentation.allowsNotch else { toggleIsland(); return }
        let clicked = cursorScreen
        let screen: NSScreen?
        if let clicked, isFullScreen(on: clicked) { screen = clicked }
        else if model.presentationPolicy?.isFullScreen == true { screen = selectedScreen() }
        else { screen = nil }
        guard let screen else { toggleIsland(); return }
        model.openFromFullscreenMenu(on: screenID(screen))
        model.presentationPolicy?.refresh(forceVisibilityUpdate: true)
    }

    @objc func toggleIsland() {
        model.presentationPolicy?.refresh()
        guard !blocksOrdinarySessionsInFullscreen else { return }
        if model.sessionPresentation.mode == .liveActivity {
            if model.livePanelPhase == .open { model.setExpanded(false) }
            else { openTransientLivePanel() }
            return
        }
        guard model.canExpandNotch else { return }
        let hidden = !panel.isVisible
        model.presentationPolicy?.noteActivity()
        model.setExpanded(hidden || !model.expanded)
    }
    @objc func togglePause() {
        model.paused.toggle()
        reconcileSessionActivity()
        rebuildMenu()
    }
    @objc func toggleQuiet() { model.defaults.set(!model.quiet, forKey: "quiet"); rebuildMenu() }
    @objc func clearFinished() { model.clearFinished() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func showSettings() {
        cancelWidgetHandoff()
        settingsPresented = true
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = L10n.tr("si-notch · Настройки"); w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 820, height: 660)
            w.titlebarAppearsTransparent = true
            w.backgroundColor = .windowBackgroundColor
            w.delegate = self
            w.center(); settingsWindow = w
            setSettingsContent()
        } else if settingsWindow?.contentView == nil {
            setSettingsContent()
        }
        model.setExpanded(false, origin: .automatic, reason: "settings-opened")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        model.presentationPolicy?.refresh(forceVisibilityUpdate: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let expectsForeground = SessionActivityLaunch.expectsForegroundOnReopen(NSAppleEventManager.shared().currentAppleEvent)
        if expectsForeground, let echo = startupReopenDeadline {
            echo.cancel()
            startupReopenDeadline = nil
            reconcileSessionActivity()
            return false
        }
        if model.sessionPresentation.mode == .liveActivity {
            if expectsForeground, widgetHandoff == nil { openActivitySessions() }
            // Our flow has already handled the event. AppKit must not apply
            // regular NSWindow reopening in addition to the transient panel.
            return false
        }
        showSettings()
        return true
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        guard closing === settingsWindow else { return }
        settingsPresented = false
        // A retained NSHostingView keeps observing agent events and animating
        // companion previews after its window closes. Recreate it on demand.
        closing.contentView = nil
        model.setExpanded(false, origin: .automatic, reason: "settings-closed")
        model.presentationPolicy?.noteActivity(refreshImmediately: false)
        model.presentationPolicy?.refresh(forceVisibilityUpdate: true)
    }
    private func setSettingsContent(tab: Int? = nil, provider: String? = nil) {
        if let tab { settingsTab = tab }
        if let provider { settingsProvider = provider }
        settingsWindow?.contentView = NSHostingView(rootView: SettingsView(model: model,
            tab: settingsTab, selectedProvider: settingsProvider, onSelectionChange: { [weak self] tab, provider in
                self?.settingsTab = tab
                self?.settingsProvider = provider
            }).defaultAppStorage(model.defaults))
    }
    func installMainMenu() {
        let root = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = appMenu.addItem(withTitle: L10n.tr("Настройки…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        let exit = appMenu.addItem(withTitle: L10n.tr("Выйти из si-notch"), action: #selector(quit), keyEquivalent: "q")
        exit.target = self
        appMenuItem.submenu = appMenu
        root.addItem(appMenuItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: L10n.tr("edit.title"))
        edit.addItem(withTitle: L10n.tr("edit.undo"), action: #selector(AnswerEditor.Input.undo(_:)), keyEquivalent: "z")
        edit.addItem(withTitle: L10n.tr("edit.redo"), action: #selector(AnswerEditor.Input.redo(_:)), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L10n.tr("edit.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L10n.tr("edit.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L10n.tr("edit.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L10n.tr("edit.all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        root.addItem(editItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.tr("Окно"))
        windowMenu.addItem(withTitle: L10n.tr("Закрыть окно"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        root.addItem(windowItem)
        NSApp.mainMenu = root
    }
    func installShortcut() {
        let configuration = "\(model.defaults.bool(forKey: "shortcutEnabled")):\(model.defaults.string(forKey: "shortcutModifier") ?? "ctrlAlt")"
        guard configuration != shortcutConfiguration else { return }
        shortcutConfiguration = configuration
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let eventHandler { RemoveEventHandler(eventHandler); self.eventHandler = nil }
        guard model.defaults.bool(forKey: "shortcutEnabled") else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let opaque = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { delegate.toggleIsland() }
            return noErr
        }, 1, &spec, opaque, &eventHandler)
        let modifiers = controlKey | optionKey | (model.defaults.string(forKey: "shortcutModifier") == "ctrlShiftAlt" ? shiftKey : 0)
        let result = RegisterEventHotKey(UInt32(kVK_Space), UInt32(modifiers), EventHotKeyID(signature: 0x53494E43, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        if result != noErr { model.settingsError = .shortcut(Int(result)) }
    }
}

@MainActor
private protocol MotionTrackingSurface: AnyObject {
    func refreshMotionMonitorDemand()
}

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let editor = firstResponder as? NSTextView {
            if let action = Self.editAction(for: event) {
                if action == #selector(AnswerEditor.Input.undo(_:)) { editor.undoManager?.undo(); return true }
                if action == #selector(AnswerEditor.Input.redo(_:)) { editor.undoManager?.redo(); return true }
                return editor.tryToPerform(action, with: self)
            }
            if let input = editor as? AnswerEditor.Input, input.performKeyEquivalent(with: event) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
    // AppKit can leave the hosting view attached when its panel is ordered
    // out. Notify it at our ordering boundary rather than waiting for detach.
    private func refreshMotionMonitorDemand() {
        (contentView as? any MotionTrackingSurface)?.refreshMotionMonitorDemand()
    }
    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        refreshMotionMonitorDemand()
    }
    override func orderFront(_ sender: Any?) {
        super.orderFront(sender)
        refreshMotionMonitorDemand()
    }
    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        refreshMotionMonitorDemand()
    }
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        refreshMotionMonitorDemand()
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Layout already bounds the panel to its display. AppKit's usable-area
        // constraint must not move this borderless overlay below the menu bar.
        frameRect
    }
}
struct IslandMotionMonitorRegistration {
    var local: (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any?
    var global: (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> Any?
    var remove: (Any) -> Void

    static let appKit = Self(
        local: { NSEvent.addLocalMonitorForEvents(matching: $0, handler: $1) },
        global: { NSEvent.addGlobalMonitorForEvents(matching: $0, handler: $1) },
        remove: { NSEvent.removeMonitor($0) })
}

final class TrackingHost<Content: View>: NSHostingView<Content>, MotionTrackingSurface {
    var area: NSTrackingArea?
    var onHover: ((Bool) -> Void)?
    var onPointerMove: ((CGPoint) -> Void)?
    var onPhysicalMovementInsideWindow: (() -> Void)?
    var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    var pointerButtons: () -> Int = { NSEvent.pressedMouseButtons }
    var allowsHoverDuringDrag = false
    var interactionShape: IslandSilhouette?
    private var retainedHoverRegion: (frame: CGRect, shape: IslandSilhouette?)?
    private var lastMotionTime: TimeInterval?
    var interactionFrame: CGRect? {
        didSet { if oldValue != interactionFrame { synchronizeHover() } }
    }
    private var pointerIsInside = false
    var hiddenInteractionFrame: CGRect?
    var tracksHiddenHover = false {
        didSet { if oldValue != tracksHiddenHover { refreshMotionMonitorDemand() } }
    }
    private var requiresReentry = false
    private var localMotionMonitor: Any?
    private var globalMotionMonitor: Any?
    private var motionVisibilityObservation: NSObjectProtocol?
    var motionMonitorRegistration = IslandMotionMonitorRegistration.appKit

    func updateInteraction(frame: CGRect, shape: IslandSilhouette, preservingHover: Bool) {
        if !preservingHover {
            retainedHoverRegion = nil
        } else if pointerIsInside, retainedHoverRegion == nil, let previous = interactionFrame,
                  !shape.contains(pointerLocation(), inScreenFrame: frame) {
            // Content can shrink away from the Clear button or a collapsed card.
            // Keep a bridge through the previously occupied surface until the
            // pointer reaches the new surface or actually leaves the old one.
            retainedHoverRegion = (previous, interactionShape)
        }
        interactionShape = shape
        interactionFrame = frame
        synchronizeHover()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let motionVisibilityObservation {
            NotificationCenter.default.removeObserver(motionVisibilityObservation)
            self.motionVisibilityObservation = nil
        }
        if let window {
            motionVisibilityObservation = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refreshMotionMonitorDemand() }
            }
        }
        refreshMotionMonitorDemand()
    }

    func refreshMotionMonitorDemand() {
        guard let window, window.isVisible || tracksHiddenHover else {
            if localMotionMonitor != nil || globalMotionMonitor != nil {
                removeMotionMonitors()
                synchronizeHover()
            }
            return
        }
        // Both monitors are needed for our own and other apps' windows.
        // Dragging another window through the notch must cancel opening.
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if localMotionMonitor == nil {
            localMotionMonitor = motionMonitorRegistration.local(events) { [weak self] event in
                self?.synchronizeHover(motion: event)
                return event
            }
        }
        if globalMotionMonitor == nil {
            globalMotionMonitor = motionMonitorRegistration.global(events) { [weak self] event in
                self?.synchronizeHover(motion: event)
            }
        }
    }

    private func removeMotionMonitors() {
        if let localMotionMonitor { motionMonitorRegistration.remove(localMotionMonitor) }
        if let globalMotionMonitor { motionMonitorRegistration.remove(globalMotionMonitor) }
        localMotionMonitor = nil
        globalMotionMonitor = nil
        lastMotionTime = nil
    }

    deinit {
        if let localMotionMonitor { motionMonitorRegistration.remove(localMotionMonitor) }
        if let globalMotionMonitor { motionMonitorRegistration.remove(globalMotionMonitor) }
        if let motionVisibilityObservation { NotificationCenter.default.removeObserver(motionVisibilityObservation) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        if let area { addTrackingArea(area) }
        synchronizeHover()
    }
    func resetHover(requiringExit: Bool) {
        retainedHoverRegion = nil
        requiresReentry = requiringExit && (hiddenInteractionFrame?.contains(pointerLocation()) ?? false)
        pointerIsInside = false
        lastMotionTime = nil
        onHover?(false)
    }
    func containsHoverPoint(_ location: CGPoint) -> Bool {
        guard !requiresReentry, allowsHoverDuringDrag || pointerButtons() == 0 else { return false }
        if let window, window.isVisible, let interactionFrame {
            return contains(location, frame: interactionFrame, shape: interactionShape) ||
                retainedHoverRegion.map { contains(location, frame: $0.frame, shape: $0.shape) } == true
        }
        return tracksHiddenHover && (hiddenInteractionFrame?.contains(location) ?? false)
    }
    private func contains(_ point: CGPoint, frame: CGRect, shape: IslandSilhouette?) -> Bool {
        shape?.contains(point, inScreenFrame: frame) ?? frame.contains(point)
    }
    private func synchronizeHover(motion: NSEvent? = nil) {
        let location = pointerLocation()
        var moved = false
        if let motion, motion.timestamp.isFinite,
           lastMotionTime == nil || motion.timestamp > lastMotionTime! {
            moved = true
            lastMotionTime = motion.timestamp
        }
        if moved, let retained = retainedHoverRegion {
            let reachedNewSurface = interactionFrame.map { contains(location, frame: $0, shape: interactionShape) } == true
            if reachedNewSurface || !contains(location, frame: retained.frame, shape: retained.shape) {
                retainedHoverRegion = nil
            }
        }
        let inside: Bool
        if requiresReentry {
            if hiddenInteractionFrame?.contains(location) != true { requiresReentry = false }
            inside = false
        } else { inside = containsHoverPoint(location) }
        // Resizing/showing a window under a parked pointer is not an entry.
        // A compact target never retains the old expanded interaction region.
        if inside && !pointerIsInside && !moved { return }
        if inside != pointerIsInside {
            pointerIsInside = inside
            if !inside { retainedHoverRegion = nil }
            onHover?(inside)
        }
        if inside, moved {
            onPointerMove?(location)
            if let event = motion,
               [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(event.type),
               let window, window.isVisible, contains(location, frame: window.frame, shape: interactionShape) {
                onPhysicalMovementInsideWindow?()
            }
        }
    }
    override func mouseMoved(with event: NSEvent) { synchronizeHover(motion: event) }
    override func mouseEntered(with event: NSEvent) { synchronizeHover() }
    override func mouseExited(with event: NSEvent) { synchronizeHover() }
}
