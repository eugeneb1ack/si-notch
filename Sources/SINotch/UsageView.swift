import SwiftUI
import SINotchCore

struct UsageView: View {
    @ObservedObject var usage: UsageController
    @ObservedObject var quota: CodexQuotaController
    @ObservedObject var history: HistoryController
    private enum Section { case tasks, sessions, limits }
    @State private var section = Section.tasks
    private var selection: Binding<Section> {
        Binding(get: { section }, set: {
            if $0 != section { usage.selectedID = nil; section = $0 }
        })
    }
    private func followSelection() {
        guard let id = usage.selectedID, usage.projectionReady else { return }
        section = usage.tasks.contains(where: { $0.id == id }) ? .tasks : .sessions
    }
    @State private var provider = "all"
    @State private var search = ""
    @State private var visibleCount = 30
    private var rows: [UsageSession] {
        usage.sessions.filter { (provider == "all" || $0.provider == provider) &&
            (search.isEmpty || "\($0.title) \($0.project ?? "") \($0.connectionName ?? "") \($0.sessionID)".localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Picker(L10n.tr("settings.usage"), selection: selection) {
                Text(L10n.tr("task.title")).tag(Section.tasks)
                Text(L10n.tr("tokens.sessions")).tag(Section.sessions)
                Text(L10n.tr("usage.title")).tag(Section.limits)
            }.pickerStyle(.segmented).labelsHidden()
            if section == .limits { CodexUsageView(controller: quota) }
            else if !usage.projectionReady {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 18)
                    .accessibilityLabel(L10n.tr("tokens.catchingUp"))
            }
            else if let id = usage.selectedID, let task = usage.tasks.first(where: { $0.id == id }) {
                TaskUsageDetail(task: task, usage: usage, history: history)
            } else if let id = usage.selectedID, let selected = usage.sessions.first(where: { $0.id == id }) {
                detail(selected)
            } else if usage.selectedID != nil {
                Button(L10n.tr("tokens.allSessions")) { usage.selectedID = nil }.buttonStyle(.plain)
                Label(L10n.tr("tokens.missingSession"), systemImage: "info.circle")
                    .font(.system(size: 12)).foregroundStyle(SettingsPalette.secondary)
            } else {
                if section == .sessions { overview } else { TaskUsageList(usage: usage, history: history) }
            }
        }
        .usagePresentation(usage, active: section != .limits)
        .onAppear { followSelection(); quota.refreshIfNeeded(); usage.refresh() }
        .onChange(of: usage.selectedID) { _, id in
            if id != nil { section = .sessions; followSelection() }
        }
        .onChange(of: usage.projectionReady) { _, _ in followSelection() }
    }
    private var overview: some View {
        let rows = self.rows
        let providers = Array(Set(usage.sessions.map(\.provider))).sorted()
        let totals = Dictionary(grouping: rows, by: \.provider)
        return VStack(alignment: .leading, spacing: 14) {
            TokenBreakdown(counts: usage.total(rows), title: "tokens.recorded", note: "tokens.scope")
            UsageNotices(usage: usage, partial: rows.contains { $0.partial || usage.sessionTotals[$0.id] == nil })
            HStack {
                TextField(L10n.tr("tokens.search"), text: $search).textFieldStyle(.roundedBorder)
                Picker(L10n.tr("tokens.provider"), selection: $provider) {
                    Text(L10n.tr("Все")).tag("all")
                    ForEach(providers, id: \.self) { Text(SessionCardContent.providerName($0)).tag($0) }
                }.labelsHidden().frame(width: 120)
                Button { usage.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(NotchActionButtonStyle()).help(L10n.tr("usage.refresh"))
                    .accessibilityLabel(L10n.tr("usage.refresh"))
            }
            if totals.count > 1 {
                DisclosureGroup(L10n.tr("task.byAgents")) {
                    ForEach(totals.keys.sorted(), id: \.self) { name in
                        HStack {
                            ProviderGlyph(provider: name)
                            Text(SessionCardContent.providerName(name))
                            Spacer()
                            Text(usage.total(totals[name] ?? []).map { TokenFormat.exact($0.total) } ?? "—").monospacedDigit()
                        }.padding(.top, 5)
                    }
                }.font(.callout)
            }
            if rows.isEmpty {
                Label(L10n.tr("tokens.empty"), systemImage: "chart.bar.xaxis")
                    .font(.system(size: 12)).foregroundStyle(SettingsPalette.secondary).padding(.vertical, 20)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(Array(rows.prefix(visibleCount))) { row in
                        Button { usage.selectedID = row.id } label: { sessionRow(row) }.buttonStyle(.plain)
                    }
                    if rows.count > visibleCount { Button(L10n.tr("history.more")) { visibleCount += 50 }.buttonStyle(NotchActionButtonStyle()) }
                }
            }
            Text(L10n.tr("tokens.hermesHelp")).font(.system(size: 10)).foregroundStyle(SettingsPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: search) { visibleCount = 30 }
        .onChange(of: provider) { visibleCount = 30 }
    }
    private func sessionRow(_ row: UsageSession) -> some View {
        HStack(spacing: 10) {
            if row.parentID != nil { Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary) }
            ProviderGlyph(provider: row.provider, size: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text([SessionCardContent.providerName(row.provider), row.connectionName,
                      row.project.map { URL(fileURLWithPath: $0).lastPathComponent }, row.model]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10)).foregroundStyle(SettingsPalette.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                TokenAmount(counts: usage.sessionTotals[row.id], partial: row.partial)
                Text(row.updatedAt, format: .dateTime.day().month().hour().minute()).font(.system(size: 9)).foregroundStyle(SettingsPalette.secondary)
            }
            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(SettingsPalette.secondary)
        }.padding(11).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
    }
    private func detail(_ row: UsageSession) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { usage.selectedID = nil } label: { Label(L10n.tr("tokens.allSessions"), systemImage: "chevron.left") }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(SettingsPalette.secondary)
            Text(row.title).font(.system(size: 18, weight: .semibold)).textSelection(.enabled)
            Text([SessionCardContent.providerName(row.provider), row.connectionName, row.model].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11)).foregroundStyle(SettingsPalette.secondary)
            if let parent = row.parentID, let parentRow = usage.sessions.first(where: { $0.id == parent }) {
                Button { usage.selectedID = parent } label: { Label(parentRow.title, systemImage: "arrow.turn.up.left") }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(NotchDesign.accent)
            }
            TokenBreakdown(counts: usage.sessionTotals[row.id], title: "tokens.session", note: "tokens.ownHelp")
            UsageActivityView(usage: usage, scope: ActivityScope(session: row.id)).id(row.id)
            if row.partial { Label(L10n.tr("tokens.partial"), systemImage: "info.circle").font(.system(size: 11)).foregroundStyle(.orange) }
            let family = usage.family(row.id)
            let children = family.filter { $0.id != row.id }
            if !children.isEmpty {
                GroupBox(L10n.tr("tokens.withChildren")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(usage.total(family).map { TokenFormat.exact($0.total) } ?? "—").font(.system(size: 24, weight: .semibold)).monospacedDigit()
                        if family.contains(where: { usage.sessionTotals[$0.id] == nil || $0.partial }) {
                            Text(L10n.tr("tokens.partial")).font(.system(size: 11)).foregroundStyle(.orange)
                        }
                        Text(L10n.tr("tokens.childrenHelp")).font(.system(size: 10)).foregroundStyle(SettingsPalette.secondary)
                        ForEach(children) { child in
                            Button { usage.selectedID = child.id } label: { sessionRow(child) }.buttonStyle(.plain)
                        }
                    }.padding(10)
                }
            }
            Text(row.updatedAt, format: .dateTime.day().month().year().hour().minute())
                .font(.system(size: 10)).foregroundStyle(SettingsPalette.secondary)
        }
    }
}

