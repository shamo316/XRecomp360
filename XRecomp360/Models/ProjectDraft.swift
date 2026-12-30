import Foundation

/// The values of a project that has not been created yet.
public struct ProjectDraft: Sendable, Equatable {
    public var displayName = ""
    public var rexName = ""
    public var details = ""
    public var origin: ProjectOrigin = .created
    public var folder: URL
    public var rexProjectFolder: URL?
    public var gameSource: GameSource?
    /// What the disc says about itself, when it was read already.
    public var disc: GameDisc?
    public var entrypointPath: String?
    /// `nil` uses `defaultOutputFolder(for:)`.
    public var outputFolder: URL?
    public var sdkVersion: String?

    public init(folder: URL) {
        self.folder = folder
    }

    public static func defaultOutputFolder(for folder: URL, origin: ProjectOrigin) -> URL {
        folder.appending(path: origin == .created ? "rexglue" : "output", directoryHint: .isDirectory)
    }
}

/// What the app read from an existing ReXGlue project, ready for the person to check.
public struct ImportProposal: Sendable, Equatable {
    public var draft: ProjectDraft
    public var manifest: URL
    /// Things that could not be read and need the person's attention.
    public var issues: [String]
}

public enum ProjectNaming {
    /// Suggests a ReXGlue name: the part before the first " - ", in lower case, with only a-z, 0-9 and _.
    /// Adds "game_" in front when that does not start with a letter.
    /// Gives an empty string when the name has no Latin letters or digits.
    public static func suggestedRexName(for displayName: String) -> String {
        let head = displayName.range(of: " - ").map { String(displayName[..<$0.lowerBound]) } ?? displayName
        let kept = String(head.lowercased().unicodeScalars.filter {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_"
        }.map(Character.init))
        let trimmed = kept.drop(while: { $0 == "_" })
        guard let first = kept.first, !trimmed.isEmpty else { return "" }
        return first.isLetter ? kept : "game_" + trimmed
    }

    /// The name of a game without what collections add to file names, such as "Example Game - Part Two (USA, Europe) (En,Fr,De) [!]".
    /// `nil` when nothing is left that could be a name.
    public static func tidied(_ name: String) -> String? {
        var text = name.replacing(/[®™©]/, with: "")
        text = text.replacing(/\s*(\([^()]*\)|\[[^\[\]]*\])/, with: " ")
        if !text.trimmingCharacters(in: .whitespaces).contains(" ") { text = text.replacing(/[_.]+/, with: " ") }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -_"))
        // "Example, The - Part Two" is sorted by its second word in some collections.
        if let match = text.wholeMatch(of: /([^,]+), (The|A|An)( - .+)?/) { text = "\(match.2) \(match.1)\(match.3 ?? "")" }
        return text.contains { $0.isLetter || $0.isNumber } ? text : nil
    }

    /// The tidied name of a disc image, package or folder.
    public static func name(of source: GameSource) -> String {
        var name = source.url.lastPathComponent
        for ending in [".iso", ".xiso", ".xex"] where source.kind != .folder && name.lowercased().hasSuffix(ending) { name = String(name.dropLast(ending.count)) }
        return tidied(name) ?? name
    }

    /// The name for a new project. A file name is usually the full name, and the title in the game is often shortened,
    /// so that title is only used when the file has a name such as "disc1" or the number of a package.
    public static func name(of source: GameSource, title: String?) -> String {
        let name = name(of: source)
        guard let title else { return name }
        let general: Set = ["game", "games", "disc", "disk", "dvd", "image", "iso", "xiso", "xbox", "default", "files", "data", "extracted", "new", "folder", "untitled"]
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map { $0.trimmingCharacters(in: .decimalDigits) }
        let isNumber = name.wholeMatch(of: /[0-9A-Fa-f]{8,}/) != nil
        return isNumber || !words.contains { $0.count > 2 && !general.contains($0) } ? title : name
    }

    /// The name for files that people send in, such as game.log. A name that came from a folder can say something about its owner,
    /// so the title in the game takes its place.
    static func titleForLog(_ project: Project, gameTitle: String?) -> String {
        let title = PS5Output(project).title, source = project.gameSource.flatMap { $0.kind == .folder ? $0 : nil }
        let folders = [source.map { name(of: $0) }, source?.url.lastPathComponent, project.rexProjectFolder?.lastPathComponent]
        return folders.contains(title) ? gameTitle ?? "" : title
    }

    public static func isValidRexName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*/) != nil
    }
}
