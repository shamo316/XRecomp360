import Foundation

public struct FunctionSort: Sendable, Equatable {
    public enum Key: String, Sendable, CaseIterable { case address, name, size, status, imports, compatibility, problem, implementation }
    public var key: Key
    public var ascending: Bool

    public init(_ key: Key = .address, ascending: Bool = true) {
        self.key = key
        self.ascending = ascending
    }
}

/// Search, status and order of the function table.
public struct FunctionFilter: Sendable {
    public var search: String
    public var status: FunctionStatus?
    public var sort: FunctionSort

    public init(search: String = "", status: FunctionStatus? = nil, sort: FunctionSort = FunctionSort()) {
        self.search = search
        self.status = status
        self.sort = sort
    }

    public func apply(to entries: [FunctionEntry]) -> [FunctionEntry] {
        var rows = entries
        if let status { rows = rows.filter { $0.statuses.contains(status) } }
        let text = search.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
            // Compares bytes, which is many times faster than the text search of the system for tens of thousands of rows.
            let wanted = Array(text.lowercased().utf8)
            rows = rows.filter { Self.contains($0.function.name, wanted) || Self.contains($0.function.address.hexAddress, wanted) }
        }
        switch sort.key {
        case .address: rows.sort { $0.id < $1.id }
        case .name: rows = ordered(rows) { $0.function.name }
        case .size: rows = ordered(rows) { $0.function.instructions ?? -1 }
        case .status:
            let order = Dictionary(uniqueKeysWithValues: FunctionStatus.allCases.enumerated().map { ($1, $0) })
            rows = ordered(rows) { order[$0.primary] ?? 0 }
        case .imports: rows = ordered(rows) { $0.function.imports.count }
        case .compatibility: rows = ordered(rows) { $0.importStatus.title }
        // Rows that have something come first.
        case .problem: rows = ordered(rows) { $0.problems.isEmpty ? 1 : 0 }
        case .implementation: rows = ordered(rows) { $0.hook == nil ? 1 : 0 }
        }
        return sort.ascending ? rows : rows.reversed()
    }

    /// Equal rows stay in the order of their addresses.
    private func ordered<Value: Comparable>(_ rows: [FunctionEntry], by value: (FunctionEntry) -> Value) -> [FunctionEntry] {
        rows.map { ($0, value($0)) }.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.id < $1.0.id }.map(\.0)
    }

    private static func contains(_ text: String, _ wanted: [UInt8]) -> Bool {
        var text = text
        return text.withUTF8 { bytes in
            guard bytes.count >= wanted.count else { return false }
            for start in 0...(bytes.count - wanted.count) {
                var index = 0
                while index < wanted.count {
                    let byte = bytes[start + index]
                    guard (byte >= 65 && byte <= 90 ? byte + 32 : byte) == wanted[index] else { break }
                    index += 1
                }
                if index == wanted.count { return true }
            }
            return false
        }
    }
}
