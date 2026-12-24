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

    public static func isValidRexName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*/) != nil
    }
}
