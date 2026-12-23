import Foundation
import SQLite3

struct SQLiteTableInfo: Identifiable, Hashable, Sendable {
    let name: String
    let type: String
    var id: String { name + "|" + type }
}

struct SQLiteQueryResult: Sendable {
    let columns: [String]
    let rows: [[String]]
}

enum SQLiteInspectorError: LocalizedError {
    case openFailed(String)
    case queryFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let message): return "无法打开数据库：\(message)"
        case .queryFailed(let message): return "查询失败：\(message)"
        }
    }
}

enum SQLiteInspector {
    private static func open(_ path: String) throws -> OpaquePointer {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        if sqlite3_open_v2(path, &db, flags, nil) != SQLITE_OK {
            let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "未知错误"
            if let db { sqlite3_close(db) }
            throw SQLiteInspectorError.openFailed(message)
        }
        guard let db else { throw SQLiteInspectorError.openFailed("未知错误") }
        return db
    }

    static func tables(at path: String) throws -> [SQLiteTableInfo] {
        let db = try open(path)
        defer { sqlite3_close(db) }
        let sql = "SELECT name, type FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%' ORDER BY name"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLiteInspectorError.queryFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        var result: [SQLiteTableInfo] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = String(cString: sqlite3_column_text(stmt, 0))
            let type = String(cString: sqlite3_column_text(stmt, 1))
            result.append(SQLiteTableInfo(name: name, type: type))
        }
        return result
    }

    private static func quoteIdentifier(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func columnNames(db: OpaquePointer, table: String) -> [String] {
        let sql = "PRAGMA table_info(\(quoteIdentifier(table)))"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var names: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) {
                names.append(String(cString: c))
            }
        }
        return names
    }

    static func rows(at path: String, table: String, search: String, limit: Int = 200) throws -> SQLiteQueryResult {
        let db = try open(path)
        defer { sqlite3_close(db) }
        let columns = columnNames(db: db, table: table)
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let sql: String
        if trimmed.isEmpty {
            sql = "SELECT * FROM \(quoteIdentifier(table)) LIMIT \(max(1, limit))"
        } else {
            let conditions = columns.map { "CAST(\(quoteIdentifier($0)) AS TEXT) LIKE ?" }.joined(separator: " OR ")
            sql = "SELECT * FROM \(quoteIdentifier(table)) WHERE \(conditions.isEmpty ? "0" : conditions) LIMIT \(max(1, limit))"
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLiteInspectorError.queryFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        if !trimmed.isEmpty {
            let pattern = "%\(trimmed)%"
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for index in 1...max(1, columns.count) {
                sqlite3_bind_text(stmt, Int32(index), pattern, -1, transient)
            }
        }
        let names = (0..<sqlite3_column_count(stmt)).map { index -> String in
            if let c = sqlite3_column_name(stmt, index) { return String(cString: c) }
            return "col\(index)"
        }
        var rows: [[String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String] = []
            row.reserveCapacity(names.count)
            for index in 0..<names.count {
                let type = sqlite3_column_type(stmt, Int32(index))
                switch type {
                case SQLITE_NULL:
                    row.append("NULL")
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(stmt, Int32(index)))
                    row.append("<BLOB \(count) bytes>")
                case SQLITE_INTEGER:
                    row.append(String(sqlite3_column_int64(stmt, Int32(index))))
                case SQLITE_FLOAT:
                    row.append(String(sqlite3_column_double(stmt, Int32(index))))
                default:
                    if let c = sqlite3_column_text(stmt, Int32(index)) {
                        row.append(String(cString: c))
                    } else {
                        row.append("")
                    }
                }
            }
            rows.append(row)
        }
        return SQLiteQueryResult(columns: names, rows: rows)
    }
}
