import CryptoKit
import Foundation

public struct HashProgress: Sendable, Equatable {
    public let bytesRead: Int64
    public let totalBytes: Int64
}

/// Reads original game files. It opens them for reading only.
public enum FileFingerprinter {
    public static let chunkSize = 1 << 20

    /// Calculates the size and SHA-256 of a file away from the main thread. Cancelling the task stops it.
    @concurrent
    public static func fingerprint(
        _ url: URL, progress: (@Sendable (HashProgress) -> Void)? = nil
    ) async throws -> SourceFile {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let (total, modifiedAt) = try sizeAndDate(url)
            var hasher = SHA256()
            var count: Int64 = 0
            while true {
                try Task.checkCancellation()
                let data = try autoreleasepool { try handle.read(upToCount: chunkSize) }
                guard let data, !data.isEmpty else { break }
                hasher.update(data: data)
                count += Int64(data.count)
                progress?(HashProgress(bytesRead: count, totalBytes: max(total, count)))
                await Task.yield()
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return SourceFile(url: url, byteCount: count, modifiedAt: modifiedAt, sha256: digest, recordedAt: Timestamp.now())
        } catch let error as CancellationError {
            throw error
        } catch {
            throw AppError.wrap(
                error, title: "The executable could not be read",
                suggestion: "Check that \(url.path) still exists and that you can open it."
            )
        }
    }

    /// Records size and modification date without reading the content.
    public static func attributes(_ url: URL) throws -> SourceFile {
        do {
            let (size, date) = try sizeAndDate(url)
            return SourceFile(url: url, byteCount: size, modifiedAt: date, sha256: nil, recordedAt: Timestamp.now())
        } catch {
            throw AppError.wrap(error, title: "The file could not be read", suggestion: "Check that \(url.path) still exists and that you can open it.")
        }
    }

    private static func sizeAndDate(_ url: URL) throws -> (Int64, Date) {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        let date = attributes[.modificationDate] as? Date ?? .distantPast
        // The stored precision, so that a value read back from the database is equal.
        return ((attributes[.size] as? NSNumber)?.int64Value ?? 0, Timestamp.date(from: Timestamp.string(from: date)) ?? date)
    }
}

public enum ExecutableChecker {
    /// ReXGlue reads both forms.
    static let accepted = [Data("XEX2".utf8), Data("XEX1".utf8)]

    /// Accepts a readable file that starts with `XEX2` or `XEX1`, and says what it found otherwise.
    public static func check(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw AppError(
                title: "The executable was not found",
                explanation: "There is no file at \(url.path).",
                suggestion: "Choose the file again."
            )
        }
        guard !isDirectory.boolValue else {
            throw notAnExecutable(url, found: "it is a folder")
        }
        let start: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            start = try handle.read(upToCount: 4) ?? Data()
        } catch {
            throw AppError.wrap(
                error, title: "The executable could not be opened",
                suggestion: "Check that you have permission to read \(url.path)."
            )
        }
        guard !accepted.contains(start) else { return }
        if start == Data("XBEH".utf8) {
            throw AppError(
                title: "This game is for the original Xbox",
                explanation: "\(url.lastPathComponent) is an XBE file. ReXGlue translates Xbox 360 executables only.",
                suggestion: "Choose a game made for Xbox 360.",
                details: url.path
            )
        }
        throw notAnExecutable(url, found: describe(start))
    }

    static func describe(_ start: Data) -> String {
        guard !start.isEmpty else { return "the file is empty" }
        let hex = start.map { String(format: "%02X", $0) }.joined(separator: " ")
        let text = start.allSatisfy { (0x20...0x7E).contains($0) } ? " (“\(String(decoding: start, as: UTF8.self))”)" : ""
        return "the file starts with \(hex)\(text)"
    }

    private static func notAnExecutable(_ url: URL, found: String) -> AppError {
        AppError(
            title: "This is not an Xbox 360 executable",
            explanation: "An Xbox 360 executable starts with “XEX2” or “XEX1”, but for \(url.lastPathComponent) \(found).",
            suggestion: "Choose the game's default.xex. XRecomp360 does not repair or convert other files.",
            details: url.path
        )
    }

    /// Finds `default.xex` directly inside a game folder, in any letter case.
    public static func defaultExecutable(in folder: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().first { $0.lowercased() == "default.xex" }.map { folder.appending(path: $0) }
    }
}
