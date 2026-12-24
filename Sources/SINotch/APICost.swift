import Foundation

/// Text tokens in USD per million at Standard speed, 30-minute writes where available.
/// Snapshot 2026-12-25. https://developers.openai.com/api/docs/pricing and /api/docs/models/{id}
private struct TextRate {
    let input: Double
    let read: Double
    let write: Double?
    let output: Double

    static func rate(_ model: String?) -> Self? {
        guard var model else { return nil }
        if model.hasPrefix("openai/") { model.removeFirst(7) }
        if model.hasPrefix("openai-codex/") { model.removeFirst(13) }
        switch model {
        case "gpt-6.3-astra", "gpt-6.2-astra": return .init(input: 8, read: 0.4, write: 10, output: 40)
        case "gpt-6.2-sol", "gpt-6.1-sol": return .init(input: 2, read: 0.1, write: 2.5, output: 10)
        case "gpt-6.1-terra": return .init(input: 1, read: 0.05, write: 1.25, output: 5)
        case "gpt-6-luna": return .init(input: 0.1, read: 0.01, write: 0.125, output: 0.5)
        case "gpt-6-astra": return .init(input: 10, read: 1, write: 12.5, output: 50)
        case "gpt-6-sol": return .init(input: 2, read: 0.2, write: 2.5, output: 10)
        case "gpt-5.6-sol": return .init(input: 5, read: 0.5, write: 6.25, output: 30)
        case "gpt-5.6-terra": return .init(input: 2, read: 0.2, write: nil, output: 12)
        case "gpt-5.6-luna": return .init(input: 0.2, read: 0.02, write: nil, output: 1.2)
        case "gpt-5.5": return .init(input: 5, read: 0.5, write: nil, output: 30)
        default: return nil
        }
    }
}

/// An unpriced request is distinguishable from a measured zero. All addition precedes rounding.
struct APICost: Equatable, Sendable {
    var fresh = 0.0
    var cached = 0.0
    var output = 0.0
    var pricedTokens = 0
    var total: Double { fresh + cached + output }

    init() {}

    init(_ item: TaskUsageItem, longSession: Bool = false) {
        let tokens = item.counts
        // Never turn a whole turn's aggregate into one long-context request.
        guard let rate = TextRate.rate(item.model), tokens.input >= 0, tokens.output >= 0,
              item.isRequest || tokens.input <= 272_000,
              tokens.input == 0 || tokens.cached != nil else { return }
        let reads = tokens.cached ?? 0, writes = tokens.cacheWrite ?? 0
        guard reads >= 0, reads <= tokens.input, writes >= 0, writes <= tokens.input - reads,
              writes == 0 || rate.write != nil else { return }
        let long = longSession || tokens.input > 272_000
        let factor = (long ? 2.0 : 1.0) / 1_000_000
        fresh = (Double(tokens.input - reads - writes) * rate.input + Double(writes) * (rate.write ?? 0)) * factor
        cached = Double(reads) * rate.read * factor
        output = Double(tokens.output) * rate.output * (long ? 1.5 : 1) / 1_000_000
        pricedTokens = tokens.total
    }

    mutating func add(_ other: Self) {
        fresh += other.fresh
        cached += other.cached
        output += other.output
        pricedTokens = TokenCounts.add(pricedTokens, other.pricedTokens)
    }

    static func sum<S: Sequence>(_ items: S) -> Self where S.Element == Self {
        items.reduce(into: Self()) { $0.add($1) }
    }

    static func dollars(_ value: Double) -> String {
        if value > 0 && value < 0.01 { return "<$0.01" }
        return value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    func label(for counts: TokenCounts?) -> String {
        guard let counts else { return "—" }
        return label(tokens: counts.total)
    }

    func label(tokens: Int) -> String {
        guard pricedTokens > 0 || tokens == 0 else { return "—" }
        return Self.dollars(total) + (pricedTokens < tokens ? "*" : "")
    }
}

/// The task index already partitions requests and residuals exactly once. Reuse it for both
/// projections so a child is charged to its own session and the owning task, never twice.
struct APICostIndex: Sendable {
    private(set) var tasks: [String: APICost] = [:]
    private(set) var sessions: [String: APICost] = [:]
    private(set) var trend = UsageTrend()
    private var long55 = Set<String>()

    init(_ rows: [UsageTask] = [], sources: [UsageSession] = []) {
        let projects = Dictionary(uniqueKeysWithValues: sources.compactMap { row in
            UsageProject(row).map { (row.id, $0) }
        })
        // GPT-5.5 applies the long rate to the full session, even across grouped tasks.
        for row in rows {
            for item in row.items where item.isRequest && item.counts.input > 272_000 && Self.is55(item.model) {
                long55.insert(item.sessionKey)
            }
        }
        for row in rows {
            var cost = APICost()
            for item in row.items {
                let amount = estimate(item)
                sessions[item.sessionKey, default: APICost()].add(amount)
                trend.add(item, estimate: amount, project: projects[item.sessionKey])
                cost.add(amount)
            }
            tasks[row.id] = cost
        }
    }

    private static func is55(_ model: String?) -> Bool {
        model == "gpt-5.5" || model == "openai/gpt-5.5" || model == "openai-codex/gpt-5.5"
    }

    func estimate(_ item: TaskUsageItem) -> APICost {
        APICost(item, longSession: Self.is55(item.model) && long55.contains(item.sessionKey))
    }
}
