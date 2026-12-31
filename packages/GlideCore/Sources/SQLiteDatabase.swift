import Foundation
import CSQLite

public enum SQLiteValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public var intValue: Int64? {
        if case let .integer(v) = self { return v }
        return nil
    }

    public var doubleValue: Double? {
        switch self {
        case let .double(v): return v
        case let .integer(v): return Double(v)
        default: return nil
        }
    }

    public var stringValue: String? {
        if case let .text(v) = self { return v }
        return nil
    }

    public var dataValue: Data? {
        if case let .blob(v) = self { return v }
        return nil
    }

    public var boolValue: Bool? {
        if case let .integer(v) = self { return v != 0 }
        return nil
    }
}

public struct SQLiteRow: Sendable {
    public let columns: [String: SQLiteValue]

    public init(columns: [String: SQLiteValue]) {
        self.columns = columns
    }

    public subscript(_ name: String) -> SQLiteValue? {
        columns[name]
    }
}

public struct DatabaseMigration: Sendable {
    public let version: Int
    public let name: String
    public let sql: String

    public init(version: Int, name: String, sql: String) {
        self.version = version
        self.name = name
        self.sql = sql
    }
}

private final class SQLiteHandleBox: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) {
        self.pointer = pointer
    }
    deinit {
        sqlite3_close_v2(pointer)
    }
}

