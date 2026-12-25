import Foundation
import SQLite3
import XCTest
import SINotchCore
@testable import SINotch

final class PiRoamRecoveryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("roam-recovery-\(UUID())")
    private let workspace = UUID().uuidString
    private let now = Date(timeIntervalSince1970: 1_780_000_010)
    private var server: OpaquePointer?
    private var worker: OpaquePointer?
    private var sessionID: String { "pi-roam:default:\(workspace):1" }

    private func execute(_ db: OpaquePointer?, _ sql: String) throws {
        let db = try XCTUnwrap(db)
        let result = sqlite3_exec(db, sql, nil, nil, nil)
        guard result == SQLITE_OK else {
            throw NSError(domain: "Fixture", code: Int(result),
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func open(_ path: String) throws -> OpaquePointer {
        let directory = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("store.sqlite").path, &db), SQLITE_OK)
        return try XCTUnwrap(db)
    }

    override func setUpWithError() throws {
        server = try open("default/server")
        worker = try open("default/workers/\(workspace)")
        try execute(server, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE "pi.sessions.store:pi.sessions.agents" (agentThing, session, createdAt, main, answeredAt);
            CREATE TABLE "pi.things.store:pi.things.workspaces" (workspace, name, archived, kind);
            CREATE TABLE "pi.sessions.store:pi.sessions.conversations"
                (agentThing, conversation, subagent, archived, name, lastActivityAt, run, model, location);
            INSERT INTO "pi.sessions.store:pi.sessions.agents" VALUES ('a','\(workspace)',1780000000000,'1',NULL);
            INSERT INTO "pi.things.store:pi.things.workspaces" VALUES ('\(workspace)','Fixture',0,'pi.sessions.session');
            INSERT INTO "pi.sessions.store:pi.sessions.conversations" VALUES
                ('a','1',0,0,'Main',1780000009000,'{"kind":"busy","work":{"startedAt":1780000001000,"step":{"kind":"thinking"}}}',
                 NULL,'{"folder":"/fixture/root"}');
            """)
        try execute(worker, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE "pi.harness.durable:entries" (id INTEGER PRIMARY KEY, conversation_id, record);
            """)
        try prompt(1, "First task", at: 1780000001000)
    }

    private func prompt(_ id: Int, _ task: String, at timestamp: Int64) throws {
        try execute(worker, #"""
            INSERT INTO "pi.harness.durable:entries" VALUES
              (\#(id),1,'{"kind":"pi.harness.input","data":{"author":{"kind":"person"}},
                "model":[{"role":"user","timestamp":\#(timestamp),"content":[
                  {"type":"text","text":"<sender kind=\"person\" person=\"p1\" name=\"Name\"/>"},
                  {"type":"text","text":"\#(task)"}]}]}');
            """#)
    }

    override func tearDownWithError() throws {
        sqlite3_close(worker)
        sqlite3_close(server)
        try FileManager.default.removeItem(at: root)
    }

    func testWorkerOnlyToolAndTaskChangesRefreshTheThinkingCard() throws {
        let source = PiRoamSource(root: root)
        let initial = source.poll(includeUsage: false, now: now)
        XCTAssertEqual(initial.work[sessionID]?.step, "thinking")
        XCTAssertEqual(initial.work[sessionID]?.task, "First task")
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (2,1,'{"kind":"pi.tool-result","model":[{"role":"toolResult","timestamp":1780000011000,"toolName":"read"}]}');
            """)
        let tool = source.poll(includeUsage: false, now: now.addingTimeInterval(2))
        XCTAssertEqual(tool.events.map(\.kind), [.working])
        XCTAssertEqual(tool.events.first?.turnID, "1")
        XCTAssertEqual(tool.work[sessionID], PiRoamWork(task: "First task", step: "thinking", lastTool: "read", child: nil))
        try prompt(3, "Next task", at: 1780000013000)
        let next = source.poll(includeUsage: false, now: now.addingTimeInterval(4))
        XCTAssertEqual(next.events.first?.turnID, "3")
        XCTAssertEqual(next.work[sessionID], PiRoamWork(task: "Next task", step: "thinking", lastTool: nil, child: nil))
        XCTAssertTrue(source.poll(includeUsage: false, now: now.addingTimeInterval(6)).events.isEmpty)
    }

    func testBlockedRootChildOrPromptExcludesTheFamilyFromCardsAndUsage() throws {
        try execute(server, """
            INSERT INTO "pi.sessions.store:pi.sessions.conversations" VALUES
                ('a','2',1,0,'Reviewer',1780000009000,'{"kind":"busy"}',NULL,'{"folder":"/fixture/child"}');
            """)
        for filter in [SessionFilter(directories: "/fixture/root"), SessionFilter(directories: "/fixture/child"),
                       SessionFilter(promptPrefixes: "Fixture"), SessionFilter(promptPrefixes: "Reviewer"),
                       SessionFilter(promptPrefixes: "first task")] {
            let source = PiRoamSource(root: root, filter: filter)
            let hidden = source.poll(includeUsage: true, now: now)
            XCTAssertTrue(hidden.events.isEmpty && hidden.work.isEmpty && hidden.childReplies.isEmpty)
            XCTAssertTrue(source.sessions.isEmpty)
        }
        let source = PiRoamSource(root: root, filter: SessionFilter(promptPrefixes: "blocked"))
        XCTAssertEqual(source.poll(includeUsage: true, now: now).events.last?.kind, .working)
        let rows = source.sessions
        XCTAssertEqual(rows.count, 2)
        try prompt(2, "Blocked follow-up", at: 1780000011000)
        let hidden = source.poll(includeUsage: true, now: now.addingTimeInterval(2))
        XCTAssertEqual(hidden.dismissed, [sessionID])
        XCTAssertTrue(hidden.events.isEmpty && hidden.usageChanged && source.sessions.isEmpty)
        var activity = UsageActivity()
        source.addActivity(ActivityScope(sessions: Set(rows.map(\.id))), to: &activity)
        XCTAssertFalse(activity.observed)
    }

    func testNewRunCannotInheritPreviewFromUnreadableWorker() throws {
        let source = PiRoamSource(root: root)
        let filtered = PiRoamSource(root: root, filter: SessionFilter(promptPrefixes: "private"))
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (2,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000009000,
                      "content":[{"type":"text","text":"Previous answer"}]}]}');
            """)
        for reader in [source, filtered] {
            XCTAssertEqual(reader.poll(includeUsage: true, now: now).events.last?.message, "Previous answer")
        }
        try execute(worker, #"ALTER TABLE "pi.harness.durable:entries" RENAME TO held"#)
        try execute(server, """
            UPDATE "pi.sessions.store:pi.sessions.conversations" SET run='{"kind":"busy","work":{"startedAt":1780000011000}}';
            """)
        let newRun = source.poll(includeUsage: true, now: now.addingTimeInterval(2))
        XCTAssertEqual(newRun.state, .unavailable)
        XCTAssertEqual(newRun.events.last?.message, "")
        XCTAssertNil(newRun.work[sessionID]?.task)
        let hidden = filtered.poll(includeUsage: true, now: now.addingTimeInterval(2))
        XCTAssertEqual(hidden.dismissed, [sessionID])
        XCTAssertTrue(hidden.events.isEmpty && filtered.sessions.isEmpty)
    }

    func testIncompleteSecondProfileDoesNotHideHealthyProfile() throws {
        let other = try open("new/server")
        defer { sqlite3_close(other) }
        try execute(other, "CREATE TABLE incomplete (id)")
        let source = PiRoamSource(root: root)
        let update = source.poll(includeUsage: false, now: now)
        XCTAssertEqual(update.state, .unavailable)
        XCTAssertEqual(update.events.map(\.sessionID), [sessionID])
        XCTAssertEqual(update.events.first?.kind, .working)
        let later = source.poll(includeUsage: false, now: now.addingTimeInterval(46))
        XCTAssertTrue(later.dismissed.isEmpty)
        XCTAssertTrue(later.events.isEmpty)
    }

    func testFinalReplyCanArriveOnePollAfterCatalogCompletion() throws {
        let source = PiRoamSource(root: root)
        var store = SessionStore()
        func poll(_ elapsed: TimeInterval) {
            let date = now.addingTimeInterval(elapsed)
            let update = source.poll(includeUsage: false, now: date)
            for id in update.dismissed { store.removeSession(id: id) }
            for event in update.events { XCTAssertEqual(store.apply(event, receivedAt: date), .applied) }
        }
        poll(0)
        XCTAssertEqual(store.sessions[sessionID]?.status, .working)
        try execute(server, """
            UPDATE "pi.sessions.store:pi.sessions.agents" SET answeredAt=1780000012000;
            UPDATE "pi.sessions.store:pi.sessions.conversations" SET run='{"kind":"idle"}', lastActivityAt=1780000012000;
            """)
        poll(2)
        // Only the worker WAL changes between the two polls.
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
                (2,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000012000,"stopReason":"stop",
                 "usage":{"input":2,"output":1,"cacheRead":0,"cacheWrite":0},"content":[{"type":"text","text":"Ready."}]}]}');
            """)
        poll(4)
        XCTAssertEqual(store.sessions[sessionID]?.status, .completed)
        XCTAssertEqual(store.sessions[sessionID]?.lastMessage, "Ready.")
        XCTAssertTrue(source.poll(includeUsage: false, now: now.addingTimeInterval(6)).events.isEmpty)
        // The next input can race ahead of the catalog's next busy state.
        try prompt(3, "Next task", at: 1780000017000)
        XCTAssertTrue(source.poll(includeUsage: false, now: now.addingTimeInterval(8)).events.isEmpty)
    }

    func testIdleGraceCannotRestoreReplyFromBeforeRunStarted() throws {
        let source = PiRoamSource(root: root)
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (2,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000004000,
                      "content":[{"type":"text","text":"Old answer"}]}]}');
            """)
        try execute(server, """
            UPDATE "pi.sessions.store:pi.sessions.conversations" SET run='{"kind":"busy","work":{"startedAt":1780000009000}}';
            """)
        XCTAssertEqual(source.poll(includeUsage: false, now: now).events.last?.message, "")
        try execute(server, #"UPDATE "pi.sessions.store:pi.sessions.conversations" SET run='{"kind":"idle"}'"#)
        XCTAssertEqual(source.poll(includeUsage: false, now: now.addingTimeInterval(2)).events.last?.message, "")
        XCTAssertTrue(source.poll(includeUsage: false, now: now.addingTimeInterval(4)).events.isEmpty)
    }

    func testClearingStaleBusyFlagWithoutAnswerDoesNotAnnounceCompletion() throws {
        let source = PiRoamSource(root: root)
        let nextDay = now.addingTimeInterval(86_401)
        XCTAssertTrue(source.poll(includeUsage: false, now: nextDay).events.isEmpty)
        try execute(server, #"UPDATE "pi.sessions.store:pi.sessions.conversations" SET run='{"kind":"idle"}'"#)
        let idle = source.poll(includeUsage: false, now: nextDay.addingTimeInterval(2))
        XCTAssertTrue(idle.events.isEmpty)
    }
}
