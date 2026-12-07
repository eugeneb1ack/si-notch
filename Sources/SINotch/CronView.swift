import SwiftUI

struct CronView: View {
    @ObservedObject var catalog: CronCatalog
    @ObservedObject var connections: RemoteConnectionManager
    let visible: Bool
    @AppStorage("cronSortByName") private var byName = false
    private var displayedSections: [ScheduleSection] {
        guard byName else { return catalog.sections }
        return catalog.sections.sorted {
            let order = ($0.agent + " " + $0.host).localizedCaseInsensitiveCompare($1.agent + " " + $1.host)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
    private func displayedRows(_ section: ScheduleSection) -> [ScheduleEntry] {
        guard byName else { return section.rows }
        return section.rows.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
    private var targets: [ScheduleTarget] {
        [.init(connection: nil, connected: true)] + connections.connections.filter(\.showInAgents).map {
            ScheduleTarget(connection: $0, connected: connections.state($0.id) == .connected)
        }
    }
    private struct Refresh: Equatable { let targets: [ScheduleTarget]; let refresh: Int; let visible: Bool }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Menu {
                    Picker(L10n.tr("crons.sort"), selection: $byName) {
                        Text(L10n.tr("crons.order")).tag(false)
                        Text(L10n.tr("crons.nameOrder")).tag(true)
                    }
                } label: {
                    Label(byName ? L10n.tr("crons.nameOrder") : L10n.tr("crons.order"), systemImage: "arrow.up.arrow.down")
                        .font(.caption2).foregroundStyle(NotchDesign.secondary)
                }.menuStyle(.borderlessButton).fixedSize().help(L10n.tr("crons.sort"))
                Spacer()
                if catalog.updating { ProgressView().controlSize(.mini) }
                Button { catalog.refreshID += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(catalog.updating)
                    .accessibilityLabel(L10n.tr("crons.refresh")).help(L10n.tr("crons.refresh"))
            }.padding(.horizontal, 22).padding(.vertical, 5)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(displayedSections) { section in
                        DisclosureGroup(isExpanded: Binding(get: { catalog.expanded.contains(section.id) }, set: { open in
                            if open { catalog.expanded.insert(section.id) } else { catalog.expanded.remove(section.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 6) {
                                if section.rows.isEmpty || !["ok","empty"].contains(section.status) {
                                    Text(status(section.status)).font(.caption).foregroundStyle(NotchDesign.secondary)
                                }
                                ForEach(displayedRows(section)) { job in row(job) }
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