/// Thread-safe Swift 6 actor encapsulating C libsqlite3 with WAL mode, foreign keys,
/// parameterized queries, transactions, versioned migrations, integrity checks, and backups.
public actor SQLiteDatabase {
    public let path: String
    private let handleBox: SQLiteHandleBox

    public init(path: String) throws {
        self.path = path
        if path != ":memory:" {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown open error (\(rc))"
            if let h = handle { sqlite3_close(h) }
            throw GlideError.databaseError("Failed to open SQLite database at \(path): \(msg)")
        }
        self.handleBox = SQLiteHandleBox(opened)
        try Self.configurePragmas(opened, isInMemory: path == ":memory:")
    }

    private static func configurePragmas(_ db: OpaquePointer, isInMemory: Bool) throws {
        let pragmas = isInMemory
            ? ["PRAGMA foreign_keys = ON;", "PRAGMA busy_timeout = 5000;"]
            : ["PRAGMA journal_mode = WAL;", "PRAGMA synchronous = NORMAL;", "PRAGMA foreign_keys = ON;", "PRAGMA busy_timeout = 5000;"]
        for sql in pragmas {
            var errMsg: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
            if rc != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? "SQLite pragma error (\(rc))"
                sqlite3_free(errMsg)
                throw GlideError.databaseError(message)
            }
        }
    }

    private func requireHandle() throws -> OpaquePointer {
        handleBox.pointer
    }

    private func lastError(_ db: OpaquePointer) -> String {
        String(cString: sqlite3_errmsg(db))
    }

    public func executeScript(_ sql: String) throws {
        let db = try requireHandle()
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg: String
            if let errMsg {
                msg = String(cString: errMsg)
                sqlite3_free(errMsg)
            } else {
                msg = lastError(db)
            }
            throw GlideError.databaseError("SQL script failed: \(msg)")
        }
    }

    @discardableResult
    public func execute(_ sql: String, parameters: [SQLiteValue] = []) throws -> Int {
        let db = try requireHandle()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw GlideError.databaseError("Prepare failed: \(lastError(db)) | SQL: \(sql)")
        }
        defer { sqlite3_finalize(statement) }

        try bind(parameters, to: statement, db: db)
        let rc = sqlite3_step(statement)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw GlideError.databaseError("Step failed (\(rc)): \(lastError(db)) | SQL: \(sql)")
        }
        return Int(sqlite3_changes(db))
    }

    public func query(_ sql: String, parameters: [SQLiteValue] = []) throws -> [SQLiteRow] {
        let db = try requireHandle()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw GlideError.databaseError("Query prepare failed: \(lastError(db)) | SQL: \(sql)")
        }
        defer { sqlite3_finalize(statement) }

        try bind(parameters, to: statement, db: db)

        var rows: [SQLiteRow] = []
        let colCount = sqlite3_column_count(statement)
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                var dict: [String: SQLiteValue] = [:]
                dict.reserveCapacity(Int(colCount))
                for idx in 0..<colCount {
                    let name = String(cString: sqlite3_column_name(statement, idx))
                    let colType = sqlite3_column_type(statement, idx)
                    let value: SQLiteValue
                    switch colType {
                    case SQLITE_NULL:
                        value = .null
                    case SQLITE_INTEGER:
                        value = .integer(sqlite3_column_int64(statement, idx))
                    case SQLITE_FLOAT:
                        value = .double(sqlite3_column_double(statement, idx))
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(statement, idx) {
                            value = .text(String(cString: ptr))
                        } else {
                            value = .text("")
                        }
                    case SQLITE_BLOB:
                        let length = Int(sqlite3_column_bytes(statement, idx))
                        if length > 0, let bytes = sqlite3_column_blob(statement, idx) {
                            value = .blob(Data(bytes: bytes, count: length))
                        } else {
                            value = .blob(Data())
                        }
                    default:
                        value = .null
                    }
                    dict[name] = value
                }
                rows.append(SQLiteRow(columns: dict))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw GlideError.databaseError("Query step failed (\(rc)): \(lastError(db))")
            }
        }
        return rows
    }

    public func transaction<T: Sendable>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let result = try body()
            try execute("COMMIT;")
            return result
        } catch {
            _ = try? execute("ROLLBACK;")
            throw error
        }
    }

    public func applyMigrations(_ migrations: [DatabaseMigration]) throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                checksum TEXT NOT NULL,
                applied_at TEXT NOT NULL
            );
            """)

        let appliedRows = try query("SELECT version, checksum FROM schema_migrations;")
        var applied: [Int: String] = [:]
        for row in appliedRows {
            if let v = row["version"]?.intValue, let c = row["checksum"]?.stringValue {
                applied[Int(v)] = c
            }
        }

        for migration in migrations.sorted(by: { $0.version < $1.version }) {
            let checksum = fnv1aHex(migration.sql)
            if let existing = applied[migration.version] {
                if existing != checksum {
                    throw GlideError.databaseError("Migration \(migration.version) (\(migration.name)) checksum mismatch.")
                }
                continue
            }
            try transaction {
                try executeScript(migration.sql)
                try execute(
                    "INSERT INTO schema_migrations (version, name, checksum, applied_at) VALUES (?, ?, ?, ?);",
                    parameters: [
                        .integer(Int64(migration.version)),
                        .text(migration.name),
                        .text(checksum),
                        .text(GlideClock.nowISO8601()),
                    ]
                )
            }
        }
    }

    public func integrityCheck() throws -> Bool {
        let rows = try query("PRAGMA integrity_check;")
        return rows.count == 1 && rows[0]["integrity_check"]?.stringValue == "ok"
    }

    public func backup(to destinationPath: String) throws {
        let destURL = URL(fileURLWithPath: destinationPath)
        try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destinationPath) {
            try FileManager.default.removeItem(atPath: destinationPath)
        }
        try execute("VACUUM INTO ?;", parameters: [.text(destinationPath)])
    }

    private func bind(_ parameters: [SQLiteValue], to statement: OpaquePointer, db: OpaquePointer) throws {
        for (index, param) in parameters.enumerated() {
            let bindIndex = Int32(index + 1)
            let rc: Int32
            switch param {
            case .null:
                rc = sqlite3_bind_null(statement, bindIndex)
            case let .integer(v):
                rc = sqlite3_bind_int64(statement, bindIndex, v)
            case let .double(v):
                rc = sqlite3_bind_double(statement, bindIndex, v)
            case let .text(v):
                rc = sqlite3_bind_text(statement, bindIndex, v, -1, glide_sqlite_transient())
            case let .blob(data):
                rc = data.withUnsafeBytes { rawBuf in
                    sqlite3_bind_blob(statement, bindIndex, rawBuf.baseAddress, Int32(data.count), glide_sqlite_transient())
                }
            }
            guard rc == SQLITE_OK else {
                throw GlideError.databaseError("Bind failed at index \(bindIndex): \(lastError(db))")
            }
        }
    }

    private func fnv1aHex(_ string: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }
}
