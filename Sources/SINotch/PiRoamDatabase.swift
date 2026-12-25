import Darwin
import Foundation
import SQLite3

/// Pi Roam owns these stores. Open a short-lived read snapshot, never a migration
/// or a write connection. In particular, don't ignore the WAL of a running server.
struct PiRoamDatabase: Equatable {
    enum ReadError: Error { case unavailable }
    let url: URL
    let file: SessionFileMetadata
    let wal: SessionFileMetadata?

    static func directory(_ url: URL) -> Bool {
        guard let metadata = SessionFileMetadata(url) else { return false }
        return metadata.isDirectory && metadata.owner == getuid()
    }

    init?(directory: URL) {
        guard Self.directory(directory) else { return nil }
        let url = directory.appendingPathComponent("store.sqlite")
        guard let file = SessionFileMetadata(url), file.owner == getuid(), file.isRegularFile else { return nil }
        func sidecar(_ suffix: String) -> SessionFileMetadata? {
            SessionFileMetadata(directory.appendingPathComponent("store.sqlite-" + suffix))
        }
        let wal = sidecar("wal"), shm = sidecar("shm")
        guard sidecar("journal") == nil, (wal == nil) == (shm == nil),
              [wal, shm].compactMap({ $0 }).allSatisfy({ $0.isRegularFile && $0.owner == getuid() }) else { return nil }
        self.url = url
        self.file = file
        self.wal = wal
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func text(_ index: Int32, max: Int = 256) -> String? {
            UsageLogParser.text(string(index, max: max), max: max)
        }

        func string(_ index: Int32, max: Int) -> String? {
            guard sqlite3_column_type(statement, index) == SQLITE_TEXT,
                  let value = sqlite3_column_text(statement, index) else { return nil }
            let length = Int(sqlite3_column_bytes(statement, index))
            guard length > 0, length <= max else { return nil }
            return String(bytes: UnsafeBufferPointer(start: value, count: length), encoding: .utf8)
        }

        func number(_ index: Int32) -> Int64? {
            sqlite3_column_type(statement, index) == SQLITE_INTEGER ? sqlite3_column_int64(statement, index) : nil
        }

        func date(_ index: Int32) -> Date? {
            guard let ms = number(index), (1...253402300799999).contains(ms) else { return nil }
            return Date(timeIntervalSince1970: Double(ms) / 1000)
        }
    }

    func read(_ sql: String, after: Int64? = nil, _ consume: (Row) throws -> Void) throws {
        // A checkpointed, closed database has no WAL files. immutable avoids
        // creating empty -wal/-shm files simply by looking at its history.
        let uri = url.absoluteString + (wal == nil ? "?mode=ro&immutable=1" : "?mode=ro")
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard sqlite3_open_v2(uri, &connection, flags, nil) == SQLITE_OK,
              sqlite3_db_readonly(connection, "main") == 1 else { throw ReadError.unavailable }
        sqlite3_busy_timeout(connection, 25)
        sqlite3_limit(connection, SQLITE_LIMIT_LENGTH, 32 * 1024 * 1024)
        guard sqlite3_exec(connection, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON", nil, nil, nil) == SQLITE_OK
        else { throw ReadError.unavailable }
        var prepared: OpaquePointer?
        defer { sqlite3_finalize(prepared) }
        guard sqlite3_prepare_v2(connection, sql, -1, &prepared, nil) == SQLITE_OK,
              let statement = prepared, sqlite3_stmt_readonly(statement) != 0 else { throw ReadError.unavailable }
        if let after { sqlite3_bind_int64(statement, 1, after) }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            try consume(Row(statement: statement))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE,
              wal != nil || self == PiRoamDatabase(directory: url.deletingLastPathComponent()) else { throw ReadError.unavailable }
    }
}
