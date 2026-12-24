import Foundation

/// Recognises the three kinds of game source that ReXGlue reads. It never reads a whole image.
public enum GameSourceDetector {
    private static let packageMagics = ["CON ", "LIVE", "PIRS"].map { Data($0.utf8) }
    private static let discMagic = Data("MICROSOFT*XBOX*MEDIA".utf8)
    /// Start positions of the game partition in ReXGlue 0.15.0, `src/filesystem/gdfx.cpp`.
    static let discOffsets: [UInt64] = [0x0, 0xFB20, 0x20600, 0x208_0000, 0xFD9_0000]
    /// The text is in sector 32 of the partition, with 2048 bytes in each sector.
    static let discMagicOffset: UInt64 = 0x10000

    public static func detect(_ url: URL) throws -> GameSource {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw AppError(title: "The game was not found", explanation: "There is nothing at \(url.path).", suggestion: "Choose the game again.")
        }
        if isDirectory.boolValue { return GameSource(kind: .folder, url: url) }

        let start: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            start = try handle.read(upToCount: 4) ?? Data()
            if packageMagics.contains(start) { return GameSource(kind: .package, url: url) }
            for offset in discOffsets {
                try handle.seek(toOffset: offset + discMagicOffset)
                if try handle.read(upToCount: discMagic.count) == discMagic { return GameSource(kind: .discImage, url: url) }
            }
        } catch {
            throw AppError.wrap(error, title: "The file could not be read", suggestion: "Check that you have permission to read \(url.path).")
        }
        let isExecutable = ExecutableChecker.accepted.contains(start)
        throw AppError(
            title: isExecutable ? "This is an executable, not a game source" : "This file is not a game source XRecomp360 knows",
            explanation: isExecutable
                ? "\(url.lastPathComponent) is one file of a game."
                : "\(url.lastPathComponent) is not an Xbox 360 package or disc image: \(ExecutableChecker.describe(start)).",
            suggestion: isExecutable
                ? "Choose the folder that contains it."
                : "Choose a folder with extracted game files, an STFS or SVOD package, or a GDFX disc image.",
            details: url.path
        )
    }
}
