import Foundation
import SQLite3

public enum SQLiteValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case text(String)

    public init(_ text: String?) { self = text.map(SQLiteValue.text) ?? .null }
    public init(_ number: Int?) { self = number.map { .integer(Int64($0)) } ?? .null }

    public var text: String? { if case .text(let value) = self { value } else { nil } }
    public var integer: Int64? { if case .integer(let value) = self { value } else { nil } }
}

/// A small wrapper around the system SQLite library. Use it from one task at a time.
public final class SQLiteConnection {
    public typealias Row = [String: SQLiteValue]

    public let url: URL
    private var handle: OpaquePointer?

    public init(url: URL, create: Bool) throws {
        self.url = url
        let flags = SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0) | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard code == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(code)"
            sqlite3_close_v2(handle)
            handle = nil
            throw Self.error(url: url, message: message, sql: nil)
        }
        sqlite3_busy_timeout(handle, 5_000)
        do {
            try execute("PRAGMA foreign_keys = ON;")
        } catch {
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
    }

    deinit { sqlite3_close_v2(handle) }

    /// Runs one or more statements without parameters.
    public func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure(sql) }
    }

    /// Runs one statement and returns its rows.
    @discardableResult
    public func query(_ sql: String, _ values: [SQLiteValue] = []) throws -> [Row] {
        try read(sql, values) { columns in
            var row: Row = [:]
            for column in 0..<sqlite3_column_count(columns.statement) {
                row[String(cString: sqlite3_column_name(columns.statement, column))] = columns[Int(column)]
            }
            return row
        }
    }

    /// The columns of the row that is being read, by position.
    public struct Columns {
        fileprivate let statement: OpaquePointer?

        public subscript(column: Int) -> SQLiteValue {
            let column = Int32(column)
            switch sqlite3_column_type(statement, column) {
            case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, column))
            case SQLITE_NULL: return .null
            default: return sqlite3_column_text(statement, column).map { .text(String(cString: $0)) } ?? .null
            }
        }
    }

    /// Like `query`, without a dictionary for every row. For lists with many thousand rows.
    public func read<T>(_ sql: String, _ values: [SQLiteValue] = [], _ map: (Columns) throws -> T) throws -> [T] {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        try bind(values, to: statement, sql)
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW: rows.append(try map(Columns(statement: statement)))
            default: throw failure(sql)
            }
        }
    }

    /// Runs one statement once for each set of values. Call it inside a transaction.
    public func insert(_ sql: String, rows: some Sequence<[SQLiteValue]>) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        for values in rows {
            try bind(values, to: statement, sql)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw failure(sql) }
            sqlite3_reset(statement)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw failure(sql) }
        return statement
    }

    private func bind(_ values: [SQLiteValue], to statement: OpaquePointer?, _ sql: String) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let code = switch value {
            case .null: sqlite3_bind_null(statement, index)
            case .integer(let number): sqlite3_bind_int64(statement, index, number)
            case .text(let string): sqlite3_bind_text(statement, index, string, -1, transient)
            }
            guard code == SQLITE_OK else { throw failure(sql) }
        }
    }

    /// Runs `work` in a transaction and undoes all of it when `work` throws.
    public func transaction<T>(_ work: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let result = try work()
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    public func userVersion() throws -> Int64 {
        try query("PRAGMA user_version;").first?["user_version"]?.integer ?? 0
    }

    private func failure(_ sql: String) -> AppError {
        Self.error(url: url, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed", sql: sql)
    }

    private static func error(url: URL, message: String, sql: String?) -> AppError {
        AppError(
            title: "A project data file could not be used",
            explanation: "SQLite reported “\(message)” for \(url.path).",
            suggestion: "Check that the disk is connected, has free space and that you can write to this folder.",
            details: sql
        )
    }
}
