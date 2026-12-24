import SwiftUI
import Charts
import SINotchCore

struct TaskUsageList: View {
    @ObservedObject var usage: UsageController
    @ObservedObject var history: HistoryController
    @State private var search = ""
    @State private var provider = "all"
    @State private var sortByCost = false
    @State private var days = 0
    @State private var selected = Set<String>()
    @State private var selecting = false
    @State private var limit = 30
    var body: some View {
        let cutoff = days == 0 ? Date.distantPast : Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
        let names = Dictionary(grouping: history.records, by: \.sessionKey)
        let matches = usage.tasks.filter { task in
            (provider == "all" || task.provider == provider) && task.updatedAt >= cutoff &&
            (search.isEmpty || taskName(task, history: task.sessionKey.flatMap { names[$0] } ?? []).localizedCaseInsensitiveContains(search))
        }
        let totals = usage.taskTotals
        let rows = sortByCost ? matches.sorted { (totals[$0.id]?.total ?? -1) > (totals[$1.id]?.total ?? -1) } : matches
        let visible = rows.compactMap { totals[$0.id] }
        let summary = visible.isEmpty ? nil : visible.reduce(TokenCounts.zero) { $0.adding($1) }
        return VStack(alignment: .leading, spacing: 14) {
            TokenBreakdown(counts: summary, title: "task.selectionTotal", note: "task.totalHelp")
            UsageNotices(usage: usage, partial: visible.count != rows.count || rows.contains(where: \.partial))
            HStack(spacing: 8) {
                TextField(L10n.tr("task.search"), text: $search).textFieldStyle(.roundedBorder)
                Picker(L10n.tr("tokens.provider"), selection: $provider) {
                    Text(L10n.tr("Все")).tag("all")
                    ForEach(Set(usage.tasks.map(\.provider)).sorted(), id: \.self) { Text(SessionCardContent.providerName($0)).tag($0) }
                }.frame(maxWidth: 108)
                Picker(L10n.tr("task.period"), selection: $days) {
                    Text(L10n.tr("task.allTime")).tag(0)
                    Text(L10n.tr("task.week")).tag(7)
                    Text(L10n.tr("task.month")).tag(30)
                }.frame(maxWidth: 162)
            }.labelsHidden()
            HStack {
                Toggle(isOn: $sortByCost) { Label(L10n.tr("task.sortTokens"), systemImage: "arrow.down") }
                    .toggleStyle(.button).buttonStyle(.borderless).foregroundStyle(sortByCost ? Color.mint : SettingsPalette.secondary)
                Spacer()
                Button(L10n.tr(selecting ? "task.cancelSelection" : "task.select")) { selecting.toggle(); selected = [] }
                    .buttonStyle(NotchActionButtonStyle())
                if selecting {
                    Button(L10n.tr("task.merge")) { usage.mergeTasks(Array(selected)); selected = []; selecting = false }
                        .buttonStyle(NotchActionButtonStyle(prominent: true)).disabled(selected.count < 2)
                }
            }.font(.caption)
            if rows.isEmpty { Text(L10n.tr("task.empty")).foregroundStyle(SettingsPalette.secondary).padding(.vertical, 20) }
            LazyVStack(spacing: 6) {
                ForEach(Array(rows.prefix(limit))) { task in
                    let name = taskName(task, history: task.sessionKey.flatMap { names[$0] } ?? [])
                    HStack {
                        if selecting, !task.unassigned, !task.id.hasPrefix("group:") {
                            Toggle("", isOn: Binding(get: { selected.contains(task.id) }, set: { if $0 { selected.insert(task.id) } else { selected.remove(task.id) } }))
                                .labelsHidden().toggleStyle(.checkbox).accessibilityLabel(name)
                        }
                        Button { usage.selectedID = task.id } label: {
                            HStack(spacing: 10) {
                                ProviderGlyph(provider: task.provider, size: 18)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                                    Text(task.startedAt, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(SettingsPalette.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                TokenAmount(counts: totals[task.id], partial: task.partial)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(SettingsPalette.secondary)
                            }.padding(12).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if rows.count > limit { Button(L10n.tr("history.more")) { limit += 50 } }
            }
            Text(L10n.tr("task.definition")).font(.caption).foregroundStyle(SettingsPalette.secondary)
        }
        .onChange(of: search) { limit = 30 }
        .onChange(of: provider) { limit = 30 }
        .onChange(of: days) { limit = 30 }
    }
}

func taskName(_ task: UsageTask, history: [HistorySummary]) -> String {
    if task.unassigned { return L10n.tr("task.unassigned") + " · " + SessionCardContent.providerName(task.provider) }
    if let record = history.first(where: { r in r.sessionKey == task.sessionKey && r.turnID.map { task.memberIDs.contains(UsageTask.key(session: r.sessionKey, turn: $0)) } == true }) { return record.historyTitle }
    return task.title ?? (L10n.tr(task.id.hasPrefix("group:") ? "task.group" : "task.default") + " · " + SessionCardContent.providerName(task.provider))
}

struct TaskUsageDetail: View {
    let task: UsageTask
    @ObservedObject var usage: UsageController
    @ObservedObject var history: HistoryController
    @State private var selectedIndex: Int?
    @State private var byModel = false
    @State private var showRequests = false
    private var requests: [TaskUsageItem] { task.items.filter(\.isRequest).sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date } }
    private func buckets(_ items: [TaskUsageItem]) -> [[TaskUsageItem]] {
        let size = max(1, Int(ceil(Double(items.count) / 60)))
        return stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }
    var body: some View {
        let requests = self.requests
        let counts = usage.taskTotals[task.id] ?? task.counts
        VStack(alignment: .leading, spacing: 12) {
            Button { usage.selectedID = nil } label: { Label(L10n.tr("task.all"), systemImage: "chevron.left") }.buttonStyle(.plain)
            Text(taskName(task, history: history.records)).font(.title3.weight(.semibold)).textSelection(.enabled)
            HStack {
                Text(task.startedAt, format: .dateTime.day().month().year().hour().minute())
                if let status = task.displayStatus(history: history.records) {
                    Label(status.historyLabel, systemImage: status.historySymbol)
                }
            }.font(.caption).foregroundStyle(SettingsPalette.secondary)
            TokenBreakdown(counts: counts, title: "task.includingChildren", note: "task.totalHelp")
            UsageActivityView(usage: usage, scope: ActivityScope(task: task)).id(task.id)
            if task.partial { Label(L10n.tr("tokens.partial"), systemImage: "info.circle").font(.caption).foregroundStyle(.orange) }
            if let session = task.sessionKey {
                Button { usage.selectedID = session } label: {
                    HStack {
                        Label(L10n.tr("tokens.session"), systemImage: "bubble.left")
                        Spacer()
                        TokenAmount(counts: usage.sessionTotals[session], partial: false)
                        Image(systemName: "chevron.right").font(.caption)
                    }.contentShape(Rectangle()).padding(.horizontal, 5)
                }.buttonStyle(.plain).foregroundStyle(SettingsPalette.secondary).font(.callout)
            }
            if requests.count > 1 { timeline(requests) }
            participants(total: counts?.total ?? 0)
            if !requests.isEmpty { requestList(requests) }
            if task.id.hasPrefix("group:") {
                Button(L10n.tr("task.ungroup")) { usage.ungroup(task.id); usage.selectedID = nil }
                    .buttonStyle(NotchActionButtonStyle())
            }
        }
    }
    private func requestList(_ requests: [TaskUsageItem]) -> some View {
        DisclosureGroup(L10n.tr("task.requests"), isExpanded: $showRequests) {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(requests) { item in
                    DisclosureGroup {
                        TokenBreakdown(counts: item.counts).padding(.vertical, 8)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.model ?? L10n.tr("usage.unknown"))
                                Text(item.date, format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(SettingsPalette.secondary)
                                if item.kind == "auxiliary" { Text(L10n.tr("task.auxiliary")).font(.caption) }
                            }
                            Spacer()
                            Text(TokenFormat.exact(item.counts.total)).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
            }.padding(.top, 8)
        }
    }
    private func timeline(_ requests: [TaskUsageItem]) -> some View {
        let values = buckets(requests)
        let selection = min(max(0, selectedIndex ?? (values.count - 1)), values.count - 1)
        let chosen = values[selection]
        return VStack(alignment: .leading, spacing: 10) {
            Text(L10n.tr("task.timeline")).font(.headline)
            Chart(Array(values.enumerated()), id: \.offset) { index, items in
                BarMark(x: .value(L10n.tr("task.request"), index), y: .value(L10n.tr("tokens.title"), items.reduce(0) { TokenCounts.add($0, $1.counts.total) }), width: .fixed(max(2, min(32, 220 / CGFloat(values.count)))))
                    .cornerRadius(3)
                    .foregroundStyle(index == selection ? Color.mint : Color.mint.opacity(0.45))
            }.chartXScale(domain: -1...values.count)
                .chartXSelection(value: $selectedIndex).chartXAxis(.hidden).frame(height: 108)
            HStack {
                Button { selectedIndex = max(0, selection - 1) } label: { Image(systemName: "chevron.left") }.disabled(selection == 0).accessibilityLabel(L10n.tr("task.previousRequest"))
                Text(chosen[0].date, format: .dateTime.hour().minute().second())
                Spacer()
                Text(TokenFormat.exact(chosen.reduce(0) { TokenCounts.add($0, $1.counts.total) })).monospacedDigit()
                Button { selectedIndex = min(values.count - 1, selection + 1) } label: { Image(systemName: "chevron.right") }.disabled(selection == values.count - 1).accessibilityLabel(L10n.tr("task.nextRequest"))
            }.font(.callout).buttonStyle(.borderless)
            Text(L10n.tr(values.count < requests.count ? "task.groupedRequests" : "task.chartHelp"))
                .font(.caption).foregroundStyle(SettingsPalette.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(16).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 16))
    }
    private func participants(total: Int) -> some View {
        let groups = Dictionary(grouping: task.items) { byModel ? ($0.model ?? L10n.tr("usage.unknown")) : $0.sessionKey }
        let totals = groups.map { ($0.key, $0.value.reduce(TokenCounts.zero) { $0.adding($1.counts) }.total) }.sorted { $0.1 > $1.1 }
        return VStack(spacing: 12) {
            Picker(L10n.tr("task.breakdown"), selection: $byModel) {
                Text(L10n.tr("task.byAgents")).tag(false); Text(L10n.tr("task.byModels")).tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            ForEach(totals, id: \.0) { key, count in
                let name = byModel ? key : key == task.sessionKey ? L10n.tr("task.mainAgent") : usage.sessions.first(where: { $0.id == key })?.title ?? L10n.tr("usage.unknown")
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text(name).lineLimit(2); Spacer(); Text(TokenFormat.exact(count)).monospacedDigit() }
                    ProgressView(value: Double(count), total: Double(max(1, total))).tint(.mint).accessibilityHidden(true)
                }.font(.caption)
            }
        }.padding(16).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 16))
    }
}
