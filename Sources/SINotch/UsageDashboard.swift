import SwiftUI

struct UsageDashboard: View {
    @ObservedObject var usage: UsageController
    var openProject: (UsageProject) -> Void
    @State private var showingCost = true
    @State private var selection: Date?
    @State private var hover: Date?
    @State private var projectLimit = 10
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { scheme == .dark ? NotchPalette.work : Color(red: 0, green: 0.44, blue: 0.33) }

    var body: some View {
        let trend = usage.costs.trend
        let today = trend.days[29]
        let selected = trend.days.first { $0.id == (hover ?? selection) } ?? today
        let projects = trend.projects.keys.sorted {
            let a = trend.projects[$0]!, b = trend.projects[$1]!
            if showingCost && a.cost.total != b.cost.total { return a.cost.total > b.cost.total }
            return a.tokens == b.tokens ? $0.path < $1.path : a.tokens > b.tokens
        }
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    summary("price.today", today.amount)
                    summary("price.month", trend.month)
                    NotchSegments(title: L10n.tr("price.daily"), selection: $showingCost,
                                  choices: [(false, L10n.tr("tokens.title")), (true, "USD")])
                        .frame(width: 150)
                }
                histogram(trend.days, selected: selected.id)
                HStack {
                    Text(selected.id, format: .dateTime.day().month(.wide))
                        .font(.callout.weight(.semibold))
                    Spacer()
                    amount(selected.amount)
                }
                if !selected.models.isEmpty {
                    DisclosureGroup(L10n.tr("price.models")) {
                        ForEach(selected.models.keys.sorted(), id: \.self) { model in
                            HStack {
                                Text(model.isEmpty ? L10n.tr("usage.unknown") : model).lineLimit(1)
                                Spacer()
                                if let data = selected.models[model] { amount(data) }
                            }.padding(.top, 5)
                        }
                    }.font(.callout)
                }
                Text(L10n.tr("price.note")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            UsageNotices(usage: usage, partial: false)
            if !projects.isEmpty {
                Text(L10n.tr("price.projects")).font(.headline)
                LazyVStack(spacing: 6) {
                    ForEach(Array(projects.prefix(projectLimit)), id: \.self) { project in
                        if let data = trend.projects[project] {
                            Button { openProject(project) } label: {
                                HStack(spacing: 11) {
                                    Image(systemName: project.connection == nil ? "folder.fill" : "network")
                                        .foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(URL(fileURLWithPath: project.path).lastPathComponent).font(.body.weight(.medium))
                                        Text(project.path).font(.caption).foregroundStyle(.secondary)
                                            .truncationMode(.middle)
                                    }
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                    amount(data)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(12).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 14))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    if projects.count > projectLimit {
                        Button(L10n.tr("history.more")) { projectLimit += 20 }
                    }
                }
            }
        }
    }

    private func summary(_ title: String, _ data: UsageTrend.Amount) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.tr(title)).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Text(data.tokens > 0 ? data.cost.label(tokens: data.tokens) : "—")
                .font(.system(size: 23, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.64).textSelection(.enabled)
            Text(data.tokens > 0 ? TokenFormat.compact(data.tokens) + " · " + L10n.tr("tokens.title") : L10n.tr("price.empty"))
                .font(.caption).foregroundStyle(.secondary)
        }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func amount(_ data: UsageTrend.Amount) -> some View {
        if data.tokens > 0 {
            HStack(spacing: 12) {
                Text(TokenFormat.compact(data.tokens)).foregroundStyle(showingCost ? Color.secondary : .primary)
                    .help(TokenFormat.exact(data.tokens))
                Text(data.cost.label(tokens: data.tokens)).foregroundStyle(showingCost ? Color.primary : .secondary)
            }.font(.callout.weight(.medium)).monospacedDigit().fixedSize()
        } else { Text(L10n.tr("price.empty")).font(.callout).foregroundStyle(.secondary) }
    }

    private func histogram(_ days: [UsageTrend.Day], selected: Date) -> some View {
        let values = days.map { showingCost ? $0.amount.cost.total : Double($0.amount.tokens) }
        let peak = max(values.max() ?? 0, 0.000001)
        return VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(days.indices, id: \.self) { i in
                    let day = days[i]
                    Button { selection = day.id } label: {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(values[i] == 0 ? Color.secondary.opacity(0.22) : accent.opacity(day.id == selected ? 1 : 0.56))
                            .frame(height: values[i] == 0 ? 2 : max(4, 94 * values[i] / peak))
                            .padding(.horizontal, 2)
                            .frame(maxWidth: .infinity, minHeight: 94, alignment: .bottom)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hover = day.id } else if hover == day.id { hover = nil }
                    }
                    .accessibilityLabel(Text(day.id, format: .dateTime.day().month(.wide)))
                    .accessibilityValue(day.amount.tokens == 0 ? L10n.tr("price.empty") :
                        TokenFormat.exact(day.amount.tokens) + " · " + day.amount.cost.label(tokens: day.amount.tokens))
                    .accessibilityAddTraits(day.id == selected ? .isSelected : [])
                }
            }
            HStack {
                Text(days[0].id, format: .dateTime.day().month())
                Spacer()
                Text(L10n.tr("price.today"))
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }
}
