import CoreServices
import Foundation
import XCTest
@testable import SINotch

final class PiSessionObserverTests: XCTestCase {
    private let sessionID = "11111111-1111-4111-8111-111111111111"

    private func fixture() throws -> (root: URL, file: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("si-notch-pi-observer-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("--Users-example-work--", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (root, folder.appendingPathComponent("2026-test_\(sessionID).jsonl"))
    }

    private func line(_ type: String, _ fields: [String: Any], at date: Date = Date()) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var object = fields
        object["type"] = type
        object["timestamp"] = formatter.string(from: date)
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(10)
        return data
    }

    private func header(at date: Date = Date()) throws -> Data {
        try line("session", ["version": 3, "id": sessionID, "cwd": "/tmp/example-project"], at: date)
    }

    private func message(_ role: String, id: String, stopReason: String? = nil,
                         secret: String = "PRIVATE_PROMPT", at date: Date = Date()) throws -> Data {
        var payload: [String: Any] = ["role": role, "content": secret]
        if let stopReason { payload["stopReason"] = stopReason }
        if role == "assistant" { payload["model"] = "fixture-model"; payload["thinkingLevel"] = "high" }
        return try line("message", ["id": id, "parentId": NSNull(), "message": payload], at: date)
    }

    private func append(_ data: Data, to file: URL) throws {
        if !FileManager.default.fileExists(atPath: file.path) { try data.write(to: file); return }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    private func toolUse(_ id: String, calls: [(String, String)]) throws -> Data {
        let blocks: [[String: Any]] = calls.map { key, name in
            ["type": "toolCall", "id": key, "name": name, "arguments": ["path": "PRIVATE_ARGUMENT"]]
        }
        return try line("message", ["id": id, "message": ["role": "assistant", "stopReason": "toolUse", "content": blocks]])
    }

    private func toolResult(_ id: String, call: String) throws -> Data {
        try line("message", ["id": id, "message": ["role": "toolResult", "toolCallId": call, "content": "PRIVATE_OUTPUT"]])
    }

    func testToolResultsClearOnlyMatchingCallsAndKeepPayloadsPrivate() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try append(header(), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root, includeContent: true)
        var metadata = PiSessionScanner(sessionsRoot: f.root)
        _ = scanner.poll()
        _ = metadata.poll()
        try append(toolUse("calls", calls: [("a", "read"), ("b|item", "edit")]), to: f.file)
        try append(toolResult("foreign", call: "other"), to: f.file)
        try append(toolResult("second", call: "b|item"), to: f.file)
        try append(toolResult("first", call: "a"), to: f.file)
        let events = scanner.poll().map(\.event)
        XCTAssertEqual(events.map(\.kind), [.working, .working, .working, .working])
        XCTAssertEqual(events.map(\.toolName), ["edit", "edit", "read", nil])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(events), as: UTF8.self).contains("PRIVATE_"))
        XCTAssertEqual(metadata.poll().map(\.event.toolName), [nil, nil, nil, nil])
    }

    func testToolIsClearedByNewTurnCompletionUnidentifiedResultAndSilence() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try append(header(), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root, includeContent: true)
        _ = scanner.poll()
        try append(toolUse("first", calls: [("a", "read")]), to: f.file)
        try append(message("user", id: "new-user"), to: f.file)
        try append(toolUse("second", calls: [("b", "edit")]), to: f.file)
        try append(message("assistant", id: "completed", stopReason: "stop"), to: f.file)
        try append(toolUse("third", calls: [("c", "read")]), to: f.file)
        try append(message("toolResult", id: "unidentified"), to: f.file)
        try append(toolUse("fourth", calls: [("d", "edit")]), to: f.file)
        XCTAssertEqual(scanner.poll().map(\.event.toolName), ["read", nil, "edit", nil, "read", nil, "edit"])
        let idle = scanner.poll(now: Date().addingTimeInterval(scanner.silenceInterval + 1))
        XCTAssertEqual(idle.map(\.event.kind), [.sessionStarted])
        XCTAssertNil(idle.first?.event.toolName)
    }

    func testRichLocalSessionUsesTaskAndAssistantText() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date()
        try append(header(at: now), to: f.file)
        try append(message("user", id: "user1", secret: "Fix the notch layout token=private-key", at: now), to: f.file)
        try append(message("assistant", id: "answer1", stopReason: "stop", secret: "Layout fixed; checks passed", at: now), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root, includeContent: true)
        let events = scanner.poll(now: now)
        XCTAssertEqual(events.first?.event.title, "Fix the notch layout token=[redacted]")
        XCTAssertEqual(events.first?.event.message, "Layout fixed; checks passed")
        XCTAssertEqual(events.first?.event.firstPrompt, events.first?.event.title)
    }

    func testFreshIncompleteBootstrapIsIdleThenIncrementalLifecycleIsAccurate() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date()
        try append(header(at: now), to: f.file)
        try append(message("user", id: "user1", at: now), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        let bootstrap = scanner.poll(now: now)
        XCTAssertEqual(bootstrap.map(\.event.kind), [.sessionStarted])
        XCTAssertEqual(bootstrap.first?.isBootstrap, true)
        XCTAssertEqual(bootstrap.first?.event.sessionID, sessionID)
        XCTAssertEqual(bootstrap.first?.event.projectPath, "/tmp/example-project")
        XCTAssertNil(bootstrap.first?.event.message)
        XCTAssertNil(bootstrap.first?.event.firstPrompt)
        XCTAssertTrue(scanner.poll(now: now).isEmpty)

        try append(message("assistant", id: "toolcall1", stopReason: "toolUse",
                           secret: "PRIVATE_TOOL_ARGS", at: now.addingTimeInterval(1)), to: f.file)
        let working = scanner.poll(now: now.addingTimeInterval(1))
        XCTAssertEqual(working.map(\.event.kind), [.working])
        XCTAssertEqual(working.first?.event.modelName, "fixture-model")
        XCTAssertEqual(working.first?.event.reasoningEffort, "high")
        XCTAssertNil(working.first?.event.toolName)
        try append(message("toolResult", id: "result1", secret: "PRIVATE_TOOL_OUTPUT",
                           at: now.addingTimeInterval(2)), to: f.file)
        XCTAssertEqual(scanner.poll(now: now.addingTimeInterval(2)).map(\.event.kind), [.working])
        try append(message("assistant", id: "final1", stopReason: "stop",
                           secret: "PRIVATE_LAST_RESULT", at: now.addingTimeInterval(3)), to: f.file)
        let completed = scanner.poll(now: now.addingTimeInterval(3))
        XCTAssertEqual(completed.map(\.event.kind), [.completed])
        for observation in bootstrap + working + completed {
            XCTAssertNil(observation.event.message)
            XCTAssertNil(observation.event.firstPrompt)
            XCTAssertNoThrow(try observation.event.validate())
            let encoded = String(data: try JSONEncoder().encode(observation.event), encoding: .utf8)!
            XCTAssertFalse(encoded.contains("PRIVATE_"))
            XCTAssertTrue(observation.event.id?.hasPrefix("pi-file:") == true)
        }
    }

    func testRecentCompletedBootstrapDoesNotPretendWorkingAndOldHistoryIgnored() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date()
        try append(header(at: now), to: f.file)
        try append(message("user", id: "user1", at: now), to: f.file)
        try append(message("assistant", id: "final1", stopReason: "stop", at: now), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.completed])
        XCTAssertTrue(scanner.poll(now: now).isEmpty)

        let old = now.addingTimeInterval(-3600)
        let other = f.root.appendingPathComponent("--old-project--/old.jsonl")
        try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try append(header(at: old), to: other)
        try append(message("user", id: "old-user", at: old), to: other)
        var freshScanner = PiSessionScanner(sessionsRoot: f.root)
        XCTAssertEqual(freshScanner.poll(now: now).count, 1)
    }

    func testHookSuppressionAndSilenceIdle() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date()
        try append(header(at: now), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.sessionStarted])
        try append(message("user", id: "user1", at: now.addingTimeInterval(1)), to: f.file)
        XCTAssertEqual(scanner.poll(now: now.addingTimeInterval(1)).map(\.event.kind), [.working])
        XCTAssertEqual(scanner.poll(now: now.addingTimeInterval(3 * 60 + 2)).map(\.event.kind), [.sessionStarted])
        XCTAssertTrue(scanner.poll(now: now.addingTimeInterval(3 * 60 + 2)).isEmpty)
        try append(message("assistant", id: "toolcall1", stopReason: "toolUse",
                           at: now.addingTimeInterval(3 * 60 + 3)), to: f.file)
        XCTAssertTrue(scanner.poll(now: now.addingTimeInterval(3 * 60 + 3),
                                   suppressedSessionIDs: [sessionID]).isEmpty)
    }

    func testChangesCoalesceAndLossRequiresDiscovery() {
        var changes = PiSessionChanges()
        let file = "/tmp/--fixture--/test.jsonl"
        let modified = FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)
        changes.record(path: file + ".tmp", flags: modified)
        XCTAssertTrue(changes.isEmpty)
        for _ in 0..<100 { changes.record(path: file, flags: modified) }
        XCTAssertEqual(changes.paths?.count, 1)
        changes.record(path: "", flags: FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped))
        changes.record(path: file, flags: modified)
        XCTAssertNil(changes.paths)
        XCTAssertFalse(changes.isEmpty)
        changes.record(path: "", flags: FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged))
        XCTAssertTrue(changes.rootChanged)
        var moved = PiSessionChanges()
        moved.record(path: "/tmp/--fixture--", flags: FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir))
        XCTAssertNil(moved.paths)
    }

    func testChangedPathsCheckIndexWithoutDiscoveringOtherFilesUntilRecovery() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try append(header(), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        XCTAssertEqual(scanner.poll().count, 1)
        let sibling = f.file.deletingLastPathComponent().appendingPathComponent("sibling.jsonl")
        try append(line("session", ["version": 3, "id": "sibling"]), to: sibling)
        try append(message("user", id: "turn"), to: f.file)
        XCTAssertEqual(scanner.poll(changedPaths: [f.file]).map(\.event.kind), [.working])
        XCTAssertTrue(scanner.poll(changedPaths: []).isEmpty)
        XCTAssertEqual(scanner.poll().map(\.event.sessionID), ["sibling"])
        let replacement = try line("session", ["version": 3, "id": "replacement", "cwd": "/tmp/project"])
        try (replacement + message("user", id: "other")).write(to: f.file, options: .atomic)
        let reloaded = scanner.poll(changedPaths: [f.file])
        XCTAssertEqual(reloaded.map(\.event.sessionID), ["replacement"])
        XCTAssertTrue(reloaded.first?.isBootstrap == true)
        XCTAssertTrue(scanner.poll().isEmpty)
    }

    func testEventPathsCannotEscapeThroughParentSymlinksOrUnexpectedLayout() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let outside = try fixture()
        defer { try? FileManager.default.removeItem(at: outside.root) }
        try append(header(), to: outside.file)
        let project = f.file.deletingLastPathComponent()
        try FileManager.default.removeItem(at: project)
        try FileManager.default.createSymbolicLink(at: project, withDestinationURL: outside.file.deletingLastPathComponent())
        let flat = f.root.appendingPathComponent("flat.jsonl")
        try append(header(), to: flat)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        XCTAssertTrue(scanner.poll(changedPaths: [outside.file, f.file, flat]).isEmpty)
    }

    func testMissedEventsWithALargeAppendStillFinishAnExistingTurnOnce() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date()
        try append(header(at: now), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        _ = scanner.poll(now: now)
        try append(message("user", id: "start", at: now), to: f.file)
        XCTAssertEqual(scanner.poll(now: now, changedPaths: [f.file]).map(\.event.kind), [.working])
        var suppressed = scanner
        try append(Data(repeating: 65, count: 1_100_000) + Data([10]), to: f.file)
        try append(message("assistant", id: "done", stopReason: "stop", at: now.addingTimeInterval(1)), to: f.file)
        let later = now.addingTimeInterval(20)
        let result = scanner.poll(now: later, changedPaths: [])
        XCTAssertEqual(result.map(\.event.kind), [.completed])
        XCTAssertEqual(result.map(\.isBootstrap), [false])
        XCTAssertTrue(scanner.poll(now: later, changedPaths: [f.file]).isEmpty)
        XCTAssertTrue(suppressed.poll(now: later, suppressedSessionIDs: [sessionID], changedPaths: []).isEmpty)
    }

    func testIndexedSilenceDeadlineReschedulesAndFiresOnceWithoutFileEvents() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try append(header(at: now), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        _ = scanner.poll(now: now)
        XCTAssertNil(scanner.nextSilenceDeadline)
        try append(message("user", id: "start", at: now), to: f.file)
        _ = scanner.poll(now: now, changedPaths: [f.file])
        let first = try XCTUnwrap(scanner.nextSilenceDeadline)
        let later = now.addingTimeInterval(5)
        try append(message("toolResult", id: "more", at: later), to: f.file)
        _ = scanner.poll(now: later, changedPaths: [])
        XCTAssertEqual(scanner.nextSilenceDeadline, first.addingTimeInterval(5))
        XCTAssertTrue(scanner.poll(now: first, changedPaths: []).isEmpty)
        let idle = scanner.poll(now: first.addingTimeInterval(5), changedPaths: [])
        XCTAssertEqual(idle.map(\.event.kind), [.sessionStarted])
        XCTAssertNil(scanner.nextSilenceDeadline)
    }

    func testObserverWakesForAppendsBeforeSafetyCheck() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try append(header(), to: f.file)
        let ready = expectation(description: "bootstrap")
        let done = expectation(description: "completed")
        var working = 0
        let observer = PiSessionObserver(sessionsRoot: f.root, pollInterval: 20) { event, bootstrap in
            XCTAssertTrue(Thread.isMainThread)
            if bootstrap { ready.fulfill() }
            else if event.kind == .working { working += 1 }
            else if event.kind == .completed { done.fulfill() }
        }
        observer.start()
        defer { observer.stop() }
        wait(for: [ready], timeout: 5)
        try append(message("user", id: "turn"), to: f.file)
        try append(message("assistant", id: "answer", stopReason: "stop"), to: f.file)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(working, 1)
    }

    func testObserverReattachesAfterRootReplacementAndExpiresSilentWork() throws {
        let f = try fixture()
        let moved = f.root.appendingPathExtension("moved")
        defer {
            try? FileManager.default.removeItem(at: f.root)
            try? FileManager.default.removeItem(at: moved)
        }
        try append(header(), to: f.file)
        let ready = expectation(description: "initial root")
        let replaced = expectation(description: "replacement root")
        let working = expectation(description: "new stream")
        let idle = expectation(description: "silence timer without a write")
        let observer = PiSessionObserver(sessionsRoot: f.root, pollInterval: 0.25) { event, bootstrap in
            if event.sessionID == "replacement" {
                if bootstrap { replaced.fulfill() }
                else if event.kind == .working { working.fulfill() }
            } else if event.sessionID == "silent" {
                if event.id?.contains(":silence:") == true { idle.fulfill() }
            } else if bootstrap { ready.fulfill() }
        }
        observer.start()
        defer { observer.stop() }
        wait(for: [ready], timeout: 5)
        try FileManager.default.moveItem(at: f.root, to: moved)
        try FileManager.default.createDirectory(at: f.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try append(line("session", ["version": 3, "id": "replacement"]), to: f.file)
        wait(for: [replaced], timeout: 5)
        try append(message("user", id: "replacement-turn"), to: f.file)
        wait(for: [working], timeout: 5)
        let old = Date().addingTimeInterval(-179)
        let silent = f.file.deletingLastPathComponent().appendingPathComponent("silent.jsonl")
        let metadata = try line("session", ["version": 3, "id": "silent"], at: old)
        try append(metadata + message("user", id: "quiet", at: old), to: silent)
        wait(for: [idle], timeout: 5)
    }

    func testObserverRecoversWhenSessionsRootAppears() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let missing = f.root.appendingPathComponent("not-yet-created", isDirectory: true)
        let ready = expectation(description: "late bootstrap")
        let observer = PiSessionObserver(sessionsRoot: missing, pollInterval: 0.25) { _, bootstrap in
            if bootstrap { ready.fulfill() }
        }
        observer.start()
        defer { observer.stop() }
        let folder = missing.appendingPathComponent("--fixture--", isDirectory: true)
        let data = try header()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: folder.appendingPathComponent("late.jsonl"))
            } catch { XCTFail("Cannot create fixture: \(error)") }
        }
        wait(for: [ready], timeout: 5)
    }

    func testPartialLinesAndSymlinkAreIgnored() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date()
        try append(header(at: now), to: f.file)
        var scanner = PiSessionScanner(sessionsRoot: f.root)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.sessionStarted])
        let record = try message("user", id: "user1", at: now)
        try append(Data(record.prefix(record.count / 2)), to: f.file)
        XCTAssertTrue(scanner.poll(now: now).isEmpty)
        try append(Data(record.dropFirst(record.count / 2)), to: f.file)
        XCTAssertEqual(scanner.poll(now: now).map(\.event.kind), [.working])
        let link = f.file.deletingLastPathComponent().appendingPathComponent("linked.jsonl")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.file)
        var otherScanner = PiSessionScanner(sessionsRoot: f.root)
        XCTAssertEqual(otherScanner.poll(now: now).count, 1)
    }
}
