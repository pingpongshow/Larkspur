import CSQLite
import Foundation

/// A small layer over SQLite.
public final class Database {
    public enum Value { case int(Int), real(Double), text(String), null }
    private var db: OpaquePointer?, kept: [String: OpaquePointer] = [:]
    public init?(_ path: String) {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        sqlite3_busy_timeout(db, 5000)
    }
    deinit { for s in kept.values { sqlite3_finalize(s) }; sqlite3_close(db) }
    @discardableResult public func run(_ sql: String, _ values: [Value] = [], _ row: ((Row) -> Void)? = nil) -> Bool {
        let s: OpaquePointer
        if let k = kept[sql] { s = k } else {
            var new: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &new, nil) == SQLITE_OK, let new else { fputs("database: \(String(cString: sqlite3_errmsg(db))) in \(sql)\n", stderr); return false }
            kept[sql] = new; s = new
        }
        defer { sqlite3_reset(s); sqlite3_clear_bindings(s) }
        for (i, v) in values.enumerated() {
            let n = Int32(i + 1)
            switch v {
            case .int(let x): sqlite3_bind_int64(s, n, Int64(x))
            case .real(let x): sqlite3_bind_double(s, n, x)
            case .text(let x): sqlite3_bind_text(s, n, x, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .null: sqlite3_bind_null(s, n)
            }
        }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: row?(Row(s: s))
            case SQLITE_DONE: return true
            default: fputs("database: \(String(cString: sqlite3_errmsg(db)))\n", stderr); return false
            }
        }
    }
    public struct Row {
        fileprivate let s: OpaquePointer
        public func int(_ i: Int) -> Int { Int(sqlite3_column_int64(s, Int32(i))) }
        public func real(_ i: Int) -> Double { sqlite3_column_double(s, Int32(i)) }
        public func text(_ i: Int) -> String { sqlite3_column_text(s, Int32(i)).map { String(cString: $0) } ?? "" }
        public func isNull(_ i: Int) -> Bool { sqlite3_column_type(s, Int32(i)) == SQLITE_NULL }
    }
    /// Several statements without values.
    public func script(_ sql: String) -> Bool { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }
    public var last: Int { Int(sqlite3_last_insert_rowid(db)) }
    public var changes: Int { Int(sqlite3_changes(db)) }
}
