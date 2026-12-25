import Foundation
import SQLite3
import XCTest
import SINotchCore
@testable import SINotch

final class PiRoamTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("Pi Roam \(UUID())")
    private let uuid = UUID().uuidString
    private let now = Date(timeIntervalSince1970: 1_780_000_010)
    private var server: OpaquePointer?
    private var worker: OpaquePointer?
    private var workerPath: URL { root.appendingPathComponent("default/workers/\(uuid)") }
    private var sessionID: String { "pi-roam:default:\(uuid):1" }

    private func open(_ url: URL) throws -> OpaquePointer {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.appendingPathComponent("store.sqlite").path, &db), SQLITE_OK)
        try execute(db, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;")
        return try XCTUnwrap(db)
    }

    private func execute(_ db: OpaquePointer?, _ sql: String) throws {
        guard let db, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "Fixture", code: 1)
        }
    }

    override func setUpWithError() throws {
        server = try open(root.appendingPathComponent("default/server"))
        worker = try open(workerPath)
        try execute(server, """
            CREATE TABLE "pi.sessions.store:pi.sessions.agents"
                (agentThing, session, createdAt, main, answeredAt, pending);
            CREATE TABLE "pi.things.store:pi.things.workspaces" (workspace, name, archived, kind);
            CREATE TABLE "pi.sessions.store:pi.sessions.conversations"
                (agentThing, conversation, subagent, archived, name, lastActivityAt, run, model, location);
            INSERT INTO "pi.sessions.store:pi.sessions.agents" VALUES ('a','\(uuid)',1780000000000,'1',NULL,1);
            INSERT INTO "pi.things.store:pi.things.workspaces" VALUES ('\(uuid)','Project',0,'pi.sessions.session');
            INSERT INTO "pi.sessions.store:pi.sessions.conversations" VALUES
                ('a','1',0,0,'Main',1780000002000,'{"kind":"idle"}',
                  '{"model":"gpt-6.3-astra","thinking":"high"}','{"folder":"/tmp/project"}'),
                ('a','8',1,0,'Reviewer',1780000002000,'{"kind":"idle"}',NULL,NULL);
            """)
        try execute(worker, """
            CREATE TABLE "pi.harness.durable:entries" (id INTEGER PRIMARY KEY, conversation_id, record);
            INSERT INTO "pi.harness.durable:entries" VALUES
              (3,1,'{"kind":"pi.harness.input","model":[{"role":"user","timestamp":1780000000000,"content":"private body"}]}'),
              (4,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000000500,"model":"gpt-6.3-astra","stopReason":"toolUse",
                     "usage":{"input":5,"cacheRead":15,"cacheWrite":3,"output":4,"totalTokens":27}}]}'),
              (6,1,'{"kind":"pi.tool-result","model":[{"role":"toolResult","timestamp":1780000000600,"toolName":"codemode",
                     "details":{"calls":[{"name":"read","args":"private args"}]}}]}'),
              (9,8,'{"kind":"pi.harness.input","data":{"author":{"kind":"conversation","conversation":"1","name":"Main","main":true}},
                     "model":[{"role":"user","timestamp":1780000001000}]}'),
              (12,8,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000001500,"model":"gpt-6.3-astra","stopReason":"stop",
                     "usage":{"input":2,"cacheRead":0,"cacheWrite":0,"output":2},"content":[{"type":"text","text":"private reply"}]}]}');
            """)
    }

    override func tearDownWithError() throws {
        sqlite3_close(worker)
        sqlite3_close(server)
        try FileManager.default.removeItem(at: root)
    }

    private func run(_ kind: String, conversation: String = "1") throws {
        try execute(server, """
            UPDATE "pi.sessions.store:pi.sessions.conversations"
            SET run='{"kind":"\(kind)","work":{"startedAt":1780000003000,"step":{"names":["bash"]}}}',
                lastActivityAt=1780000004000 WHERE conversation='\(conversation)';
            """)
    }

    @MainActor
    func testLiveTaskUsesOneCardAndNeverTreatsPendingAsApproval() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "autoExpand")
        defaults.set(true, forKey: "piRoamAutoDetect")
        let model = AppModel(defaults: defaults)
        defer { model.shutdown() }
        let source = PiRoamSource(root: root)
        let initial = source.poll(includeUsage: false, now: now)
        XCTAssertTrue(initial.bootstrap && initial.events.isEmpty && source.sessions.isEmpty)
        XCTAssertEqual(initial.state, .ready)
        try run("busy")
        try run("busy", conversation: "8")
        let update = source.poll(includeUsage: false, now: now)
        XCTAssertEqual(update.events.map(\.kind), [.subagentStarted, .working])
        model.receiveRoam(update)
        let session = try XCTUnwrap(model.store.sessions[sessionID])
        XCTAssertEqual(model.store.sessions.count, 1)
        XCTAssertEqual(session.title, "Project")
        XCTAssertEqual(session.provider, "pi-roam")
        XCTAssertEqual(session.status, .working)
        XCTAssertEqual(session.projectPath, "/tmp/project")
        XCTAssertEqual(session.currentTool, "bash")
        XCTAssertEqual(session.modelName, "gpt-6.3-astra")
        XCTAssertEqual(session.turnID, "3")
        XCTAssertEqual(session.usage?.inputTokens, 23)
        XCTAssertEqual(session.subagents.first?.name, "Reviewer")
        XCTAssertEqual(SessionDestination.resolve(session), .application("com.earendil.pi-roam"))
        XCTAssertTrue(source.poll(includeUsage: false, now: now).events.isEmpty)
        try run("idle")
        model.receiveRoam(source.poll(includeUsage: false, now: now))
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .working)
        try run("idle", conversation: "8")
        model.receiveRoam(source.poll(includeUsage: false, now: now))
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .completed)
        XCTAssertEqual(model.store.sessions[sessionID]?.subagents.first?.status, .completed)
        XCTAssertTrue(model.pending.isEmpty)
        try run("busy")
        model.receiveRoam(source.poll(includeUsage: false, now: now))
        try run("failed")
        model.receiveRoam(source.poll(includeUsage: false, now: now))
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .failed)
        defaults.set(false, forKey: "piRoamAutoDetect")
        model.receiveRoam(PiRoamUpdate(state: .disabled))
        XCTAssertNil(model.store.sessions[sessionID])
    }

    @MainActor
    func testOnlyOwnerQuestionsAreSurfacedAndExpirationDoesNotNeedAWALWrite() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "autoExpand")
        defaults.set(true, forKey: "piRoamAutoDetect")
        let model = AppModel(defaults: defaults)
        defer { model.shutdown() }
        let question = UUID().uuidString
        let approval = UUID().uuidString
        try execute(server, """
            CREATE TABLE "pi.things.store:pi.things.owner" (person);
            CREATE TABLE "pi.things.store:pi.things.requests" (request, session, attentionAt, type, closedAt, expiresAt, outcome);
            CREATE TABLE "pi.things.store:pi.things.request-addressees" (request, person, closed, eligible, respondedAt, reply);
            INSERT INTO "pi.things.store:pi.things.owner" VALUES ('local');
            INSERT INTO "pi.things.store:pi.things.requests" VALUES
                ('\(question)','\(uuid)','\(uuid)','pi.things.question',0,1780000012000,'null'),
                ('\(approval)','\(uuid)','\(uuid)','pi.things.elevation',0,1780000020000,'null');
            INSERT INTO "pi.things.store:pi.things.request-addressees" VALUES
                ('\(question)','other',0,1,NULL,'null'), ('\(approval)','local',0,0,NULL,'null');
            """)
        let source = PiRoamSource(root: root)
        XCTAssertTrue(source.poll(includeUsage: false, now: now).events.isEmpty)
        try execute(server, #"UPDATE "pi.things.store:pi.things.request-addressees" SET person='local', eligible=1"#)
        model.receiveRoam(source.poll(includeUsage: false, now: now))
        XCTAssertEqual(model.attentionIdentity(sessionID), question)
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .waiting)
        XCTAssertTrue(model.pending.isEmpty)
        XCTAssertTrue(model.interactions(for: sessionID).isEmpty)
        model.receiveRoam(source.poll(includeUsage: false, now: now.addingTimeInterval(3)))
        XCTAssertEqual(model.attentionIdentity(sessionID), approval)
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .approval)
        XCTAssertTrue(model.pending.isEmpty)
        try run("busy")
        try execute(server, #"UPDATE "pi.things.store:pi.things.request-addressees" SET respondedAt=1780000014000"#)
        model.receiveRoam(source.poll(includeUsage: false, now: now.addingTimeInterval(4)))
        XCTAssertNil(model.attentionIdentity(sessionID))
        XCTAssertEqual(model.store.sessions[sessionID]?.status, .working)
    }

    @MainActor
    func testVisibleTextPersistsThroughToolsAndClearsForTheNextTurn() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "piRoamAutoDetect")
        let model = AppModel(defaults: defaults)
        defer { model.shutdown() }
        let source = PiRoamSource(root: root)
        try run("busy")
        try execute(server, """
            UPDATE "pi.sessions.store:pi.sessions.conversations"
            SET location='{"folder":"/Users/sample/Library/Application Support/Pi/scratch/\(uuid)"}'
            WHERE conversation='1';
            """)
        model.receiveRoam(source.poll(includeUsage: false, now: now))
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
             (14,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000004000,
               "content":[{"type":"thinking","thinking":"PRIVATE"},{"type":"text","text":"First line"},
               {"type":"toolCall","arguments":{"text":"PRIVATE"}},{"type":"text","text":"Next line token=PRIVATE"}]}]}'),
             (15,1,'{"kind":"pi.tool-result","model":[{"role":"toolResult","timestamp":1780000005000,"toolName":"bash",
               "content":[{"type":"text","text":"PRIVATE output"}]}]}'),
             (16,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000006000,
               "content":[{"type":"thinking","thinking":"PRIVATE"},{"type":"toolCall","text":"PRIVATE"}]}]}'),
             (17,8,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000007000,
               "content":[{"type":"text","text":"Review completed."}]}]}');
            """)
        // The worker can write a reply before the server's next progress report.
        let preview = source.poll(includeUsage: false, now: now)
        model.receiveRoam(preview)
        let session = try XCTUnwrap(model.store.sessions[sessionID])
        let card = SessionCardContent(session: session)
        XCTAssertEqual(card.message, "First line\nNext line token=[redacted]")
        XCTAssertEqual(card.summary, "First line Next line token=[redacted]")
        XCTAssertNil(card.projectName)
        XCTAssertEqual(session.currentTool, "bash")
        XCTAssertEqual(model.piRoamChildReplies[sessionID]?["8"], "Review completed.")
        XCTAssertTrue(source.poll(includeUsage: false, now: now).events.isEmpty)
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
             (18,1,'{"kind":"pi.harness.input","model":[{"role":"user","timestamp":1780000008000,"content":"PRIVATE input"}]}');
            """)
        model.receiveRoam(source.poll(includeUsage: false, now: now))
        let next = try XCTUnwrap(model.store.sessions[sessionID])
        XCTAssertNil(SessionCardContent(session: next).summary)
        XCTAssertNil(model.piRoamChildReplies[sessionID]?["8"])
        XCTAssertEqual(next.turnID, "18")
        model.dismiss(sessionID)
        XCTAssertNil(model.piRoamChildReplies[sessionID])
    }

    private func workspace() throws -> PiRoamWorkspace {
        let profiles = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let profile = try XCTUnwrap(profiles.first { $0.lastPathComponent == "default" })
        let db = try XCTUnwrap(PiRoamDatabase(directory: profile.appendingPathComponent("server")))
        return try XCTUnwrap(PiRoamWorkspace.load(db, profile: profile, now: now).values.first)
    }

    func testInternalInputsKeepTaskReplyAndToolOnTheOriginalTurn() throws {
        try run("busy")
        let source = try workspace()
        try execute(worker, #"""
            INSERT INTO "pi.harness.durable:entries" VALUES
              (14,1,'{"kind":"pi.harness.input","data":{"author":{"kind":"person","person":"p1","name":"Name"},
                     "chat":{"messages":1},"mentions":[{"blocks":2}]},"model":[{"role":"user","timestamp":1780000003000,
                     "content":[{"type":"text","text":"<sender kind=\"person\" person=\"p1\" name=\"Name\"/>"},
                     {"type":"text","text":"<chat>PRIVATE</chat>"},{"type":"text","text":"Review the change token=PRIVATE"},
                     {"type":"text","text":"<mention>PRIVATE</mention>"},{"type":"image","data":"PRIVATE"}]}]}'),
              (15,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000004000,
                     "content":[{"type":"text","text":"Checking the changes"}],
                     "usage":{"input":2,"output":3,"cacheRead":0,"cacheWrite":0}}]}'),
              (16,1,'{"kind":"pi.tool-result","model":[{"role":"toolResult","timestamp":1780000005000,"toolName":"codemode",
                     "details":{"calls":[{"name":"read"},{"name":"edit"}]}}]}');
            """#)
        var usage = PiRoamUsage()
        XCTAssertTrue(try usage.refresh(source))
        XCTAssertNil(usage.currentTask(for: 1))
        try usage.refreshReplies(live: true, started: source.root?.started)
        XCTAssertEqual(usage.currentTask(for: 1), "Review the change token=[redacted]")
        XCTAssertNil(usage.currentTask(for: 8))
        XCTAssertEqual(usage.lastTool(for: 1), "edit")
        XCTAssertEqual(usage.replies[1], "Checking the changes")
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (17,1,'{"kind":"pi.compaction","model":[{"role":"user","timestamp":1780000006000,"content":"PRIVATE"}]}'),
              (18,1,'{"kind":"pi.reset","model":[{"role":"user","timestamp":1780000007000,"content":"PRIVATE"}]}'),
              (19,1,'{"kind":"pi.user","model":[{"role":"user","timestamp":1780000008000,"content":"PRIVATE"}]}'),
              (20,1,'{"kind":"pi.harness.input","data":{"author":{"kind":"conversation","conversation":"8","name":"Reviewer"}},
                     "model":[{"role":"user","timestamp":1780000009000}]}'),
              (21,1,'{"kind":"pi.harness.input","data":{"author":{"kind":"subagent","conversation":"8","name":"Reviewer","outcome":"answered"}},
                     "model":[{"role":"user","timestamp":1780000010000,"content":[{"type":"text","text":"PRIVATE report"}]}]}');
            """)
        XCTAssertFalse(try usage.refresh(source))
        try usage.refreshReplies(live: true, started: now)
        XCTAssertEqual(usage.turns[1], "14")
        XCTAssertEqual(usage.replies[1], "Checking the changes")
        XCTAssertEqual(usage.currentTask(for: 1), "Review the change token=[redacted]")
        XCTAssertEqual(usage.lastTool(for: 1), "edit")
        let saved = String(decoding: try JSONEncoder().encode(usage.sessions), as: UTF8.self)
        XCTAssertFalse(saved.contains("Review the change") || saved.contains("PRIVATE"))
        try usage.refreshReplies(live: false, started: nil)
        XCTAssertNil(usage.currentTask(for: 1))
        XCTAssertTrue(usage.replies.isEmpty)
    }

    func testTaskPreviewIsBoundedAndNeverGuessesFromUnrecognizedBlocks() throws {
        var usage = PiRoamUsage()
        let source = try workspace()
        let sender = #"{"type":"text","text":"<sender kind=\"person\" person=\"p1\" name=\"Name\"/>"}"#
        let text = #"{"type":"text","text":"PRIVATE"}"#
        let cases = [
            ("person", "", "[\(sender),{\"type\":\"text\",\"text\":\"\(String(repeating: "x", count: 900))\"}]"),
            ("agent", "", "[\(sender),\(text)]"),
            ("person", "", "[\(text),\(text)]"),
            ("person", "", "[\(sender),\(text),\(text)]"),
            ("person", #", "chat":{"messages":1}"#, "[\(sender),\(text),\(text)]"),
            ("person", #", "mentions":[{"blocks":1}]"#, "[\(sender),\(text)]"),
            ("person", #", "mentions":[{"blocks":"bad"}]"#, "[\(sender),\(text)]"),
            ("person", "", "\"PRIVATE\"")
        ]
        for (index, item) in cases.enumerated() {
            try execute(worker, """
                INSERT INTO "pi.harness.durable:entries" VALUES
                  (\(index + 20),1,'{"kind":"pi.harness.input","data":{"author":{"kind":"\(item.0)"}\(item.1)},
                       "model":[{"role":"user","timestamp":1780000005000,"content":\(item.2)}]}');
                """)
            XCTAssertTrue(try usage.refresh(source))
            try usage.refreshReplies(live: true, started: nil)
            XCTAssertNil(usage.lastTool(for: 1))
            if index == 0 { XCTAssertEqual(usage.currentTask(for: 1)?.count, 240) }
            else { XCTAssertNil(usage.currentTask(for: 1), "case \(index)") }
        }
    }

    func testPromptFilterChecksFirstAndCurrentPersonInputBeforePreviewTruncation() throws {
        let prefix = String(repeating: "a", count: 4095) + "b"
        func input(_ id: Int, _ body: String) throws {
            try execute(worker, #"""
                INSERT INTO "pi.harness.durable:entries" VALUES
                  (\#(id),1,'{"kind":"pi.harness.input","data":{"author":{"kind":"person","person":"p1","name":"Name"}},
                    "model":[{"role":"user","timestamp":1780000004000,"content":[
                      {"type":"text","text":"<sender kind=\"person\" person=\"p1\" name=\"Name\"/>"},
                      {"type":"text","text":"\#(body)"}]}]}');
                """#)
        }
        try execute(worker, """
            DELETE FROM "pi.harness.durable:entries";
            INSERT INTO "pi.harness.durable:entries" VALUES
              (13,1,'{"kind":"pi.compaction","model":[{"role":"user","timestamp":1780000003000}]}');
            """)
        var usage = PiRoamUsage()
        let filter = SessionFilter(promptPrefixes: prefix)
        try input(14, prefix.uppercased() + " PRIVATE")
        XCTAssertTrue(try usage.refresh(workspace()))
        XCTAssertTrue(usage.isBlocked(by: filter))
        XCTAssertFalse(usage.isBlocked(by: SessionFilter(promptPrefixes: prefix.dropLast() + "c")))
        XCTAssertNil(usage.currentTask(for: 1))
        try execute(server, #"UPDATE "pi.things.store:pi.things.workspaces" SET name='Renamed'"#)
        try input(15, "New task")
        XCTAssertTrue(try usage.refresh(workspace()))
        XCTAssertTrue(usage.isBlocked(by: filter))
        XCTAssertTrue(usage.isBlocked(by: SessionFilter(promptPrefixes: "new task")))
        XCTAssertFalse(usage.isBlocked(by: SessionFilter(promptPrefixes: "different")))
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (16,1,'{"kind":"pi.harness.input","data":{"author":{"kind":"person"}},
                      "model":[{"role":"user","timestamp":1780000005000,"content":"PRIVATE"}]}');
            """)
        XCTAssertTrue(try usage.refresh(workspace()))
        XCTAssertTrue(usage.isBlocked(by: SessionFilter(promptPrefixes: "different")))
        XCTAssertFalse(usage.isBlocked(by: SessionFilter()))
        XCTAssertNil(usage.currentTask(for: 1))
    }

    func testFinalAnswerBeforeCatalogIdleMatchesColdReplay() throws {
        try run("busy")
        var usage = PiRoamUsage()
        XCTAssertTrue(try usage.refresh(workspace()))
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (14,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000006000,"stopReason":"stop",
                      "usage":{"input":3,"output":1,"cacheRead":0,"cacheWrite":0}}]}');
            """)
        XCTAssertTrue(try usage.refresh(workspace()))
        XCTAssertEqual(usage.sessions[1]?.turnInfo?["3"]?.status, .working)
        try run("idle")
        let idle = try workspace()
        XCTAssertTrue(try usage.refresh(idle))
        XCTAssertEqual(usage.sessions[1]?.turnInfo?["3"]?.status, .completed)
        var replay = PiRoamUsage()
        XCTAssertTrue(try replay.refresh(idle))
        XCTAssertEqual(usage.sessions, replay.sessions)
    }

    func testProgressDoesNotInvalidateUsageAndNamesAreSanitized() throws {
        try run("busy")
        let source = PiRoamSource(root: root)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        try execute(server, """
            UPDATE "pi.sessions.store:pi.sessions.conversations"
            SET run='{"kind":"busy","work":{"startedAt":1780000003000,"step":{"kind":"tools","names":["read"]}}}',
                lastActivityAt=1780000008000 WHERE conversation='1';
            """)
        let progress = source.poll(includeUsage: true, now: now)
        XCTAssertFalse(progress.usageChanged)
        XCTAssertEqual(progress.events.last?.kind, .working)
        XCTAssertEqual(try workspace().root?.step, "tools")
        try execute(server, """
            UPDATE "pi.things.store:pi.things.workspaces" SET name='Project token=PRIVATE';
            UPDATE "pi.sessions.store:pi.sessions.conversations" SET name='Reviewer password=PRIVATE' WHERE conversation='8';
            """)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        XCTAssertEqual(Set(source.sessions.map(\.title)), ["Project token=[redacted]", "Reviewer password=[redacted]"])
        try run("failed")
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        XCTAssertEqual(source.sessions.first { $0.parentID == nil }?.turnInfo?["3"]?.status, .failed)
    }

    func testChildCanRegisterBeforeOrAfterItsFirstWorkerWrite() throws {
        let source = PiRoamSource(root: root)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        func register(_ number: Int) throws {
            try execute(server, """
                INSERT INTO "pi.sessions.store:pi.sessions.conversations" VALUES
                  ('a','\(number)',1,0,'Child',1780000002000,'{"kind":"idle"}',NULL,NULL);
                """)
        }
        try register(9)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (14,9,'{"kind":"pi.harness.input","data":{"author":{"kind":"conversation","conversation":"1"}},"model":[{"role":"user","timestamp":1780000004000}]}'),
              (15,10,'{"kind":"pi.harness.input","data":{"author":{"kind":"conversation","conversation":"9"}},"model":[{"role":"user","timestamp":1780000005000}]}'),
              (16,10,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000006000,"usage":{"input":3,"output":1,"cacheRead":0,"cacheWrite":0}}]}'),
              (17,1,'{"kind":"pi.harness.input","model":[{"role":"user","timestamp":1780000007000}]}');
            """)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        XCTAssertEqual(source.sessions.count, 3)
        try register(10)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        let tasks = TaskUsageIndex(sessions: source.sessions).tasks
        XCTAssertEqual(source.sessions.count, 4)
        XCTAssertEqual(tasks.first { $0.turnID == "3" }?.counts?.total, 35)
        XCTAssertNil(tasks.first { $0.turnID == "17" }?.counts)
        XCTAssertEqual(tasks.count, 2)
    }

    func testLongReplyIsNotRepeatedInActivity() throws {
        let reply = String(repeating: "Text ", count: 250)
        let activity = try XCTUnwrap(SessionActivity(AgentEvent(sessionID: "demo", provider: "pi-roam", kind: .working, message: reply)))
        XCTAssertTrue(activity.repeats(reply))
        XCTAssertFalse(activity.repeats("Other message"))
    }

    func testRestoreOnlyRecentAnswersWithoutNotificationOrTranscriptInUsage() throws {
        try execute(server, #"UPDATE "pi.sessions.store:pi.sessions.agents" SET answeredAt=1780000008000"#)
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
             (13,1,'{"kind":"pi.assistant","model":[{"role":"assistant","timestamp":1780000008000,"stopReason":"stop",
               "content":[{"type":"text","text":"The latest public reply."}]}]}');
            """)
        let source = PiRoamSource(root: root)
        let initial = source.poll(includeUsage: true, now: now)
        XCTAssertTrue(initial.bootstrap)
        XCTAssertEqual(initial.events.last?.kind, .completed)
        XCTAssertEqual(initial.events.last?.message, "The latest public reply.")
        XCTAssertTrue(source.poll(includeUsage: true, now: now).events.isEmpty)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(source.sessions), as: UTF8.self).contains("public reply"))
        let expired = PiRoamSource(root: root)
        XCTAssertTrue(expired.poll(includeUsage: true, now: now.addingTimeInterval(601)).events.isEmpty)
    }

    func testBootstrapStopsArchivesAndQuickTurns() throws {
        let source = PiRoamSource(root: root)
        try run("busy")
        let initial = source.poll(includeUsage: false, now: now)
        XCTAssertTrue(initial.bootstrap)
        XCTAssertEqual(initial.events.map(\.kind), [.working])
        try run("stopped")
        let stopped = source.poll(includeUsage: false, now: now)
        XCTAssertEqual(stopped.dismissed, [sessionID])
        XCTAssertTrue(stopped.events.isEmpty)
        try run("idle")
        try execute(server, #"UPDATE "pi.sessions.store:pi.sessions.agents" SET answeredAt=1780000008000"#)
        XCTAssertEqual(source.poll(includeUsage: false, now: now).events.map(\.kind), [.completed])
        XCTAssertTrue(source.poll(includeUsage: false, now: now).events.isEmpty)
        try execute(server, #"UPDATE "pi.things.store:pi.things.workspaces" SET archived=1"#)
        let archived = source.poll(includeUsage: true, now: now)
        XCTAssertEqual(archived.dismissed, [sessionID])
        XCTAssertTrue(archived.events.isEmpty)
        XCTAssertEqual(source.sessions.count, 2)
    }

    func testWorkerReplayDistinctTasksNestedToolsAndCacheBuckets() throws {
        let source = PiRoamSource(root: root)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        let parent = try XCTUnwrap(source.sessions.first { $0.parentID == nil })
        XCTAssertEqual(parent.counts, TokenCounts(input: 23, output: 4, cached: 15, cacheWrite: 3))
        XCTAssertEqual(source.sessions.first { $0.parentID != nil }?.parentID, parent.id)
        let initial = TaskUsageIndex(sessions: source.sessions).tasks
        XCTAssertEqual(initial.count, 1)
        let task = try XCTUnwrap(initial.first)
        XCTAssertEqual(task.counts?.total, 31)
        XCTAssertEqual(task.requestCount, 2)
        XCTAssertFalse(task.partial)
        let scope = ActivityScope(task: task)
        var activity = UsageActivity()
        source.addActivity(scope, to: &activity)
        var reader = ActivityReader(scope: scope, live: activity)
        let result = reader.read([])
        XCTAssertFalse(result.partial)
        XCTAssertEqual(result.calls, 2)
        XCTAssertEqual(result.tools, ["codemode": 1, "read": 1])
        XCTAssertEqual(result.replies, 1)
        let saved = String(decoding: try JSONEncoder().encode(source.sessions), as: UTF8.self)
        XCTAssertFalse(saved.contains("private"))
        XCTAssertFalse(source.poll(includeUsage: true, now: now).usageChanged)
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES
              (20,1,'{"model":[{"role":"user","timestamp":1780000005000}]}'),
              (21,8,'{"data":{"author":{"conversation":"1"}},"model":[{"role":"user","timestamp":1780000006000}]}'),
              (23,8,'{"model":[{"role":"assistant","timestamp":1780000007000,"usage":{"input":10,"output":1,"cacheRead":0,"cacheWrite":0}}]}');
            """)
        XCTAssertTrue(source.poll(includeUsage: true, now: now).usageChanged)
        let tasks = TaskUsageIndex(sessions: source.sessions).tasks
        XCTAssertEqual(tasks.count, 2)
        XCTAssertEqual(tasks.first { $0.turnID == "3" }?.counts?.total, 31)
        XCTAssertEqual(tasks.first { $0.turnID == "20" }?.counts?.total, 11)
        _ = source.poll(includeUsage: false, now: now)
        XCTAssertTrue(source.sessions.isEmpty)
        _ = source.poll(includeUsage: true, now: now)
        XCTAssertEqual(TaskUsageIndex(sessions: source.sessions).tasks, tasks)
    }

    func testBrokenEntryIsMarkedPartialAndLaterRequestsAreStillCounted() throws {
        try execute(worker, """
            INSERT INTO "pi.harness.durable:entries" VALUES (14,1,'{bad'),
             (15,1,'{"model":[{"role":"assistant","timestamp":1780000009000,"usage":{"input":2,"cacheRead":0,"cacheWrite":0,"output":3}}]}');
            """)
        let source = PiRoamSource(root: root)
        XCTAssertEqual(source.poll(includeUsage: true, now: now).state, .ready)
        let parent = try XCTUnwrap(source.sessions.first { $0.parentID == nil })
        XCTAssertTrue(parent.partial)
        XCTAssertEqual(parent.counts?.total, 32)
    }

    func testUnreadableStoreDoesNotReportSuccessAndRecoversAfterRotation() throws {
        try run("busy")
        let source = PiRoamSource(root: root)
        XCTAssertEqual(source.poll(includeUsage: false, now: now).events.last?.kind, .working)
        try execute(server, #"ALTER TABLE "pi.sessions.store:pi.sessions.agents" RENAME TO held"#)
        let unavailable = source.poll(includeUsage: false, now: now.addingTimeInterval(2))
        XCTAssertTrue(unavailable.dismissed.isEmpty && unavailable.events.isEmpty)
        XCTAssertEqual(unavailable.state, .unavailable)
        let timeout = source.poll(includeUsage: false, now: now.addingTimeInterval(46))
        XCTAssertEqual(timeout.dismissed, [sessionID])
        XCTAssertTrue(timeout.events.isEmpty)
        try execute(server, #"ALTER TABLE held RENAME TO "pi.sessions.store:pi.sessions.agents""#)
        let restored = source.poll(includeUsage: false, now: now.addingTimeInterval(48))
        XCTAssertEqual(restored.state, .ready)
        XCTAssertEqual(restored.events.map(\.kind), [.working])
    }

    func testClosedWorkerDoesNotCreateSidecarsOrFollowLinks() throws {
        var persist: Int32 = 0
        XCTAssertEqual(sqlite3_file_control(worker, "main", SQLITE_FCNTL_PERSIST_WAL, &persist), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(worker), SQLITE_OK)
        worker = nil
        let manager = FileManager.default
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: workerPath.path), ["store.sqlite"])
        let source = PiRoamSource(root: root)
        XCTAssertEqual(source.poll(includeUsage: true, now: now).state, .ready)
        XCTAssertEqual(source.sessions.count, 2)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: workerPath.path), ["store.sqlite"])
        let moved = root.appendingPathComponent("other")
        try manager.moveItem(at: workerPath, to: moved)
        try manager.createSymbolicLink(at: workerPath, withDestinationURL: moved)
        let another = PiRoamSource(root: root)
        _ = another.poll(includeUsage: true, now: now)
        XCTAssertTrue(another.sessions.isEmpty)
    }
}
