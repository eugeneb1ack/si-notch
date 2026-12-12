import XCTest
import SINotchCore
@testable import SINotch

final class HistorySessionTimelineTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_792_641_600)

    private func temp() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("si-notch.timeline." + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
    private func session(provider: String = "hermes", connection: String? = "host-a", id: String = "shared-id") -> AgentSession {
        var result = AgentSession(id: id, provider: provider, title: "Fixture", projectPath: "/synthetic", status: .working)
        result.connectionID = connection
        return result
    }
    private func event(_ session: AgentSession, _ turn: String?, _ offset: Double, _ prompt: String,
                       kind: AgentEventKind = .completed, messageID: String? = nil) -> AgentEvent {
        AgentEvent(sessionID: session.id, provider: session.provider, kind: kind,
            timestamp: base.addingTimeInterval(offset), firstPrompt: prompt, turnID: turn,
            connectionID: session.connectionID,
            historyItems: messageID.map { [.init(id: $0, role: .user, text: prompt)] })
    }

    @MainActor
    func testScopesSearchAndPartialRowsWithoutInventingTurns() async throws {
        let history = HistoryController(policy: .init())
        history.start(directory: temp())
        defer { history.shutdown() }
        let first = session()
        let other = session(connection: "host-b")
        let local = session(provider: "codex", connection: nil)
        let otherProvider = session(provider: "pi", connection: nil)
        let timeline = HistorySessionTimeline()
        let key = HistoryStore.sessionKey(first)
        timeline.activate(history, sessionKey: key)
        XCTAssertTrue(timeline.rows.isEmpty)
        XCTAssertNil(timeline.detail)
        for n in 1...5 {
            history.record(event(first, "t\(n)", Double(n), n == 2 ? "Older needle" : "Question \(n)"), session: first)
        }
        history.record(event(first, nil, 7, "Incomplete text", kind: .working), session: first)
        history.record(event(other, "t5", 8, "Other remote profile"), session: other)
        history.record(event(local, "t5", 9, "Same raw session but Codex"), session: local)
        history.record(event(otherProvider, "t5", 10, "Same raw session but Pi"), session: otherProvider)
        let finished = await history.finishPendingWrites()
        XCTAssertTrue(finished)
        let groups = history.sessionGroups(matching: "")
        XCTAssertEqual(groups.count, 4)
        let group = try XCTUnwrap(groups.first { $0.id == key })
        XCTAssertEqual(group.turnCount, 5)
        XCTAssertEqual(group.partialCount, 1)
        XCTAssertEqual(timeline.rows.map(\.turnID), [nil, "t5", "t4"])
        XCTAssertEqual(timeline.totalCount, 6)
        XCTAssertTrue(timeline.hasMore)
        XCTAssertTrue(timeline.containsTurn("t2"), "Does not depend on the three-row page")
        XCTAssertFalse(timeline.containsTurn("unobserved"))
        XCTAssertFalse(timeline.isContinuation(timeline.rows[0]))
        XCTAssertTrue(timeline.isContinuation(timeline.rows[1]))
        timeline.showMore()
        XCTAssertFalse(timeline.hasMore)
        XCTAssertFalse(timeline.isContinuation(try XCTUnwrap(timeline.rows.last)))

        let matches = history.sessionGroups(matching: "older NEEDLE")
        XCTAssertEqual(matches.map(\.id), [key])
        timeline.activate(history, sessionKey: key, matching: "OLDER needle")
        XCTAssertEqual(timeline.rows.map(\.turnID), ["t2"])
        XCTAssertTrue(timeline.containsTurn("t5"), "Search doesn't affect observed turn identity")
        XCTAssertTrue(timeline.isContinuation(timeline.rows[0]), "Search can't hide chronology evidence")
        let foreign = try XCTUnwrap(history.records.first { $0.sessionKey == HistoryStore.sessionKey(other) })
        history.readSessionTurn(foreign.id, sessionKey: key) { entry, error in
            XCTAssertNil(entry)
            XCTAssertFalse(error)
        }
    }

    @MainActor
    func testLazyBodyStaysPinnedThroughNewTurnAndCannotFinishAfterDetach() async throws {
        let history = HistoryController(policy: .init())
        history.start(directory: temp())
        defer { history.shutdown() }
        let first = session()
        let second = session(connection: "host-b")
        for n in 1...4 {
            history.record(event(first, "t\(n)", Double(n), "Question \(n)"), session: first)
        }
        history.record(event(second, "other", 1, "Different profile"), session: second)
        let finished = await history.finishPendingWrites()
        XCTAssertTrue(finished)
        let timeline = HistorySessionTimeline()
        timeline.activate(history, sessionKey: HistoryStore.sessionKey(first))
        let chosen = try XCTUnwrap(timeline.rows.last)
        XCTAssertEqual(chosen.turnID, "t2")
        XCTAssertNil(timeline.detail)
        timeline.toggle(chosen.id)
        XCTAssertTrue(timeline.loading)
        let readSettled = await history.finishPendingWrites()
        XCTAssertTrue(readSettled)
        XCTAssertEqual(timeline.detail?.items.first?.text, "Question 2")
        history.record(event(first, "t5", 5, "New top question"), session: first)
        let committed = await history.finishPendingWrites()
        XCTAssertTrue(committed)
        XCTAssertEqual(timeline.rows.map(\.turnID), ["t5", "t4", "t3", "t2"])
        XCTAssertEqual(timeline.expandedID, chosen.id)
        XCTAssertEqual(timeline.detail?.id, chosen.id)
        timeline.activate(history, sessionKey: HistoryStore.sessionKey(first))
        XCTAssertEqual(timeline.expandedID, chosen.id, "Same-scope updates preserve disclosure")
        timeline.toggle(try XCTUnwrap(timeline.rows.first).id)
        timeline.deactivate()
        timeline.activate(history, sessionKey: HistoryStore.sessionKey(second))
        let staleSettled = await history.finishPendingWrites()
        XCTAssertTrue(staleSettled)
        XCTAssertEqual(timeline.rows.map(\.turnID), ["other"])
        XCTAssertNil(timeline.expandedID)
        XCTAssertNil(timeline.detail)
        XCTAssertFalse(timeline.loading)
        XCTAssertFalse(timeline.containsTurn("t2"))
    }

    @MainActor
    func testRetentionOrClearDropsTheOpenBody() async throws {
        let history = HistoryController(policy: .init())
        history.start(directory: temp())
        defer { history.shutdown() }
        let session = session()
        history.record(event(session, "old", 1, "Older"), session: session)
        history.record(event(session, "new", 2, "Newer"), session: session)
        let written = await history.finishPendingWrites()
        XCTAssertTrue(written)
        let timeline = HistorySessionTimeline()
        timeline.activate(history, sessionKey: HistoryStore.sessionKey(session))
        timeline.toggle(try XCTUnwrap(timeline.rows.last).id)
        let read = await history.finishPendingWrites()
        XCTAssertTrue(read)
        XCTAssertNotNil(timeline.detail)
        history.configure(.init(count: 1))
        let pruned = await history.finishPendingWrites()
        XCTAssertTrue(pruned)
        XCTAssertEqual(timeline.rows.map(\.turnID), ["new"])
        XCTAssertNil(timeline.detail)
        XCTAssertNil(timeline.expandedID)
        history.clear()
        let cleared = await history.finishPendingWrites()
        XCTAssertTrue(cleared)
        XCTAssertTrue(timeline.rows.isEmpty)
    }

    func testLateArchiveUpdateDoesNotReorderEarlierRequestAndUUIDAliasDoesNotDuplicate() throws {
        let session = session(provider: "codex", connection: nil)
        let key = HistoryStore.sessionKey(session)
        let uuid = try XCTUnwrap(UUID(uuidString: "AA602CBC-A87C-44C9-AD4A-D63CC0546B90"))
        let older = HistorySummary(id: UUID(), sessionKey: key, turnID: uuid.uuidString, title: "First",
                                   provider: "codex", startedAt: base, updatedAt: base.addingTimeInterval(100),
                                   status: .completed, memoryService: false, bytes: 400)
        var duplicate = older; duplicate.id = UUID(); duplicate.turnID = uuid.uuidString.lowercased()
        duplicate.startedAt.addTimeInterval(2)
        var newer = older; newer.id = UUID(); newer.title = "Second"; newer.turnID = UUID().uuidString
        newer.startedAt.addTimeInterval(10); newer.updatedAt = newer.startedAt
        XCTAssertEqual(HistorySessionProjection.turns([newer, duplicate, older], sessionKey: key).map(\.id),
                       [newer.id, older.id])
        XCTAssertEqual(HistorySessionProjection.groups([newer, duplicate, older], matching: "").first?.turnCount, 2)
        XCTAssertEqual(HistorySessionProjection.groups([newer, duplicate, older], matching: "").first?.latest.id, newer.id)
    }

    func testUnidentifiedTextDoesNotGetAssignedToAnUnrelatedNativeTurn() throws {
        let store = try HistoryStore(directory: temp(), policy: .init())
        let session = session(provider: "codex", connection: nil)
        let early = event(session, nil, 1, "Earlier draft without ID", kind: .working)
        let native = event(session, "verified", 2, "Actual new request", kind: .working, messageID: "native-user-1")
        let late = event(session, nil, 3, "Later text without verified turn", kind: .working)
        for value in [early, native, late] { XCTAssertTrue(try store.accept(value, session: session)) }
        try store.flush()

        let known = try XCTUnwrap(store.ordered.first { $0.turnID == "verified" })
        XCTAssertEqual(try store.entry(known.id)?.items.filter { $0.role == .user }.map(\.text), ["Actual new request"])
        let unidentified = try XCTUnwrap(store.ordered.first { $0.turnID == nil })
        XCTAssertEqual(try store.entry(unidentified.id)?.items.filter { $0.role == .user }.map(\.text),
                       ["Earlier draft without ID", "Later text without verified turn"])
    }

    func testTurnlessFinalizationCannotCloseOrReplaceAVerifiedTurn() throws {
        let store = try HistoryStore(directory: temp(), policy: .init())
        let session = session()
        let working = event(session, "trusted", 1, "Doing the task", kind: .working)
        XCTAssertTrue(try store.accept(working, session: session))
        let anonymousFinish = AgentEvent(sessionID: session.id, provider: session.provider, kind: .completed,
            timestamp: base.addingTimeInterval(2), message: "An unidentified result",
            connectionID: session.connectionID)
        XCTAssertTrue(try store.accept(anonymousFinish, session: session))
        let active = try XCTUnwrap(store.ordered.first { $0.turnID == "trusted" })
        XCTAssertEqual(active.status, .working)
        XCTAssertFalse(try store.entry(active.id)?.items.contains(where: { $0.text == "An unidentified result" }) ?? true)
        var identifiedFinish = anonymousFinish
        identifiedFinish.turnID = "trusted"
        identifiedFinish.message = "The identified result"
        XCTAssertTrue(try store.accept(identifiedFinish, session: session))
        XCTAssertEqual(store.ordered.first { $0.turnID == "trusted" }?.status, .completed)
        XCTAssertEqual(try store.entry(active.id)?.items.last?.text, "The identified result")
    }

    func testNativeUsersWithIdenticalWordsStaySeparateWhileSyntheticMirrorDeduplicates() throws {
        let store = try HistoryStore(directory: temp(), policy: .init())
        let session = session(provider: "codex", connection: nil)
        var mirror = event(session, "verified", 1, "Continue", kind: .working, messageID: "user-1")
        mirror.id = "rollout:user:1"
        let native1 = event(session, "verified", 2, "Continue", kind: .working, messageID: "native-opaque-1")
        let native2 = event(session, "verified", 3, "Continue", kind: .working, messageID: "native-opaque-2")
        for value in [mirror, native1, native2, native2] { _ = try store.accept(value, session: session) }
        let saved = try XCTUnwrap(store.ordered.first)
        XCTAssertEqual(try store.entry(saved.id)?.items.filter { $0.role == .user }.map(\.id),
                       ["native-opaque-1", "native-opaque-2"])
    }
}
