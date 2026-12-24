import XCTest
@testable import SINotch

final class APICostTests: XCTestCase {
    private func item(_ counts: TokenCounts, model: String = "gpt-6.3-astra", request: Bool = true) -> TaskUsageItem {
        TaskUsageItem(id: "r", sessionKey: "s", counts: counts, date: Date(), model: model, isRequest: request)
    }

    func testLocalDayBoundariesAndSeparateRemoteProjects() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 1)))
        var trend = UsageTrend(now: now, calendar: calendar)
        var session = UsageSession(sessionID: "s", provider: "codex", date: now)
        session.project = "/work/game"
        let local = try XCTUnwrap(UsageProject(session))
        session.connectionID = "remote"
        let remote = try XCTUnwrap(UsageProject(session))
        var sample = item(.init(input: 10, output: 2, cached: 5))
        let price = APICost(sample)
        for (index, project) in [(29, local), (0, local), (28, remote)] {
            sample.date = trend.days[index].id
            trend.add(sample, estimate: price, project: project)
        }
        sample.date = trend.days[0].id.addingTimeInterval(-1)
        trend.add(sample, estimate: price, project: local)
        XCTAssertEqual(trend.days[29].id.timeIntervalSince(trend.days[28].id), 23 * 3600)
        XCTAssertEqual(trend.days[29].amount.tokens, 12)
        XCTAssertEqual(trend.days[28].models["gpt-6.3-astra"]?.tokens, 12)
        XCTAssertEqual(trend.month.tokens, 36)
        XCTAssertEqual(trend.projects[local]?.tokens, 24)
        XCTAssertEqual(trend.projects[remote]?.tokens, 12)
    }

    func testSeparateReadsWritesAndIncludedReasoning() {
        let cost = APICost(item(TokenCounts(input: 100_000, output: 20_000, cached: 60_000, cacheWrite: 10_000, reasoning: 12_000)))
        XCTAssertEqual(cost.pricedTokens, 120_000)
        XCTAssertEqual(cost.fresh, 0.34, accuracy: 1e-10)
        XCTAssertEqual(cost.cached, 0.024, accuracy: 1e-10)
        XCTAssertEqual(cost.output, 0.8, accuracy: 1e-10)
        XCTAssertEqual(cost.total, 1.164, accuracy: 1e-10)
    }

    func testLongRateUsesOneRequestIncludingCachedTokens() {
        let boundary = item(TokenCounts(input: 272_000, output: 100, cached: 272_000))
        let long = item(TokenCounts(input: 272_001, output: 100, cached: 272_000))
        XCTAssertEqual(APICost(boundary).total, 0.1128, accuracy: 1e-10)
        XCTAssertEqual(APICost(long).total, 0.223616, accuracy: 1e-10)
        XCTAssertEqual(APICost.sum([APICost(boundary), APICost(boundary)]).total, 0.2256, accuracy: 1e-10)
        XCTAssertEqual(APICost(item(long.counts, request: false)).pricedTokens, 0)
    }

    func testUnpricedRowsAndTinyCostsAreNotReportedAsZero() {
        let counts = TokenCounts(input: 200, output: 1, cached: 100)
        let unknown = APICost(item(counts, model: "codex-auto-review"))
        let known = APICost(item(counts, model: "openai-codex/gpt-6.1-terra"))
        XCTAssertEqual(unknown.label(for: counts), "—")
        XCTAssertEqual(known.label(for: counts), "<$0.01")
        XCTAssertEqual(APICost.sum([unknown, known]).label(for: counts.adding(counts)), "<$0.01*")
        XCTAssertEqual(APICost(item(.init(input: 7, output: 1))).pricedTokens, 0)
        XCTAssertEqual(APICost(item(.init(input: 7, output: 1, cached: 6, cacheWrite: 2))).pricedTokens, 0)
        XCTAssertEqual(APICost(item(counts, model: "proxy/gpt-6.3-astra")).pricedTokens, 0)
    }

    func testGroupedTasksPriceEachChildAndResidualExactlyOnce() throws {
        let date = Date()
        var main = UsageSession(sessionID: "main", provider: "codex", date: date)
        var child = UsageSession(sessionID: "child", provider: "codex", date: date)
        child.parentID = main.id
        let counts = TokenCounts(input: 1200, output: 15, cached: 900)
        main.turns["a"] = UsageTurn(counts: counts.adding(counts), date: date, model: "gpt-6.3-astra")
        main.requests = ["one": UsageRequest(id: "one", aggregateID: "a", turnID: "a", counts: counts, date: date, model: "gpt-6.3-astra")]
        main.turns["b"] = UsageTurn(counts: counts, date: date, model: "gpt-6.1-terra")
        child.turns["c"] = UsageTurn(counts: counts, date: date, model: "gpt-6.2-sol")
        child.requests = ["two": UsageRequest(id: "two", aggregateID: "c", turnID: "c", rootSessionKey: main.id,
                                               rootTurnID: "a", counts: counts, date: date, model: "gpt-6.2-sol")]
        let group = ["a", "b"].map { UsageTask.key(session: main.id, turn: $0) }
        let tasks = TaskUsageIndex(sessions: [main, child], groups: ["group:test": group]).tasks
        let index = APICostIndex(tasks)
        let combined = try XCTUnwrap(index.tasks["group:test"])
        XCTAssertEqual(combined.pricedTokens, 4 * counts.total)
        XCTAssertEqual(index.sessions[main.id]?.pricedTokens, 3 * counts.total)
        XCTAssertEqual(index.sessions[child.id]?.pricedTokens, counts.total)
        XCTAssertEqual(combined.total, APICost.sum(index.sessions.values).total, accuracy: 1e-10)
        XCTAssertEqual(combined.total, 0.00798, accuracy: 1e-10)
    }
}
