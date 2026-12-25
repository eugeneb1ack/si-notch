import SwiftUI
import AppKit
import SINotchCore

private struct SessionHeightPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension AgentStatus {
    var label: String {
        switch self { case .idle: return L10n.tr("На связи"); case .working: return L10n.tr("В работе"); case .waiting: return L10n.tr("Ждёт ответа"); case .approval: return L10n.tr("Нужно разрешение"); case .completed: return L10n.tr("Готово"); case .failed: return L10n.tr("Ошибка"); case .ended: return L10n.tr("Завершена") }
    }
    var tint: Color {
        switch self { case .working: return NotchPalette.work; case .approval, .waiting: return NotchPalette.attention; case .failed: return Color(red: 1, green: 0.47, blue: 0.43); case .completed: return NotchPalette.finished.color; default: return .gray }
    }
    var symbol: String {
        switch self { case .idle: return "circle.dotted"; case .working: return "waveform"; case .waiting: return "bubble.left"; case .approval: return "hand.raised"; case .completed: return "checkmark"; case .failed: return "exclamationmark.triangle"; case .ended: return "stop" }
    }
}

struct IslandView: View {
    @ObservedObject var model: AppModel
    @AppStorage("appLanguage") var appLanguage = "auto"
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage("showCompanion") var showCompanion = true
    @AppStorage("shortcutModifier") var shortcutModifier = "ctrlAlt"
    @AppStorage("shortcutEnabled") var shortcutEnabled = true
    var shortcutLabel: String { shortcutEnabled ? L10n.tr(shortcutModifier == "ctrlShiftAlt" ? "settings.shortcut.ctrlShiftAlt" : "settings.shortcut.ctrlAlt") : "" }
    var body: some View {
        let _ = appLanguage
        GeometryReader { viewport in
            let compactHeight = model.compactHeight
            let summary = model.compactSummary
            let compactWidth = model.cameraWidth + model.compactWingWidth + summary.width + 2 * model.compactShoulderWidth
            let expansion = Self.revealProgress(viewport: viewport.size, compactWidth: compactWidth,
                                                expandedWidth: model.expandedPanelWidth)
            let native = model.sessionPresentation.mode == .liveActivity
            // Live mode has no custom collapsed interface, not even during the
            // initial/last frame. The silhouette grows from the existing cutout.
            let backgroundOpacity = native ? min(1, expansion * 5) : 1
            let reveal = min(1, max(0, (expansion - 0.16) / 0.65))
            let contentOpacity = reveal * reveal * (3 - 2 * reveal)
            ZStack(alignment: model.trailingSurface ? .topTrailing : .top) {
                // The native frame includes one point of top bleed. Do not keep
                // the expanded hierarchy alive for that compact-only pixel.
                if model.expanded || viewport.size.height > compactHeight + 1.5 {
                    // Lay out the content once at its destination width. The native
                    // window reveals it; shrinking text during the transition causes
                    // line wrapping and makes the header visibly jump.
                    expandedContent
                        .frame(width: model.expandedPanelWidth, height: model.expandedPanelHeight, alignment: .top)
                        .opacity(contentOpacity)
                        .allowsHitTesting(model.expanded)
                        .accessibilityHidden(!model.expanded)
                }
                if !native && (!model.expanded || expansion < 0.72) {
                    compactContent(summary).frame(width: compactWidth, height: compactHeight)
                        .opacity(1 - contentOpacity)
                        .allowsHitTesting(!model.expanded)
                        .accessibilityHidden(model.expanded)
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
            .clipped()
            .foregroundStyle(.white)
            .background(IslandAppearanceSurface().opacity(backgroundOpacity))
            .overlay(alignment: .bottom) { if model.paused { Rectangle().fill(.orange).frame(height: 2).opacity(backgroundOpacity) } }
            // The silhouette follows the same live geometry as the window.
            // Switching these radii with the boolean state caused a corner pop
            // before the first animation frame and again on fast reversal.
            .clipShape(IslandSilhouette.surface(progress: expansion, shoulder: model.compactShoulderWidth,
                                                 floating: model.floatingSurface, reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
        .environment(\.locale, Locale(identifier: L10n.language))
        .onExitCommand { model.setExpanded(false) }
        .onMoveCommand { direction in
            if direction == .down { model.moveSelection(1) }
            else if direction == .up { model.moveSelection(-1) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("si-notch, %@", L10n.count("sessions", model.visibleSessionCount)))
    }

    static func revealProgress(viewport: CGSize, compactWidth: CGFloat, expandedWidth: CGFloat) -> CGFloat {
        // Width tracks compact ↔ expanded motion. Height also changes while an
        // already open group/card resizes; using it would reopen the outline and
        // fade the content every time the destination height changes.
        min(1, max(0, (viewport.width - compactWidth) / max(1, expandedWidth - compactWidth)))
    }

    private func compactContent(_ summary: CompactSummary) -> some View {
        let status = summary.companion
        let description = summary.indicators.map { "\($0.id.label) \($0.count)" }.joined(separator: ", ")
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                if model.paused {
                    Image(systemName: "pause.fill").foregroundStyle(.orange)
                } else if showCompanion {
                    CompanionView(status: status, size: 20, interactive: false).allowsHitTesting(false)
                } else {
                    Image(systemName: status.symbol).foregroundStyle(status.tint)
                }
            }.padding(.horizontal, 3).frame(width: model.compactWingWidth)
            Color.clear.frame(width: model.cameraWidth)
            CompactIndicators(summary: summary)
        }
        .padding(.horizontal, model.compactShoulderWidth)
        .font(.system(size: 11))
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { openCompact() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([model.serverError?.text, description.isEmpty ? status.label : description]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openCompact() }
        .help(shortcutLabel)
    }

    private func openCompact() {
        if model.attentionCount > 0 {
            model.tab = .sessions
            model.activeFilter = "Внимание"
        }
        model.setExpanded(true)
    }

    var expandedContent: some View {
        let sessions = model.tab == .sessions ? model.sessions : []
        return VStack(spacing: 0) {
            HStack {
                if model.tab != .sessions {
                    Text(model.tab == .crons ? L10n.tr("crons.title") : L10n.tr("agents.title")).font(.system(size: 11, weight: .medium)).foregroundStyle(NotchDesign.secondary)
                } else if !sessions.isEmpty {
                    HStack(spacing: 6) {
                        if showCompanion { CompanionView(status: model.compactSummary.companion, size: 22) }
                        if model.expandedPanelWidth < 470 {
                            Text("\(sessions.count)").font(.system(size: 11, weight: .medium)).fixedSize()
                                .accessibilityLabel(L10n.count("sessions", sessions.count))
                        } else {
                            Text(model.paused ? L10n.tr("Приём событий на паузе") : L10n.count("sessions", sessions.count))
                                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                    }.foregroundStyle(NotchDesign.secondary)
                }
                Spacer(minLength: 0)
                HStack(spacing: 1) {
                    toolbarButton("chart.bar", label: L10n.tr("settings.usage")) { model.openUsage?(nil) }
                    toolbarButton("gearshape", label: L10n.tr("Настройки")) { model.openSettings?() }
                    toolbarButton("chevron.up", label: L10n.tr("Свернуть панель")) { model.setExpanded(false) }
                }
                .padding(.horizontal, 3).padding(.vertical, 1)

            }
            .frame(height: model.headerHeight).padding(.horizontal, 20)
            // Navigation stays at the top while either tab adapts its height.
            navigation
            if let error = model.serverError {
                Label(error.text, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.red).padding(.horizontal, 22).padding(.bottom, 10)
            }
            VStack(spacing: 0) {
                if model.tab == .crons { CronView(catalog: model.cronCatalog, connections: model.remoteConnections, visible: model.expanded) }
                else if model.showAgents { agentsList } else {
                    if !model.showingHistory && !model.showingAttention && (sessions.count > 3 || !model.search.isEmpty) {
                        HStack(spacing: 7) {
                            Image(systemName: "magnifyingglass").foregroundStyle(NotchDesign.muted)
                            TextField(L10n.tr("Поиск сессий"), text: $model.search,
                                prompt: Text(L10n.tr("Поиск сессий")).foregroundColor(NotchDesign.muted))
                                .textFieldStyle(.plain)
                        }
                        .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 34)
                        .background(NotchDesign.card, in: Capsule())
                        .padding(.horizontal, 16).padding(.vertical, 5)
                        .transition(.opacity)
                    }
                    filters
                    if model.showingHistory { HistoryView(history: model.history, usage: model.usage, presentationVisible: model.expanded, openUsage: { model.openUsage?($0) }) }
                    else if model.showingAttention { AttentionQueueView(model: model, items: model.attentionItems) }
                    else if sessions.isEmpty { emptyState }
                    else {
                        let rows = model.filtered(sessions)
                        ScrollView {
                            LazyVStack(spacing: AppModel.cardSpacing) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { index, session in
                                    SessionCard(session: session, model: model)
                                        .background(GeometryReader { geometry in
                                            Color.clear.preference(key: SessionHeightPreferenceKey.self,
                                                value: [session.id: geometry.size.height])
                                        })
                                        // A promoted card passes in front of the rows it overtakes.
                                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(.black).padding(-2).allowsHitTesting(false))
                                        .zIndex(Double(rows.count - index))
                                        .transition(.opacity)
                                }
                                if rows.isEmpty { Text(L10n.tr("Здесь пока нет сессий")).font(.system(size: 12)).foregroundStyle(.secondary).padding(30) }
                            }
                            .animation(reduceMotion || !model.expanded ? nil : .smooth(duration: 0.24), value: rows.map(\.id))
                            .padding(.horizontal, 16).padding(.bottom, 14)
                        }.scrollIndicators(.hidden)
                        .id(model.activeFilter + "\0" + model.search)
                        .onPreferenceChange(SessionHeightPreferenceKey.self) { model.measureSessionCards($0) }
                    }
                    if !model.showingHistory && (model.quiet || sessions.contains(where: { $0.status == .completed || $0.status == .failed })) {
                        HStack(spacing: 6) {
                            if model.quiet { Label(L10n.tr("Тихий режим"), systemImage: "moon.fill").font(.system(size: 10)) }
                            Spacer()
                            if sessions.contains(where: { $0.status == .completed || $0.status == .failed }) {
                                Button { model.clearFinished() } label: { Text(L10n.tr("Убрать готовые")).font(.system(size: 11)) }.buttonStyle(.plain)
                            }
                        }.foregroundStyle(NotchDesign.muted).padding(.horizontal, 22).padding(.bottom, 12)
                    }
                }
            }.frame(maxHeight: .infinity, alignment: .top)
                .animation(reduceMotion || !model.expanded || !model.search.isEmpty ? nil : .smooth(duration: 0.24),
                           value: sessions.count > 3)
        }
    }
    private func toolbarButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 22)
        }
        .buttonStyle(NotchSegmentStyle(selected: false))
        .help(label).accessibilityLabel(label)
    }

