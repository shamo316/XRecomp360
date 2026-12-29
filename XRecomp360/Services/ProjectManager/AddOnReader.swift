import Foundation

/// Reads what an Xbox 360 package says about itself. It only looks at the header and the list of files, and never at what is in them.
public enum AddOnReader {
    /// What was found in the files and folders that somebody chose.
    public struct Found: Sendable {
        public var addOns: [GameAddOn] = []
        /// Packages that cannot be used, and why.
        public var problems: [AppError] = []
        public init() {}
    }

    private static let block = 0x1000
    /// Content for a game that the person got in the shop. The other kinds are saves, updates, whole games and more.
    private static let addOnKind = 2

    /// Goes through folders too. Files that are no packages are left out without a word in a folder, and are a problem when they were chosen themselves.
    public static func find(in urls: [URL]) -> Found {
        var found = Found()
        func take(_ url: URL, isChosen: Bool) {
            do {
                if let addOn = try read(url) {
                    found.addOns.append(addOn)
                } else if isChosen {
                    found.problems.append(AppError(title: "“\(url.lastPathComponent)” is not an add-on", explanation: "It is not a package of the Xbox 360 with content for a game.", suggestion: suggestion))
                }
            } catch { found.problems.append(AppError.wrap(error, title: "“\(url.lastPathComponent)” could not be read", suggestion: suggestion)) }
        }
        for url in urls {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { take(url, isChosen: true); continue }
            let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            var files: [URL] = []
            while let file = inside?.nextObject() as? URL {
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { files.append(file) }
            }
            for file in files.sorted(by: { $0.path < $1.path }) { take(file, isChosen: false) }
        }
        found.addOns = GameAddOn.unique(found.addOns)
        return found
    }

    /// Also true for one that a game could not use.
    public static func isAddOn(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 0x1800)).map { isAddOn(Data($0)) } ?? false
    }

    private static func isAddOn(_ head: Data) -> Bool {
        head.count == 0x1800 && ["CON ", "LIVE", "PIRS"].contains(String(decoding: head.prefix(4), as: UTF8.self)) && number(head, 0x344, 4) == addOnKind
    }

    /// `nil` for a file that is no add-on. It throws for an add-on that a game could not use.
    public static func read(_ url: URL) throws -> GameAddOn? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = Data(try handle.read(upToCount: 0x1800) ?? Data())
        guard isAddOn(head) else { return nil }
        let size = try handle.seekToEnd(), name = name(head) ?? url.lastPathComponent
        // ReXGlue uses only this form without unpacking it first. The other one is for whole games.
        guard number(head, 0x3A9, 4) == 0 else {
            throw AppError(title: "“\(name)” has a form that the app cannot use", explanation: "\(url.lastPathComponent) is a package in several files.", suggestion: "Leave this add-on out.")
        }
        // A name of the console has 42 characters. A longer one would be cut, and the game could not open the add-on.
        guard url.lastPathComponent.utf8.count <= 42 else {
            throw AppError(title: "The file name of “\(name)” is too long", explanation: "\(url.lastPathComponent) has more than the 42 characters that a game can ask for.", suggestion: "Give the file its first name again, which has 42 characters or less.")
        }
        let start = (UInt64(number(head, 0x340, 4)) + UInt64(block) - 1) / UInt64(block) * UInt64(block)
        let needed = start + UInt64(number(head, 0x395, 4)) * UInt64(block)
        guard size >= needed else {
            throw AppError(title: "“\(name)” is not complete", explanation: "\(url.lastPathComponent) has \(text(size)) and needs \(text(needed)). The end is missing, as after a copy that was interrupted.", suggestion: "Copy the add-on again.")
        }
        return GameAddOn(url: url, titleID: String(format: "%08X", number(head, 0x360, 4)), name: name, byteCount: Int64(size))
    }

    /// The programs in an add-on. The code of a game is translated on this Mac, and that of an add-on is not.
    public static func programs(in addOn: GameAddOn) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: addOn.url) else { return [] }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 0x400).map({ Data($0) }), head.count == 0x400 else { return [] }
        let start = (number(head, 0x340, 4) + block - 1) / block * block
        // The numbers of this part have their lowest byte first. One table of checksums comes before each 170 blocks, and two in a package that can be written.
        let tables = head[0x37B] & 1 == 1 ? 1 : 2, count = Int(head[0x37C]) | Int(head[0x37D]) << 8, first = Int(head[0x37E]) | Int(head[0x37F]) << 8 | Int(head[0x380]) << 16
        var names: [String] = []
        for index in first..<(first + min(count, 1024)) {
            var place = index + (index / 170 + 1) * tables
            if index >= 170 { place += (index / 28_900 + 1) * tables }
            if index >= 28_900 { place += tables }
            guard (try? handle.seek(toOffset: UInt64(start + place * block))) != nil, let list = (try? handle.read(upToCount: block)).map({ Data($0) }), list.count == block else { break }
            for entry in stride(from: 0, to: block, by: 64) {
                let flags = list[entry + 0x28], length = Int(flags & 0x3F)
                guard length > 0, length <= 40, flags & 0x80 == 0 else { continue }
                names.append(String(decoding: list[entry..<entry + length], as: UTF8.self))
            }
        }
        return names.filter { name in [".xex", ".dll", ".xexp"].contains { name.lowercased().hasSuffix($0) } }.sorted()
    }

    private static let suggestion = "Choose the add-on as it was on the hard disk of the Xbox 360, or the folder with it."

    /// The English name, or the first one there is.
    private static func name(_ head: Data) -> String? {
        for language in 0..<9 {
            let start = 0x411 + 0x100 * language
            let letters = stride(from: start, to: start + 0x100, by: 2).map { UInt16(head[$0]) << 8 | UInt16(head[$0 + 1]) }.prefix { $0 != 0 }
            let name = String(decoding: letters, as: UTF16.self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !name.isEmpty { return name }
        }
        return nil
    }

    private static func number(_ data: Data, _ offset: Int, _ count: Int) -> Int { (0..<count).reduce(0) { $0 << 8 | Int(data[offset + $1]) } }
    private static func text(_ bytes: UInt64) -> String { Int64(clamping: bytes).formatted(.byteCount(style: .file)) }
}
