import SwiftUI
import Charts
import SINotchCore

struct TaskUsageList: View {
    @ObservedObject var usage: UsageController
    @ObservedObject var history: HistoryController
    @State private var search = ""
    @State private var provider = "all"
    private enum Order { case recent, tokens, cost }
    @State private var order = Order.recent
    @State private var days = 0
    @State private var selected = Set<String>()
    @State private var selecting = false
    @State private var limit = 30
    var body: some View {
        let cutoff = days == 0 ? Date.distantPast : Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
        let names = TaskUsageNames(sessions: usage.sessions, history: history.records)
        let matches = usage.tasks.filter { task in
            (provider == "all" || task.provider == provider) && task.updatedAt >= cutoff &&
            (search.isEmpty || names.label(for: task).matches(search))
        }
        let totals = usage.taskTotals
        let costs = usage.costs.tasks
        let rows: [UsageTask]
        switch order {
        case .recent: rows = matches
        case .tokens: rows = matches.sorted { (totals[$0.id]?.total ?? -1) > (totals[$1.id]?.total ?? -1) }
        case .cost: rows = matches.sorted { (costs[$0.id]?.total ?? -1) > (costs[$1.id]?.total ?? -1) }
        }
        let visible = rows.compactMap { totals[$0.id] }
        let summary = visible.isEmpty ? nil : visible.reduce(TokenCounts.zero) { $0.adding($1) }
        return VStack(alignment: .leading, spacing: 14) {
            TokenBreakdown(counts: summary, title: "task.selectionTotal", note: "task.totalHelp",
                           cost: APICost.sum(rows.compactMap { costs[$0.id] }))
            UsageNotices(usage: usage, partial: visible.count != rows.count || rows.contains(where: \.partial))
            HStack(spacing: 8) {
                UsageSearchField(placeholder: L10n.tr("task.search"), text: $search)
                UsageFilter(title: L10n.tr("tokens.provider"), value: $provider,
                    choices: [("all", L10n.tr("Все"))] + Set(usage.tasks.map(\.provider)).sorted().map { ($0, SessionCardContent.providerName($0)) })
                UsageFilter(title: L10n.tr("task.period"), value: $days,
                    choices: [(0, L10n.tr("task.allTime")), (7, L10n.tr("task.week")), (30, L10n.tr("task.month"))])
            }
            HStack {
                NotchSegments(title: L10n.tr("price.sort"), selection: $order, choices: [
                    (.recent, L10n.tr("price.recent")), (.tokens, L10n.tr("tokens.title")), (.cost, "USD")
                ]).frame(maxWidth: 282)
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
                    let name = names.label(for: task)
                    HStack {
                        if selecting, !task.unassigned, !task.id.hasPrefix("group:") {
                            Toggle("", isOn: Binding(get: { selected.contains(task.id) }, set: { if $0 { selected.insert(task.id) } else { selected.remove(task.id) } }))
                                .labelsHidden().toggleStyle(.checkbox).accessibilityLabel(name.step ?? name.title)
                        }
                        Button { usage.selectedID = task.id } label: {
                            HStack(spacing: 10) {
                                ProviderGlyph(provider: task.provider, size: 18)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(name.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                                    if let step = name.step {
                                        Label(step, systemImage: "arrow.turn.down.right").font(.callout).lineLimit(1)
                                            .foregroundStyle(SettingsPalette.secondary)
                                    }
                                    HStack(spacing: 6) {
                                        if let project = name.project { Text(project).lineLimit(1); Text("·") }
                                        Text(task.startedAt, format: .dateTime.day().month().hour().minute()).fixedSize()
                                    }.font(.caption).foregroundStyle(SettingsPalette.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                VStack(alignment: .trailing, spacing: 3) {
                                    TokenAmount(counts: totals[task.id], partial: task.partial)
                                    Text(costs[task.id]?.label(for: totals[task.id]) ?? "—")
                                        .font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(SettingsPalette.secondary)
                            }.padding(12).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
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

struct TaskUsageNames {
    struct Name {
        let title: String
        var step: String?
        var path: String?
        var project: String? { path.map { URL(fileURLWithPath: $0).lastPathComponent } }
        func matches(_ query: String) -> Bool {
            [title, step, path].contains { $0?.localizedCaseInsensitiveContains(query) == true }
        }
    }
    private let sessions: [String: UsageSession]
    private var first: [String: HistorySummary] = [:]
    private var steps: [String: HistorySummary] = [:]

    init(sessions: [UsageSession], history: [HistorySummary]) {
        self.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        // History is normally newest first. A follow-up belongs to one turn only.
        for record in history where !record.title.isEmpty && record.title != record.provider {
            let key = record.sessionKey
            if !record.memoryService, record.startedAt < (first[key]?.startedAt ?? .distantFuture) {
                first[key] = record
            }
            if let turn = record.turnID {
                steps[UsageTask.key(session: key, turn: turn)] = record
            }
        }
    }

    func label(for task: UsageTask) -> Name {
        guard !task.unassigned, !task.id.hasPrefix("group:"), let key = task.sessionKey else {
            return Name(title: L10n.tr(task.unassigned ? "task.unassigned" : "task.group") + " · " + SessionCardContent.providerName(task.provider))
        }
        if let record = steps[task.id], record.memoryService { return Name(title: record.historyTitle) }
        let session = sessions[key]
        let indexed = session.flatMap { row -> String? in
            let name = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty || name == String(row.sessionID.prefix(12)) || name == row.provider ? nil : name
        }
        let step = steps[task.id]?.historyTitle ?? task.title
        let title = indexed ?? first[key]?.historyTitle ?? step ?? (L10n.tr("task.default") + " · " + SessionCardContent.providerName(task.provider))
        return Name(title: title, step: step == title ? nil : step, path: session?.project ?? first[key]?.project)
    }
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
        let name = TaskUsageNames(sessions: usage.sessions, history: history.records).label(for: task)
        VStack(alignment: .leading, spacing: 12) {
            Button { usage.selectedID = nil } label: { Label(L10n.tr("task.all"), systemImage: "chevron.left") }.buttonStyle(.plain)
            Text(name.title).font(.title3.weight(.semibold)).textSelection(.enabled)
            if let step = name.step {
                Label(step, systemImage: "arrow.turn.down.right").font(.callout).foregroundStyle(SettingsPalette.secondary)
                    .textSelection(.enabled)
            }
            HStack {
                if let project = name.project { Label(project, systemImage: "folder").lineLimit(1) }
                Text(task.startedAt, format: .dateTime.day().month().year().hour().minute())
                if let status = task.displayStatus(history: history.records) {
                    Label(status.historyLabel, systemImage: status.historySymbol)
                }
            }.font(.caption).foregroundStyle(SettingsPalette.secondary)
            TokenBreakdown(counts: counts, title: "task.includingChildren", note: "task.totalHelp", cost: usage.costs.tasks[task.id])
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
                        TokenBreakdown(counts: item.counts, cost: usage.costs.estimate(item)).padding(.vertical, 8)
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
            NotchSegments(title: L10n.tr("task.breakdown"), selection: $byModel,
                          choices: [(false, L10n.tr("task.byAgents")), (true, L10n.tr("task.byModels"))])
            ForEach(totals, id: \.0) { key, count in
                let name = byModel ? key : key == task.sessionKey ? L10n.tr("task.mainAgent") : usage.sessions.first(where: { $0.id == key })?.title ?? L10n.tr("usage.unknown")
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(name).lineLimit(2)
                        Spacer()
                        Text(TokenFormat.exact(count)).monospacedDigit()
                        let cost = APICost.sum((groups[key] ?? []).lazy.map(usage.costs.estimate))
                        Text(cost.label(tokens: count)).monospacedDigit()
                    }
                    ProgressView(value: Double(count), total: Double(max(1, total))).tint(.mint).accessibilityHidden(true)
                }.font(.caption)
            }
        }.padding(16).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 16))
    }
}
