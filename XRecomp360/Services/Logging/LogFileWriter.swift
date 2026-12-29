import Foundation

/// Appends lines to one file for each day and keeps the newest files.
/// All state is confined to `queue`.
public final class LogFileWriter: @unchecked Sendable {
    public let folder: URL
    private let keptFiles: Int
    private let queue = DispatchQueue(label: "com.recompstudio.logfile", qos: .utility)
    private var handle: FileHandle?
    private var openDay: String?
    private var failure: String?

    public init(folder: URL, keptFiles: Int = 14) {
        self.folder = folder
        self.keptFiles = keptFiles
    }

    public func fileURL(for date: Date) -> URL {
        folder.appending(path: "RecompStudio-\(Self.day(of: date)).log")
    }

    public func append(_ line: String, date: Date) {
        queue.async { self.write(line, date: date) }
    }

    /// Waits for pending lines, and returns the reason when the file cannot be written.
    @discardableResult
    public func flush() -> String? {
        queue.sync {
            try? handle?.synchronize()
            return failure
        }
    }

    private func write(_ line: String, date: Date) {
        do {
            let day = Self.day(of: date)
            if handle == nil || openDay != day {
                try open(day: day, date: date)
            }
            try handle?.write(contentsOf: Data((line + "\n").utf8))
            failure = nil
        } catch {
            handle = nil
            failure = error.localizedDescription
        }
    }

    private func open(day: String, date: Date) throws {
        try? handle?.close()
        handle = nil
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = fileURL(for: date)
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data().write(to: url, options: .withoutOverwriting)
        }
        let newHandle = try FileHandle(forWritingTo: url)
        try newHandle.seekToEnd()
        handle = newHandle
        openDay = day
        removeOldFiles()
    }

    /// Removes only files that match this writer's own naming pattern.
    private func removeOldFiles() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let ours = names.filter { $0.wholeMatch(of: /RecompStudio-\d{4}-\d{2}-\d{2}\.log/) != nil }.sorted()
        for name in ours.dropLast(keptFiles) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    private static func day(of date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
