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
