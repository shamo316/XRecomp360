import Foundation

public enum LogLevel: String, CaseIterable, Codable, Sendable, Comparable, Identifiable {
    case debug, info, warning, error

    public var id: String { rawValue }

    private var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .warning: 2
        case .error: 3
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rank < rhs.rank }
}

public struct LogEntry: Identifiable, Sendable, Equatable {
    public let id: Int
    public let date: Date
    public let level: LogLevel
    public let category: String
    public let message: String

    /// The entry as one line of a log file.
    public var line: String {
        let text = message.replacingOccurrences(of: "\n", with: "\\n")
        return "\(Timestamp.string(from: date)) \(level.rawValue.uppercased()) [\(category)] \(text)"
    }
}

/// ISO 8601 in UTC with milliseconds, used in the databases and log files.
public enum Timestamp {
    private static let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// Rounds to a whole millisecond first. The small addition keeps a value such as .123, which is
    /// stored as slightly less, from being written as .122.
    public static func string(from date: Date) -> String {
        let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded()
        return Date(timeIntervalSince1970: (milliseconds + 0.2) / 1_000).formatted(style)
    }

    public static func date(from string: String) -> Date? { try? style.parse(string) }

    /// The current time at the precision that is stored, so a saved value reads back equal.
    public static func now() -> Date {
        let now = Date.now
        return date(from: string(from: now)) ?? now
    }
}
