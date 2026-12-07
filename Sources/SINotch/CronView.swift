import SwiftUI

struct CronView: View {
    @ObservedObject var catalog: CronCatalog
    @ObservedObject var connections: RemoteConnectionManager
    let visible: Bool
    private var targets: [ScheduleTarget] {
        [.init(connection: nil, connected: true)] + connections.connections.filter(\.showInAgents).map {
            ScheduleTarget(connection: $0, connected: connections.state($0.id) == .connected)
        }
    }
    private struct Refresh: Equatable { let targets: [ScheduleTarget]; let refresh: Int; let visible: Bool }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(L10n.tr("crons.order")).font(.caption2).foregroundStyle(NotchDesign.secondary)
                Spacer()
                if catalog.updating { ProgressView().controlSize(.mini) }
                Button { catalog.refreshID += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(catalog.updating)
                    .accessibilityLabel(L10n.tr("crons.refresh")).help(L10n.tr("crons.refresh"))
            }.padding(.horizontal, 22).padding(.vertical, 5)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(catalog.sections) { section in
                        DisclosureGroup(isExpanded: Binding(get: { catalog.expanded.contains(section.id) }, set: { open in
                            if open { catalog.expanded.insert(section.id) } else { catalog.expanded.remove(section.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 6) {
                                if section.rows.isEmpty || !["ok","empty"].contains(section.status) {
                                    Text(status(section.status)).font(.caption).foregroundStyle(NotchDesign.secondary)
                                }
                                ForEach(section.rows) { job in row(job) }
                                if section.more { Text(L10n.tr("crons.limited")).font(.caption2).foregroundStyle(.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                        } label: {
                            HStack(spacing: 7) {
                                Text(section.agent).fontWeight(.medium)
                                Text(section.host).foregroundStyle(NotchDesign.secondary).lineLimit(1)
                                Spacer()
                                if !["ok","empty"].contains(section.status) {
                                    Text(status(section.status)).foregroundStyle(NotchDesign.secondary).lineLimit(1)
                                }
                                if ["ok","empty","partialParser"].contains(section.status) {
                                    Text("\(section.rows.count)" + (section.more ? "+" : "")).monospacedDigit()
                                }
                            }.font(.system(size: 11)).frame(minHeight: 27)
                        }.tint(NotchDesign.secondary).accessibilityIdentifier("cron-group-" + section.id)
                    }
                }.padding(.horizontal, 22).padding(.bottom, 10)
            }
        }.task(id: Refresh(targets: targets, refresh: catalog.refreshID, visible: visible)) {
            guard visible else { return }
            let scope = targets
            while !Task.isCancelled {
                await catalog.refresh(scope)
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            }
        }
    }
    private func row(_ job: ScheduleEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(job.name.isEmpty ? L10n.tr("crons.unnamed") : job.name).fontWeight(.medium).lineLimit(2)
                Spacer()
                if !job.state.isEmpty { Text(stateLabel(job.state)).foregroundStyle(NotchDesign.secondary) }
            }
            if let target = job.target { Text(L10n.tr("crons.target", target)).foregroundStyle(NotchDesign.secondary) }
            if !job.schedule.isEmpty { Text(job.schedule + (job.timezone.isEmpty ? "" : " · " + job.timezone)).textSelection(.enabled) }
            if let next = job.next, job.sortTime.isFinite { Text(L10n.tr("crons.next", date(next))) }
            if let last = job.last { Text(L10n.tr("crons.last", date(last)) + (job.result.isEmpty ? "" : " · " + stateLabel(job.result))) }
        }.font(.system(size: 11)).padding(.horizontal, 9).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }
    private func stateLabel(_ state: String) -> String {
        let key = "crons.state." + state
        return L10n.tr(key)
    }
    private func date(_ value: Double) -> String { Date(timeIntervalSince1970: value).formatted(date: .abbreviated, time: .shortened) }
    private func status(_ value: String) -> String {
        switch value {
        case "offline": L10n.tr("crons.offline")
        case "missing": L10n.tr("crons.missing")
        case "multipleAccounts": L10n.tr("crons.multipleAccounts")
        case "partialParser": L10n.tr("crons.partialParser")
        case "ok","empty": L10n.tr("crons.empty")
        default: L10n.tr("crons.unavailable")
        }
    }
}