struct UsageNotices: View {
    @ObservedObject var usage: UsageController
    let partial: Bool
    var body: some View {
        Group {
            if usage.catchingUp { Label(L10n.tr("tokens.catchingUp"), systemImage: "clock").foregroundStyle(.secondary) }
            if partial { Label(L10n.tr("tokens.partial"), systemImage: "info.circle").foregroundStyle(.orange) }
            if usage.error { Label(L10n.tr("tokens.error"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }.font(.caption).fixedSize(horizontal: false, vertical: true)
    }
}

struct TokenAmount: View {
    let counts: TokenCounts?
    let partial: Bool
    var body: some View {
        HStack(spacing: 5) {
            if partial { Image(systemName: "info.circle").foregroundStyle(.orange).help(L10n.tr("tokens.partial")) }
            Text(counts.map { TokenFormat.compact($0.total) } ?? "—")
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
                .help(counts.map { TokenFormat.exact($0.total) } ?? L10n.tr("task.notReported"))
        }
    }
}

enum TokenFormat {
    static func exact(_ value: Int) -> String { value.formatted(.number.locale(Locale(identifier: L10n.language))) }
    static func compact(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...4)).locale(Locale(identifier: L10n.language)))
    }
}

/// Projection consumers have independent identities because Settings can open
/// while an existing detail still animates out. The worker stays active.
private struct UsagePresentationDemandModifier: ViewModifier {
    let usage: UsageController
    let active: Bool
    @State private var client = UUID()
    @State private var presented = false

    func body(content: Content) -> some View {
        content
            .onAppear { presented = true; usage.setPresentationVisible(active, client: client) }
            .onChange(of: active) { _, value in
                if presented { usage.setPresentationVisible(value, client: client) }
            }
            .onDisappear { presented = false; usage.setPresentationVisible(false, client: client) }
    }
}

extension View {
    func usagePresentation(_ usage: UsageController, active: Bool = true) -> some View {
        modifier(UsagePresentationDemandModifier(usage: usage, active: active))
    }
}
