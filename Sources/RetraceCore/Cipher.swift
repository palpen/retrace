import Foundation
import SQLCipher

// Keep diagnostics deliberately free of SQL, bindings, file paths and engine messages.
public enum IndexFailure: Error {
    case locked, database, invalidScope, model, policy
}

enum Value {
    case text(String), blob(Data), int(Int), null
}

struct Row {
    fileprivate let statement: OpaquePointer

    func text(_ column: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: pointer)
    }

    func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }

    func data(_ column: Int32) -> Data {
        guard let pointer = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, column)))
    }
}

/// Single-owner connection. All callers in the app are isolated to the library actor.
final class Cipher {
    private let handle: OpaquePointer

    init(url: URL?, key: Data) throws {
        guard key.count == 32 else { throw IndexFailure.locked }
        var raw: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(url?.path ?? ":memory:", &raw, flags, nil) == SQLITE_OK, let raw else {
            sqlite3_close(raw)
            throw IndexFailure.locked
        }
        handle = raw
        // A partially initialized connection is closed by deinit on any failure below.
        guard key.withUnsafeBytes({ sqlite3_key(raw, $0.baseAddress, Int32($0.count)) }) == SQLITE_OK
        else { throw IndexFailure.locked }
        try run("PRAGMA cipher_log_level = NONE")
        guard try !rows("PRAGMA cipher_version", map: { $0.text(0) }).isEmpty,
              (try? rows("SELECT count(*) FROM sqlite_master", map: { $0.int(0) })) != nil
        else { throw IndexFailure.locked }
        try run("PRAGMA foreign_keys = ON")
        try run("PRAGMA secure_delete = ON")
        try run("PRAGMA journal_mode = DELETE")
        try run("PRAGMA temp_store = MEMORY")
        try run("PRAGMA trusted_schema = OFF")
        try run("PRAGMA synchronous = FULL")
    }

    deinit { sqlite3_close(handle) }

    var lastID: Int { Int(sqlite3_last_insert_rowid(handle)) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try Task.checkCancellation()
            try run("COMMIT")
            return value
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func run(_ sql: String, _ bindings: [Value] = []) throws {
        try each(sql, bindings) { _ in }
    }

    func rows<T>(_ sql: String, _ bindings: [Value] = [], map: (Row) throws -> T) throws -> [T] {
        var output = [T]()
        try each(sql, bindings) { output.append(try map($0)) }
        return output
    }

    func each(_ sql: String, _ bindings: [Value], _ visit: (Row) throws -> Void) throws {
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &pointer, nil) == SQLITE_OK, let statement = pointer else {
            throw IndexFailure.database
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in bindings.enumerated() {
            let position = Int32(offset + 1)
            let code: Int32
            switch value {
            case .text(let text):
                code = sqlite3_bind_text(statement, position, text, -1, transient)
            case .int(let i):
                code = sqlite3_bind_int64(statement, position, Int64(i))
            case .blob(let data):
                code = data.withUnsafeBytes {
                    sqlite3_bind_blob(statement, position, $0.baseAddress, Int32($0.count), transient)
                }
            case .null:
                code = sqlite3_bind_null(statement, position)
            }
            guard code == SQLITE_OK else { throw IndexFailure.database }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try visit(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw IndexFailure.database
            }
        }
    }
}
