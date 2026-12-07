import SwiftUI

struct CronView: View {
    @ObservedObject var catalog: CronCatalog
    @ObservedObject var connections: RemoteConnectionManager
    let visible: Bool
    @AppStorage("cronSortByName") private var byName = false

    private var displayedSections: [ScheduleSection] {
        let sections = catalog.filteredSections
        guard byName else { return sections }
        return sections.sorted {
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
        VStack(alignment: .leading, spacing: 6) {
            filterBar.padding(.horizontal, 20)
            toolbar.padding(.horizontal, 22).padding(.vertical, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if !catalog.unavailableHosts.isEmpty {
                        Label(L10n.tr("crons.sourcesUnavailable", catalog.unavailableHosts.joined(separator: ", ")),
                              systemImage: "exclamationmark.circle")
                            .font(.caption2).foregroundStyle(NotchDesign.secondary)
                    }
                    if !catalog.truncatedHosts.isEmpty {
                        Label(L10n.tr("crons.sourcesTruncated", catalog.truncatedHosts.joined(separator: ", ")),
                              systemImage: "list.bullet.rectangle")
                            .font(.caption2).foregroundStyle(NotchDesign.secondary)
                    }
                    if displayedSections.isEmpty && !catalog.updating {
                        Label(emptyTitle,
                              systemImage: "calendar")
                            .font(.caption).foregroundStyle(NotchDesign.secondary)
                            .frame(maxWidth: .infinity, minHeight: 62)
                    }
                    ForEach(displayedSections) { section in
                        DisclosureGroup(isExpanded: Binding(get: { catalog.expanded.contains(section.id) }, set: { open in
                            if open { catalog.expanded.insert(section.id) } else { catalog.expanded.remove(section.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(displayedRows(section)) { job in row(job) }
                                if section.more { Text(L10n.tr("crons.limited")).font(.caption2).foregroundStyle(NotchDesign.secondary) }
                            }
                            .padding(.top, 7)
                        } label: {
                            sectionHeader(section)
                        }
                        .tint(NotchDesign.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
                        .overlay {
                            RoundedRectangle(cornerRadius: 11).strokeBorder(
                                section.runningCount > 0 ? NotchDesign.accent.opacity(0.28) : .white.opacity(0.08))
                            .allowsHitTesting(false)
                        }
                        .accessibilityIdentifier("cron-group-" + section.id)
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 12)
            }.id(catalog.filter)
        }.task(id: Refresh(targets: targets, refresh: catalog.refreshID, visible: visible)) {
            guard visible else { return }
            let scope = targets
            while !Task.isCancelled {
                await catalog.refresh(scope)
                do { try await Task.sleep(nanoseconds: catalog.refreshDelay()) } catch { return }
            }
        }
    }

    private var emptyTitle: String {
        if !catalog.truncatedHosts.isEmpty { return L10n.tr("crons.noLoadedJobs") }
        if catalog.filter != .all && !catalog.populatedSections.isEmpty { return L10n.tr("crons.filter.empty") }
        return catalog.unavailableHosts.isEmpty ? L10n.tr("crons.noJobs") : L10n.tr("crons.noVisibleJobs")
    }

    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(ScheduleFilter.allCases) { filter in
                    Button { catalog.filter = filter } label: {
                        Text(filter.title)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .background(catalog.filter == filter ? .white.opacity(0.14) : .clear, in: Capsule())
                            .foregroundStyle(catalog.filter == filter ? .white : NotchDesign.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(catalog.filter == filter ? .isSelected : [])
                    .accessibilityIdentifier("cron-filter-" + filter.rawValue)
                }
            }
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var toolbar: some View {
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
        }
    }

    private func sectionHeader(_ section: ScheduleSection) -> some View {
        HStack(spacing: 8) {
            let style = ProviderStyle(provider: section.provider)
            ProviderGlyph(provider: section.provider, size: 20)
                .frame(width: 30, height: 30)
                .background(style.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(section.agent).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Label(section.host, systemImage: "desktopcomputer")
                    .font(.system(size: 9)).foregroundStyle(NotchDesign.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            if section.runningCount > 0 {
                badge("\(section.runningCount) · " + stateLabel("running"), icon: "bolt.fill", tint: NotchDesign.accent)
            }
            Text("\(section.rows.count)" + (section.more ? "+" : ""))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(NotchDesign.secondary)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.white.opacity(0.07), in: Capsule())
        }.frame(minHeight: 30)
    }

    private func row(_ job: ScheduleEntry) -> some View {
        let displayState = job.category == .attention && !["error", "failed"].contains(job.state) ? "error" : job.state
        let style = presentation(displayState)
        return HStack(alignment: .top, spacing: 8) {
            glyph(style.icon, tint: style.color, size: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(job.name.isEmpty ? L10n.tr("crons.unnamed") : job.name)
                        .font(.system(size: 11, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 2)
                    if !displayState.isEmpty {
                        badge(stateLabel(displayState), icon: style.icon, tint: style.color)
                            .accessibilityIdentifier("cron-state-" + job.id)
                    }
                }
                if !job.schedule.isEmpty {
                    Label(job.schedule + (job.timezone.isEmpty ? "" : " · " + job.timezone), systemImage: "repeat")
                        .textSelection(.enabled)
                }
                if let next = job.next, job.sortTime.isFinite {
                    Label(L10n.tr("crons.next", date(next)), systemImage: "calendar")
                }
                if let last = job.last {
                    let suffix = job.result.isEmpty ? "" : " · " + stateLabel(job.result)
                    Label(L10n.tr("crons.last", date(last)) + suffix, systemImage: "clock.arrow.circlepath")
                }
                if let target = job.target {
                    Label(L10n.tr("crons.target", target), systemImage: "arrow.turn.up.right")
                }
            }.font(.system(size: 10)).foregroundStyle(NotchDesign.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(job.state == "running" ? NotchDesign.accent.opacity(0.10) : .white.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 7))
    }

    private func glyph(_ icon: String, tint: Color, size: CGFloat) -> some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(tint).frame(width: size, height: size)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }

    private func badge(_ title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 9, weight: .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(tint).padding(.horizontal, 6).padding(.vertical, 3)
            .background(tint.opacity(0.13), in: Capsule())
    }

    private func presentation(_ state: String) -> (icon: String, color: Color) {
        switch state {
        case "running": ("bolt.fill", NotchDesign.accent)
        case "paused", "disabled", "stopped": ("pause.fill", Color(red: 0.96, green: 0.75, blue: 0.46))
        case "failed", "error": ("exclamationmark.triangle.fill", Color(red: 1, green: 0.60, blue: 0.60))
        case "completed", "ok", "succeeded": ("checkmark.circle.fill", NotchDesign.accent)
        case "archived", "expired": ("archivebox", NotchDesign.secondary)
        case "pending": ("hourglass", NotchDesign.secondary)
        default: ("clock", Color(red: 0.67, green: 0.79, blue: 1))
        }
    }

    private func stateLabel(_ state: String) -> String {
        let key = "crons.state." + state
        return L10n.tr(key)
    }
    private func date(_ value: Double) -> String { Date(timeIntervalSince1970: value).formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: L10n.language))) }
}
