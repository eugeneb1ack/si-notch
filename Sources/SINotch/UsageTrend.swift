import Foundation

struct UsageProject: Hashable, Sendable {
    let path: String
    let connection: String?

    init?(_ row: UsageSession) {
        guard let path = row.project, !path.isEmpty else { return nil }
        self.path = path
        connection = row.connectionID
    }
}

struct UsageTrend: Sendable {
    struct Amount: Sendable {
        var tokens = 0
        var cost = APICost()
        mutating func add(_ count: Int, _ estimate: APICost) {
            tokens = TokenCounts.add(tokens, count)
            cost.add(estimate)
        }
    }
    struct Day: Sendable, Identifiable {
        let id: Date
        var amount = Amount()
        var models: [String: Amount] = [:]
    }

    private(set) var days: [Day]
    private(set) var month = Amount()
    private(set) var projects: [UsageProject: Amount] = [:]
    private let end: Date
    private var last = 29

    init(now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        days = (-29...0).map { Day(id: calendar.date(byAdding: .day, value: $0, to: today)!) }
        end = calendar.date(byAdding: .day, value: 1, to: today)!
    }

    /// The clock belongs to the measurement, never to the session's last update.
    mutating func add(_ item: TaskUsageItem, estimate: APICost, project: UsageProject?) {
        guard item.date >= days[0].id && item.date < end else { return }
        // Consecutive measurements normally land in the same day. Compare calendar
        // boundaries directly so a daylight-saving change still gives 30 slots.
        while item.date < days[last].id { last -= 1 }
        while last + 1 < days.count && item.date >= days[last + 1].id { last += 1 }
        let count = item.counts.total
        days[last].amount.add(count, estimate)
        days[last].models[item.model ?? "", default: Amount()].add(count, estimate)
        month.add(count, estimate)
        if let project { projects[project, default: Amount()].add(count, estimate) }
    }
}
