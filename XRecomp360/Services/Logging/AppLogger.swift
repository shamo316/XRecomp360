import Foundation
import os

/// Sends each entry to the system log, the daily file and an in-memory list for the Logs page.
public final class AppLogger: Sendable {
    private struct State {
        var entries: [LogEntry] = []
        var nextID = 1
        var minimumLevel: LogLevel
        var observers: [UUID: AsyncStream<Void>.Continuation] = [:]
    }

    public static let memoryLimit = 5_000

    private let state: OSAllocatedUnfairLock<State>
    public let file: LogFileWriter

    public init(folder: URL, minimumLevel: LogLevel = .info) {
        file = LogFileWriter(folder: folder)
        state = OSAllocatedUnfairLock(initialState: State(minimumLevel: minimumLevel))
    }

    public var minimumLevel: LogLevel {
        get { state.withLock { $0.minimumLevel } }
        set { state.withLock { $0.minimumLevel = newValue } }
    }

    public var entries: [LogEntry] {
        state.withLock { Array($0.entries.suffix(Self.memoryLimit)) }
    }

    public var currentFile: URL { file.fileURL(for: .now) }

    public func log(_ level: LogLevel, _ category: String, _ message: String) {
        state.withLock { state in
            guard level >= state.minimumLevel else { return }
            let entry = LogEntry(id: state.nextID, date: .now, level: level, category: category, message: message)
            state.nextID += 1
            state.entries.append(entry)
            // Trimming in batches keeps each append cheap.
            if state.entries.count > Self.memoryLimit + 500 {
                state.entries.removeFirst(state.entries.count - Self.memoryLimit)
            }
            file.append(entry.line, date: entry.date)
            for observer in state.observers.values { observer.yield() }
        }
        Logger(subsystem: "com.recompstudio.app", category: category).log(level: level.osType, "\(message, privacy: .private)")
    }

    public func debug(_ category: String, _ message: String) { log(.debug, category, message) }
    public func info(_ category: String, _ message: String) { log(.info, category, message) }
    public func warning(_ category: String, _ message: String) { log(.warning, category, message) }
    public func error(_ category: String, _ message: String) { log(.error, category, message) }

    /// Signals that `entries` changed. Signals are merged when the reader is busy.
    public func changes() -> AsyncStream<Void> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            state.withLock { $0.observers[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.state.withLock { _ = $0.observers.removeValue(forKey: id) }
            }
        }
    }
}

private extension LogLevel {
    var osType: OSLogType {
        switch self {
        case .debug: .debug
        case .info: .info
        case .warning: .default
        case .error: .error
        }
    }
}