    private var filters: some View {
        let narrow = model.expandedPanelWidth < 480
        let counts = model.compactSummary
        return HStack(spacing: narrow ? 2 : 5) {
            ForEach(model.sessionFilters, id: \.self) { filter in
                let selected = model.activeFilter == filter
                let attention = filter == "Внимание"
                let count = attention ? counts.waiting : filter == "В работе" ? counts.working :
                    filter == "Готово" && !narrow ? counts.completed : 0
                let color = attention ? NotchDesign.attention : filter == "В работе" ? NotchDesign.work : NotchDesign.secondary
                Button { model.activeFilter = filter } label: {
                    HStack(spacing: 4) {
                        Text(L10n.tr(filter)).lineLimit(1).minimumScaleFactor(0.85)
                        if count > 0 {
                            Text(count > 99 ? "99+" : "\(count)")
                                .monospacedDigit().fontWeight(.semibold).foregroundStyle(color)
                                .fixedSize()
                        }
                        if attention && counts.failed > 0 {
                            Text(counts.failed > 99 ? "99+" : "\(counts.failed)")
                                .monospacedDigit().fontWeight(.semibold).foregroundStyle(AgentStatus.failed.tint)
                                .accessibilityLabel("\(AgentStatus.failed.label) \(counts.failed)").fixedSize()
                        }
                    }
                    .font(.system(size: narrow ? 10 : 11, weight: selected ? .semibold : .medium))
                    .padding(.horizontal, narrow ? 5 : 9).frame(height: 27)
                }.buttonStyle(NotchSegmentStyle(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, narrow ? 12 : 16).padding(.bottom, 8)
    }

    var navigation: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                navigationTab(title: L10n.tr("agents.sessions"), symbol: "list.bullet", tab: .sessions)
                navigationTab(title: L10n.tr("crons.title"), symbol: "clock", tab: .crons)
                navigationTab(title: L10n.tr("agents.title"), symbol: "terminal", tab: .agents)
            }.padding(3).background(NotchDesign.card, in: Capsule())
                .padding(.horizontal, 16).frame(height: 39)
        }
    }
    func navigationTab(title: String, symbol: String, tab: IslandTab) -> some View {
        Button {
            model.selectTab(tab)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                if tab == .agents && model.expandedPanelWidth >= 470 {
                    Text(L10n.tr("agents.onlineCount", model.agents.filter { $0.state == .online }.count))
                        .font(.system(size: 10)).monospacedDigit().foregroundStyle(NotchDesign.muted)
                        .help(L10n.tr("agents.presenceHelp"))
                }
            }.font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity).frame(height: 27)
        }.buttonStyle(NotchSegmentStyle(selected: model.tab == tab, navigation: true))
            .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
    }
    var agentsList: some View {
        let agents = model.agents
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(agents.filter { $0.connectorID == nil }) { agent in agentRow(agent) }
                    ForEach(model.remoteConnections.connections.filter(\.showInAgents)) { connection in
                        let profiles = agents.filter { $0.connectorID == connection.id }
                        DisclosureGroup(isExpanded: Binding(get: { model.expandedConnectors.contains(connection.id) }, set: {
                            model.setConnectorExpanded(connection.id, $0)
                        })) {
                            VStack(spacing: 0) {
                                ForEach(profiles) { agent in agentRow(agent).padding(.leading, 12) }
                                if profiles.isEmpty {
                                    Text(L10n.tr("remote.noProfiles")).font(.system(size: 11))
                                        .foregroundStyle(NotchDesign.secondary).frame(height: 32)
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "network").frame(width: 16)
                                Text(connection.displayName).fontWeight(.medium).lineLimit(1)
                                Spacer()
                                Text(L10n.tr("remote.sshState", model.remoteConnections.state(connection.id).label))
                                    .foregroundStyle(NotchDesign.secondary)
                                Text("\(profiles.count)").foregroundStyle(NotchDesign.secondary)
                                Button { model.openRemoteConnections?() } label: { Image(systemName: "gearshape") }
                                    .buttonStyle(.plain).help(L10n.tr("remote.settingsTab"))
                                Circle().fill(model.remoteConnections.state(connection.id) == .connected ? Color.green : Color.gray.opacity(0.5))
                                    .frame(width: 5, height: 5)
                            }.font(.system(size: 11)).frame(height: 32)
                        }.padding(.horizontal, 24).tint(NotchDesign.secondary)
                            .transaction { $0.animation = nil; $0.disablesAnimations = true }
                            .accessibilityIdentifier("agent-connection-" + connection.id.uuidString)
                    }
                    if agents.isEmpty && !model.remoteConnections.connections.contains(where: \.showInAgents) {
                        Text(L10n.tr("agents.empty")).font(.system(size: 12)).foregroundStyle(NotchDesign.secondary).frame(height: 56)
                    }
                }
            }.scrollIndicators(.hidden)
            Button { model.openIntegrations?() } label: {
                Text(L10n.tr("agents.manage")).font(.system(size: 11))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).frame(height: 36)
            }.buttonStyle(.plain).foregroundStyle(NotchDesign.secondary)
        }.padding(.top, 8).padding(.bottom, 8)
    }
    private func agentRow(_ agent: AgentConnection) -> some View {
        HStack(spacing: 8) {
            ProviderGlyph(provider: agent.provider, size: 16)
            Text(agent.name).fontWeight(.medium).lineLimit(1)
            Spacer()
            Circle().fill(agent.state == .online ? Color.green : Color.gray.opacity(0.5)).frame(width: 5, height: 5)
            Text(agent.state.label).foregroundStyle(NotchDesign.secondary)
                .help(L10n.tr("agents.presenceHelp"))
            Text("·").foregroundStyle(NotchDesign.muted)
            Text(agent.activity.label)
                .foregroundStyle(agent.activity == .attention ? NotchDesign.attention :
                    agent.activity == .working ? NotchDesign.work : NotchDesign.secondary)
            if agent.activeTaskCount > 1 {
                Text("\(agent.activeTaskCount)").foregroundStyle(NotchDesign.secondary)
            }
        }.font(.system(size: 11)).padding(.horizontal, 24).frame(height: 32)
    }
    var emptyState: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .center, spacing: 15) {
                if showCompanion { CompanionView(status: .idle, size: 58) }
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.tr("Всё спокойно")).font(.system(size: 18, weight: .semibold))
                    Text(L10n.tr(model.agents.contains { $0.state == .online } ? "empty.ready" : "empty.description")).font(.system(size: 12)).foregroundStyle(NotchDesign.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 9) {
                if !model.agents.contains(where: { $0.state == .online }) {
                    Button { model.openIntegrations?() } label: { Label(L10n.tr("Подключить агента"), systemImage: "plus") }.buttonStyle(NotchActionButtonStyle(prominent: true))
                }
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ToolStatusView: View {
    let tool: ToolActivity
    let count: Int
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: tool.symbol).frame(width: 14).foregroundStyle(NotchDesign.work)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text(tool.action).foregroundStyle(NotchDesign.secondary)
                    identifier
                }.fixedSize()
                identifier
            }
            if count > 1 {
                Text("+\(count - 1)").monospacedDigit().foregroundStyle(NotchDesign.secondary).fixedSize()
            }
        }
        .font(.system(size: 10, weight: .medium)).lineLimit(1)
        .help(tool.explanation)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tool.explanation)
    }

    private var identifier: some View {
        Text(tool.detail).fontDesign(.monospaced).truncationMode(.middle)
            .foregroundStyle(.white.opacity(0.86)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

private struct RoamReplyText: View {
    let text: String
    let fontSize: Double

    var body: some View {
        let content = Text(verbatim: text)
            .font(.system(size: max(10, min(16, fontSize))))
            .foregroundStyle(NotchDesign.secondary)
            .lineSpacing(3).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.id(text)
        }.frame(maxHeight: 148, alignment: .top)
    }
}

struct SessionCard: View {
    let session: AgentSession
    @ObservedObject var model: AppModel
    @AppStorage("appLanguage") var appLanguage = "auto"
    @AppStorage("fontSize") var fontSize = 11.0
    @AppStorage("showProject") var showProject = true
    @AppStorage("showTasks") var showTasks = true
    @AppStorage("showSubagents") var showSubagents = true
    @AppStorage("showActivity") var showActivity = true
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var selected: Bool { model.selectedID == session.id || model.pending[session.id] != nil }
    var needsAgentResponse: Bool {
        [.waiting, .approval].contains(session.status) && session.lastEventID?.hasPrefix("interaction-submitted:") != true
    }
    var content: SessionCardContent {
        SessionCardContent(session: session, displayTitle: model.displayTitle(session),
                           displayMessage: session.lastMessage.map { model.displayMessage(session, $0) }, statusLabel: session.status.label,
                           command: model.store.runningTools[session.id]?.last?.command)
    }
    var body: some View {
        let _ = appLanguage
        let info = content
        let liveTool = showActivity && session.status == .working ? info.toolActivity : nil
        let work = showActivity && session.status == .working ? model.piRoamWork[session.id] : nil
        let providerStyle = ProviderStyle(provider: info.providerID)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                Button { model.activateSession(session) } label: {
                    HStack(alignment: .top, spacing: 9) {
                        ProviderBadge(provider: info.providerID)
                            .overlay(alignment: .bottomTrailing) {
                                Circle().fill(session.status.tint)
                                    .frame(width: 6, height: 6)
                                    .padding(1.5)
                                    .background(.black, in: Circle())
                                    .offset(x: 2.5, y: 2.5)
                                    .accessibilityHidden(true)
                            }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(info.primaryTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.94))
                                .lineLimit(selected ? 3 : 2).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 6) {
                                Text(info.providerName).lineLimit(1)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(NotchDesign.secondary)
                                if showProject, let project = info.projectName, !info.projectIsTitle {
                                    Text("·").foregroundStyle(NotchDesign.muted)
                                    Label(project, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 4)
                                Text(session.updatedAt, style: .relative).font(.system(size: 9)).lineLimit(1).foregroundStyle(NotchDesign.muted)
                            }.font(.system(size: 10)).foregroundStyle(NotchDesign.secondary)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("session.open", info.providerName, info.primaryTitle))
                    .accessibilityIdentifier("open-session-" + session.id)
                    .help(L10n.tr(model.isRemoteSession(session) ? "session.remote" : "session.openApp"))
                Button {
                    model.selectSession(selected ? nil : session.id)
                } label: {
                    Image(systemName: selected ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(NotchDesign.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("%@, %@, %@. Подробнее", info.providerName, info.primaryTitle, session.status.label))
                    .accessibilityIdentifier("session-details-" + session.id)
            }
            HStack(spacing: 6) {
                if let liveTool {
                    ToolStatusView(tool: liveTool, count: model.store.runningTools[session.id]?.count ?? 1)
                } else {
                    ZStack {
                        if session.status == .working { PixelTerminalIndicator(color: session.status.tint).transition(.opacity) }
                        else { Image(systemName: session.status.symbol).font(.system(size: 10, weight: .medium)).transition(.opacity) }
                    }.frame(width: 14, height: 15).animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: session.status)
                    Text(work.map { L10n.tr($0.actionKey) } ?? session.status.label).font(.system(size: 10, weight: .medium))
                        .foregroundStyle(session.status == .working ? NotchDesign.secondary : session.status.tint)
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: session.status)
                    if let work, showSubagents, let child = work.child {
                        Label(child, systemImage: "person.2").font(.system(size: 10)).foregroundStyle(NotchDesign.muted).lineLimit(1)
                    } else if let last = work?.lastTool, let tool = ToolActivity(last) {
                        Text(L10n.tr("tool.last") + " · " + tool.detail)
                            .font(.system(size: 10)).foregroundStyle(NotchDesign.muted).lineLimit(1)
                    } else if showActivity, session.status == .working, let last = model.activity[session.id]?.last,
                       last.turnID == session.turnID, [.toolFinished, .toolFailed].contains(last.kind), let tool = last.tool {
                        Label(tool.detail, systemImage: last.kind == .toolFailed ? "exclamationmark.circle" : "checkmark.circle")
                            .font(.system(size: 10)).foregroundStyle(NotchDesign.muted).lineLimit(1)
                            .help(L10n.tr("tool.last") + " · " + last.label)
                    }
                }
                if info.isMemoryService {
                    Label(L10n.tr("session.serviceMemory"), systemImage: "brain")
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(NotchDesign.accent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.white.opacity(0.07), in: Capsule())
                        .help(L10n.tr("session.serviceMemoryHelp"))
                }
                Spacer()
                if showTasks, !session.tasks.isEmpty {
                    Label("\(session.tasks.filter(\.completed).count)/\(session.tasks.count)", systemImage: "checklist")
                        .font(.system(size: 9)).foregroundStyle(NotchDesign.secondary)
                }
                if showSubagents, !session.subagents.isEmpty { Label("\(session.subagents.count)", systemImage: "person.2").font(.system(size: 9)).foregroundStyle(NotchDesign.secondary) }
                if model.expandedPanelWidth >= 500 {
                    SessionTraits(model: model, session: session, info: info)
                        .layoutPriority(1)
                }
            }.frame(minHeight: 19).foregroundStyle(session.status.tint)
                .contentShape(Rectangle()).onTapGesture { model.activateSession(session) }
            if model.expandedPanelWidth < 500 {
                SessionTraits(model: model, session: session, info: info)
            }
            if let task = work?.task, task != info.primaryTitle, task != info.summary, model.pending[session.id] == nil {
                Label(task, systemImage: "text.bubble")
                    .font(.system(size: max(10, min(16, fontSize)))).foregroundStyle(NotchDesign.secondary)
                    .lineLimit(selected ? 6 : 2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !selected, showActivity, let summary = info.summary, model.pending[session.id] == nil {
                Text(summary).font(.system(size: max(10, min(16, fontSize)))).foregroundStyle(NotchDesign.secondary)
                    .lineSpacing(2).lineLimit(2, reservesSpace: session.status == .working).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture { model.activateSession(session) }
            }
            if model.navigationErrorID == session.id {
                Label(L10n.tr(model.navigationNoticeKey ?? "session.openFailed"), systemImage: "info.circle")
                    .font(.system(size: 10)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !model.interactions(for: session.id).isEmpty {
                let requests = model.interactions(for: session.id)
                if model.attentionCount > 1, let first = requests.first {
                    Button {
                        model.selectAttention(.init(sessionID: session.id, requestID: first.id))
                        model.activeFilter = "Внимание"
                    } label: {
                        Label(L10n.tr("attention.review"), systemImage: "text.bubble")
                    }.buttonStyle(NotchActionButtonStyle())
                } else {
                    ForEach(requests) { request in
                        AgentInteractionView(model: model, request: request, providerName: info.providerName,
                            canOpenAgent: !model.defaults.bool(forKey: "disableClickJump") && !model.isRemoteSession(session) &&
                                SessionDestination.resolve(session) != nil, openAgent: { model.jump(session) })
                    }
                }
            } else if model.pending[session.id] == nil && needsAgentResponse {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.tr(session.status == .approval ? "interaction.approvalInAgent" : "interaction.answerInAgent", info.providerName))
                        .font(.system(size: 11)).foregroundStyle(NotchDesign.secondary).fixedSize(horizontal: false, vertical: true)
                    if !model.defaults.bool(forKey: "disableClickJump"), !model.isRemoteSession(session), SessionDestination.resolve(session) != nil {
                        Button(L10n.tr("interaction.openAgent", info.providerName)) { model.jump(session) }
                            .buttonStyle(NotchActionButtonStyle(prominent: true))
                            .accessibilityIdentifier("respond-in-agent-" + session.id)
                    } else {
                        Text(L10n.tr("interaction.openManually", info.providerName)).font(.system(size: 11))
                            .foregroundStyle(NotchDesign.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if selected {
                SessionUsageButton(usage: model.usage, session: session, presentationVisible: model.expanded, openUsage: { model.openUsage?($0) })
                if showActivity, let message = info.message, model.pending[session.id] == nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.tr(session.status == .completed || session.status == .failed ? "session.lastResult" : "session.latestUpdate"))
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(NotchDesign.muted)
                        if session.provider == "pi-roam" {
                            RoamReplyText(text: message, fontSize: fontSize)
                        } else {
                            Text(message).font(.system(size: max(10, min(16, fontSize)))).foregroundStyle(NotchDesign.secondary)
                                .lineSpacing(3).lineLimit(5).textSelection(.enabled)
                        }
                    }.padding(.top, 2)
                }
                if showActivity && !needsAgentResponse && model.canBrowseSessionRequests(sessionID: session.id) {
                    SessionRequestList(history: model.history, sessionKey: HistoryStore.sessionKey(session),
                        visible: model.expanded && model.tab == .sessions, fontSize: fontSize,
                        fallbackPrompt: info.taskPrompt,
                        currentTurnID: session.status == .working ? session.turnID : nil, openRecord: { id in
                            model.activeFilter = "history.title"
                            model.history.open(id)
                        })
                } else if let prompt = info.taskPrompt {
                    SessionFallbackPrompt(prompt: prompt, fontSize: fontSize)
                }
                if showTasks, !session.tasks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(session.tasks.prefix(12), id: \.id) { task in Label(task.title, systemImage: task.completed ? "checkmark.circle.fill" : "circle").font(.system(size: 10)).foregroundStyle(task.completed ? session.status.tint : .white.opacity(0.5)).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                    }.padding(.top, 2)
                }
                if showSubagents, !session.subagents.isEmpty {
                    ForEach(session.subagents.prefix(12), id: \.id) { child in
                        let reply = showActivity ? model.piRoamChildReplies[session.id]?[child.id] : nil
                        let label = HStack {
                            if reply == nil { Image(systemName: "arrow.turn.down.right") }
                            Text(child.name).lineLimit(2)
                            Spacer()
                            Text(child.status.label).foregroundStyle(child.status.tint).lineLimit(1)
                        }.font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                        if let text = reply {
                            DisclosureGroup {
                                RoamReplyText(text: text, fontSize: fontSize).padding(.vertical, 4)
                            } label: { label }.tint(NotchDesign.secondary)
                        } else { label }
                    }
                }
                if showActivity, let history = model.activity[session.id], history.count > 1 {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(L10n.tr("session.activity.title")).font(.system(size: 10, weight: .medium)).foregroundStyle(NotchDesign.muted)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(history.reversed()) { item in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(item.timestamp, style: .time).foregroundStyle(NotchDesign.muted).frame(width: 58, alignment: .leading)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.label).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                                            if let message = item.message, !item.repeats(info.message) {
                                                Text(message).foregroundStyle(NotchDesign.secondary).lineLimit(3)
                                            }
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                    }.font(.system(size: 10, design: .monospaced))
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 120)
                    }.padding(10).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                }
                if showProject, let path = session.projectPath {
                    Label(path, systemImage: "folder").font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(NotchDesign.muted).lineLimit(1).truncationMode(.middle).help(path)
                }
                if let usage = session.usage {
                    if let used = usage.usedPercent {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text(L10n.tr("Использовано")); Spacer(); Text("\(Int(used))%") }.font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                            ProgressView(value: min(100, max(0, used)), total: 100).tint(used > 85 ? .orange : providerStyle.color)
                        }
                    }
                }
                if model.pending[session.id] == nil {
                    HStack {
                        Button { model.jump(session) } label: { Label(session.status == .approval || session.status == .waiting ? L10n.tr("Ответить в агенте") : L10n.tr("Открыть"), systemImage: "arrow.up.forward") }.buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(session.status == .approval || session.status == .waiting ? session.status.tint : providerStyle.color)
                            .disabled(model.defaults.bool(forKey: "disableClickJump"))
                        Spacer()
                        Button { model.dismiss(session.id) } label: { Image(systemName: "xmark").font(.system(size: 10)) }.buttonStyle(.plain).foregroundStyle(NotchDesign.muted).help(L10n.tr("Убрать сессию")).accessibilityLabel(L10n.tr("Убрать сессию %@", session.title))
                    }.padding(.top, 2)
                }
            }
        }
        .padding(13)
        .background(selected ? NotchDesign.surface : NotchDesign.card,
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

/// Live Usage updates only invalidate this visible detail, not the island and
/// every Agent/Session card. History and Usage settings already observe Usage directly.
private struct SessionUsageButton: View {
    @ObservedObject var usage: UsageController
    @AppStorage("appLanguage") var appLanguage = "auto"
    let session: AgentSession
    let presentationVisible: Bool
    let openUsage: (String) -> Void

    var body: some View {
        let _ = appLanguage
        let key = UsageSession.key(provider: session.provider, connection: session.connectionID, session: session.id)
        let tokenRow = usage.task(session: key, turn: session.turnID)
        let sessionRow = usage.session(session)
        HStack(spacing: 8) {
            if let tokenRow {
                link("task.tokens", id: tokenRow.id, icon: "chart.bar", counts: usage.taskTotals[tokenRow.id], partial: tokenRow.partial)
                    .accessibilityIdentifier("session-usage-" + session.id)
            }
            link("tokens.session", id: key, icon: "bubble.left", counts: usage.sessionTotals[key], partial: sessionRow?.partial == true)
                .accessibilityIdentifier("session-total-" + session.id)
        }.usagePresentation(usage, active: presentationVisible, includeRoam: session.provider == "pi-roam")
    }

    private func link(_ title: String, id: String, icon: String, counts: TokenCounts?, partial: Bool) -> some View {
        Button { openUsage(id) } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(L10n.tr(title)).lineLimit(2)
                Spacer(minLength: 0)
                Text(counts.map { TokenFormat.compact($0.total) } ?? "—").monospacedDigit().layoutPriority(1)
                    .foregroundStyle(.white)
                if partial { Image(systemName: "info.circle").help(L10n.tr("tokens.partial")) }
                Image(systemName: "chevron.right").font(.system(size: 8))
            }.font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
                .padding(9).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }
}
