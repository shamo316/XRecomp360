import Foundation

public enum ProjectOrigin: String, Codable, Sendable {
    case created
    case importedReXGlue
}

public struct Project: Identifiable, Sendable, Equatable {
    public let id: UUID
    /// The name people see, such as the title of the game.
    public var displayName: String
    /// The identifier ReXGlue uses, such as "mygame".
    public var rexName: String
    public var details: String
    public let origin: ProjectOrigin
    /// The XRecomp360 project folder, which holds `recompstudio.sqlite`.
    public let folder: URL
    /// Set for an imported project, which stays where it is.
    public var rexProjectFolder: URL?
    public var gameSource: GameSource?
    /// The main executable, relative to the game source. Usually `default.xex`.
    public var entrypointPath: String?
    public var outputFolder: URL
    /// The SDK this project is pinned to. Read from an imported manifest, or set when an SDK is first used.
    public var sdkVersion: String?
    public var sdkCommit: String?
    public var buildConfiguration: BuildConfiguration = .release
    /// The most compilers to run at once. `nil` lets Ninja decide.
    public var buildJobs: Int?
    /// An imported project is only read until the person allows ReXGlue to write its output there.
    public var allowsImportWrites = false
    /// The name and app id on the PS5. `nil` uses the project's name, and an id made from the project's own.
    public var ps5Title: String?
    public var ps5AppID: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID, displayName: String, rexName: String, details: String, origin: ProjectOrigin,
        folder: URL, rexProjectFolder: URL?, gameSource: GameSource?, entrypointPath: String?, outputFolder: URL,
        sdkVersion: String?, sdkCommit: String?, createdAt: Date, updatedAt: Date
    ) {
        self.id = id
        self.displayName = displayName
        self.rexName = rexName
        self.details = details
        self.origin = origin
        self.folder = folder
        self.rexProjectFolder = rexProjectFolder
        self.gameSource = gameSource
        self.entrypointPath = entrypointPath
        self.outputFolder = outputFolder
        self.sdkVersion = sdkVersion
        self.sdkCommit = sdkCommit
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The executable as a file, for a project with a game folder.
    public var executable: URL? { gameSource?.file(at: entrypointPath) }

    /// The folder with the ReXGlue project: manifest, sources, generated code and builds.
    public var rexFolder: URL { rexProjectFolder ?? outputFolder }
    public var runLogFolder: URL { folder.appending(path: "logs", directoryHint: .isDirectory) }
}

/// One line of a project's own history.
public struct ProjectEvent: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let at: Date
    public let level: LogLevel
    public let message: String
}
