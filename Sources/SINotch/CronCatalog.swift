import Foundation
import SwiftUI

enum IslandTab: String { case sessions, crons, agents }

struct ScheduleEntry: Decodable, Identifiable, Equatable {
    let id, name, schedule, state: String
    let next, last: Double?
    let timezone, result: String
    var target: String? = nil
    var sortTime: Double { ["paused", "disabled", "completed", "archived", "expired", "stopped"].contains(state) ? .infinity : next ?? .infinity }
}

struct SchedulePayload: Decodable {
    struct Source: Decodable {
        let provider, profile, status: String
        let more: Bool
        let rows: [ScheduleEntry]
    }
    let version: Int
    let groups: [Source]
}

struct ScheduleSection: Identifiable {
    let id, host, agent, provider, status: String
    let more: Bool
    let rows: [ScheduleEntry]
    var runningCount: Int { rows.lazy.filter { $0.state == "running" }.count }
    var firstRun: Double { rows.first?.sortTime ?? .infinity }
    static func ordered(_ rows: [ScheduleEntry]) -> [ScheduleEntry] {
        rows.sorted {
            if $0.sortTime != $1.sortTime { return $0.sortTime < $1.sortTime }
            let name = $0.name.localizedCaseInsensitiveCompare($1.name)
            return name == .orderedSame ? $0.id < $1.id : name == .orderedAscending
        }
    }
}

struct ScheduleTarget: Equatable {
    let connection: RemoteSSHConnection?
    let connected: Bool
    var id: String { connection?.id.uuidString ?? "local" }
    var host: String { connection?.displayName ?? L10n.tr("crons.local") }
    var expected: [(String, String)] {
        [("codex", "")] + (connection?.profiles.filter(\.enabled).map { ("hermes", $0.id) } ?? [])
    }
    func section(_ provider: String, _ profile: String, status: String, more: Bool = false,
                 rows: [ScheduleEntry] = []) -> ScheduleSection {
        let title = connection?.profiles.first { $0.id == profile }?.displayName ?? profile
        let agent = provider == "codex" ? "Codex" : "Hermes" + (title.isEmpty ? "" : " · " + title)
        return .init(id: id + "/" + provider + "/" + profile, host: host, agent: agent, provider: provider,
                     status: status, more: more, rows: ScheduleSection.ordered(rows))
    }
}

@MainActor
final class CronCatalog: ObservableObject {
    @Published private(set) var sections: [ScheduleSection] = []
    @Published private(set) var updating = false
    @Published var expanded: Set<String> = []
    @Published var refreshID = 0
    private var generation = UUID()

    var populatedSections: [ScheduleSection] { sections.filter { !$0.rows.isEmpty } }
    var unavailableHosts: [String] {
        Array(Set(sections.lazy.filter { !["ok", "empty", "missing"].contains($0.status) }.map(\.host)))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func refreshDelay(at date: Date = Date()) -> UInt64 {
        let now = date.timeIntervalSince1970
        let observableRun = populatedSections.contains { section in
            section.runningCount > 0 || section.rows.contains { abs($0.sortTime - now) <= 60 }
        }
        return observableRun ? 15_000_000_000 : 60_000_000_000
    }

    func refresh(_ targets: [ScheduleTarget],
                 fetch: @escaping (RemoteSSHConnection?) async throws -> SchedulePayload = { try await RemoteHermesSetupClient().schedules($0) }) async {
        let current = UUID()
        generation = current
        updating = true
        defer { if generation == current { updating = false } }
        // UI scope changes replace the previous view, including removed/disabled profiles.
        sections.removeAll { s in
            !targets.contains { t in
                guard s.id.hasPrefix(t.id + "/") else { return false }
                guard t.connection != nil else { return true }
                return t.connected && t.expected.contains { t.section($0.0, $0.1, status: "").id == s.id }
            }
        }
        var result: [ScheduleSection] = []
        await withTaskGroup(of: [ScheduleSection].self) { group in
            var pending = targets.makeIterator()
            func enqueue(_ t: ScheduleTarget) {
                group.addTask {
                    do {
                        guard t.connected else { return t.expected.map { t.section($0.0,$0.1,status:"offline") } }
                        let reply = try await fetch(t.connection)
                        guard reply.version == 1 else { throw RemoteSetupError.invalidResponse }
                        var seen = Set<String>()
                        let mapped = try reply.groups.map { source -> ScheduleSection in
                            guard ["hermes","codex"].contains(source.provider),
                                  source.provider != "codex" || source.profile.isEmpty,
                                  t.connection == nil || t.expected.contains(where: { $0.0 == source.provider && $0.1 == source.profile }),
                                  Set(source.rows.map(\.id)).count == source.rows.count, source.rows.count <= 200,
                                  seen.insert(source.provider + "/" + source.profile).inserted
                            else { throw RemoteSetupError.invalidResponse }
                            return t.section(source.provider,source.profile,status:source.status,more:source.more,rows:source.rows)
                        }
                        guard t.expected.allSatisfy({ seen.contains($0.0 + "/" + $0.1) }) else { throw RemoteSetupError.invalidResponse }
                        return mapped
                    } catch { return t.expected.map { t.section($0.0,$0.1,status:"unavailable") } }
                }
            }
            for _ in 0..<3 { if let t = pending.next() { enqueue(t) } }
            for await values in group {
                if Task.isCancelled { group.cancelAll(); break }
                result += values
                if let t = pending.next() { enqueue(t) }
            }
        }
        guard generation == current, !Task.isCancelled else { return }
        sections = result.sorted {
            if $0.firstRun != $1.firstRun { return $0.firstRun < $1.firstRun }
            let order = ($0.host + " " + $0.agent).localizedCaseInsensitiveCompare($1.host + " " + $1.agent)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
