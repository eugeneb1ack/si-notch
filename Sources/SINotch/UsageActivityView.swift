import SwiftUI

/// Snapshot on entry or refresh. Streaming updates to token totals never rescan an open log.
struct UsageActivityView: View {
    let usage: UsageController
    let scope: ActivityScope
    @State private var snapshot: UsageActivity?
    @State private var revision = 0
    @State private var busy = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let readings = snapshot?.limits, scope.quotaSource != nil, !readings.windows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("quota.task.heading")).font(.headline)
                    HStack(alignment: .top, spacing: 22) {
                        limit("quota.task.short", readings.windows[300])
                        limit("quota.task.week", readings.windows[10_080])
                    }
                    .padding(.vertical, 4)
                    note("quota.task.help")
                    DisclosureGroup(L10n.tr("quota.task.details")) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach([300, 10_080], id: \.self) { minutes in
                                if let window = readings.windows[minutes], let end = window.last, let delta = window.change {
                                    HStack {
                                        Text(L10n.tr(minutes == 300 ? "quota.task.short" : "quota.task.week"))
                                        Spacer()
                                        Text("\(percentage(end)) − \(percentage(window.first)) = \(percentage(delta))")
                                    }.monospacedDigit()
                                }
                            }
                            note("quota.task.method")
                        }.padding(.top, 4)
                    }.font(.caption)
                    if readings.windows.values.contains(where: \.restarted) { note("quota.task.reset") }
                }
                .padding(14).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 16))
            }
            HStack {
                Text(L10n.tr("activity.heading")).font(.headline)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(busy).accessibilityLabel(L10n.tr("usage.refresh"))
            }
            if let data = snapshot, data.observed {
                HStack(alignment: .top, spacing: 8) {
                    metric("activity.messages", data.replies)
                    metric("activity.tools", data.calls)
                    metric("activity.runs", data.tests.values.reduce(0, +))
                    metric("activity.skills", data.skills.count)
                    metric("activity.mcp", data.mcp.values.reduce(0, +))
                }
                if data.calls > 0 {
                    DisclosureGroup(L10n.tr("activity.breakdown"), isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 7) {
                            rows("activity.tools", data.tools)
                            rows("activity.files", data.fileEdits)
                            rows("activity.runs", data.tests)
                            rows("activity.mcp", data.mcp)
                            if !data.skills.isEmpty {
                                Text(L10n.tr("activity.skills")).foregroundStyle(SettingsPalette.secondary)
                                Text(data.skills.sorted().joined(separator: " · ")).textSelection(.enabled)
                            }
                        }.font(.callout).padding(.top, 4)
                    }.font(.callout)
                }
                if data.liveOnly { note("activity.live") }
                else if data.partial { note("activity.partial") }
                note("activity.help")
            } else if snapshot != nil { note("activity.unavailable") }
        }
        .task(id: revision) {
            busy = true
            let value = await usage.activity(scope)
            guard !Task.isCancelled else { return }
            snapshot = value
            busy = false
        }
    }

    private func limit(_ title: String, _ window: TaskLimitReadings.Window?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.tr(title)).font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(window?.change.map(percentage) ?? "—")
                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                    .accessibilityLabel(window?.change.map(percentage) ?? L10n.tr("quota.task.insufficient"))
            }
            GeometryReader { bounds in
                Capsule().fill(Color.secondary.opacity(0.16))
                if let amount = window?.change, amount > 0 {
                    Capsule().fill(NotchPalette.work).frame(width: bounds.size.width * CGFloat(amount / 100))
                }
            }.frame(height: 5).accessibilityHidden(true)
        }.accessibilityElement(children: .combine)
    }

    private func percentage(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0...2)))
    }
    private func metric(_ title: String, _ amount: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(amount > 0 ? TokenFormat.exact(amount) : "—")
                .font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(L10n.tr(title)).font(.caption).foregroundStyle(SettingsPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func rows(_ title: String, _ values: [String: Int]) -> some View {
        if expanded, !values.isEmpty {
            Text(L10n.tr(title)).foregroundStyle(SettingsPalette.secondary)
            ForEach(values.keys.sorted { a, b in
                values[a] == values[b] ? a < b : values[a, default: 0] > values[b, default: 0]
            }, id: \.self) { name in
                HStack {
                    let fileKey = "activity." + name
                    Text(title == "activity.files" ? L10n.tr(fileKey) : name).textSelection(.enabled)
                    Spacer()
                    Text(TokenFormat.exact(values[name, default: 0])).monospacedDigit()
                }
            }
        }
    }
    private func note(_ key: String) -> some View {
        Text(L10n.tr(key)).font(.caption).foregroundStyle(SettingsPalette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
