import Foundation

/// Looks whether a disc image holds all the files that its own list names. ReXGlue finds out only when it unpacks the game, which is after the longest part of the work.
/// It reads the lists of the folders and none of the files, and refuses nothing that ReXGlue would unpack.
public enum DiscImageChecker {
    private static let sector: UInt64 = 2048
    private static let largestList = 32 << 20

    public static func requireComplete(_ url: URL) throws {
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: url) } catch { throw unreadable(url, error) }
        defer { try? handle.close() }
        do {
            let size = try handle.seekToEnd()
            func read(_ offset: UInt64, _ count: Int) throws -> Data {
                guard offset <= size, UInt64(count) <= size - offset else { throw incomplete(url, size, needed: offset + UInt64(count)) }
                try handle.seek(toOffset: offset)
                let data = try handle.read(upToCount: count) ?? Data()
                guard data.count == count else { throw incomplete(url, size, needed: offset + UInt64(count)) }
                return data
            }
            var start: UInt64?
            for offset in GameSourceDetector.discOffsets where start == nil {
                try handle.seek(toOffset: offset + GameSourceDetector.discMagicOffset)
                if try handle.read(upToCount: GameSourceDetector.discMagic.count) == GameSourceDetector.discMagic { start = offset }
            }
            guard let start else { return }
            let head = try read(start + GameSourceDetector.discMagicOffset + 20, 8)
            var folders = [(sector: number(head, 0, 4), length: Int(number(head, 4, 4)))], seen: Set<UInt64> = [], needed: UInt64 = 0
            guard folders[0].length >= 13, folders[0].length <= largestList else { throw damaged(url) }
            while let folder = folders.popLast() {
                try Task.checkCancellation()
                guard seen.insert(folder.sector).inserted else { throw damaged(url) }
                let place = start + folder.sector * sector, list = try read(place, min(folder.length, largestList))
                // ReXGlue also takes an entry that lies behind the length its folder gives, so such an image is a good one.
                func part(_ offset: Int, _ count: Int) throws -> Data { offset + count <= list.count ? list.dropFirst(offset).prefix(count) : try read(place + UInt64(offset), count) }
                var entries = [0], known: Set<Int> = []
                while let entry = entries.popLast() {
                    guard known.insert(entry).inserted else { throw damaged(url) }
                    let item = try part(entry, 14), place = number(item, 4, 4), length = number(item, 8, 4)
                    guard number(item, 13, 1) > 0, !item.allSatisfy({ $0 == 0xFF }) else { throw damaged(url) }
                    for side in [0, 2] {
                        let next = Int(number(item, side, 2)) * 4
                        if next > 0 { entries.append(next) }
                    }
                    guard length > 0 else { continue }
                    if number(item, 12, 1) & 0x10 != 0 { folders.append((place, Int(length))) } else { needed = max(needed, start + place * sector + length) }
                }
            }
            if needed > size { throw incomplete(url, size, needed: needed) }
        } catch let error where !(error is AppError || error is CancellationError) {
            throw unreadable(url, error)
        }
    }

    private static func number(_ data: Data, _ offset: Int, _ count: Int) -> UInt64 {
        (0..<count).reduce(0) { $0 | UInt64(data[data.startIndex + offset + $1]) << (8 * UInt64($1)) }
    }

    private static let suggestion = "Copy the disc image again, or make it again from your own disc. Then choose it again."

    private static func incomplete(_ url: URL, _ size: UInt64, needed: UInt64) -> AppError {
        func text(_ bytes: UInt64) -> String { Int64(clamping: bytes).formatted(.byteCount(style: .file)) }
        return AppError(title: "The disc image is not complete", explanation: "“\(url.lastPathComponent)” has \(text(size)), and the files in its list need \(text(needed)). The end is missing, as after a copy that was interrupted.", suggestion: suggestion)
    }

    private static func damaged(_ url: URL) -> AppError {
        AppError(title: "The disc image is damaged", explanation: "The list of files in “\(url.lastPathComponent)” cannot be read.", suggestion: suggestion)
    }

    private static func unreadable(_ url: URL, _ error: any Error) -> AppError {
        AppError.wrap(error, title: "The disc image could not be read", suggestion: "Check that the disk with \(url.lastPathComponent) is connected and that you can open the file.")
    }
}
