import Foundation

public enum SDKKind: String, Codable, Sendable {
    case prebuilt, sourceBuild, chosenFolder

    public var title: String {
        switch self {
        case .prebuilt: "Prebuilt package"
        case .sourceBuild: "Built from source"
        case .chosenFolder: "Chosen folder"
        }
    }
}

/// A ReXGlue SDK on this Mac. `folder` holds `bin/rexglue` and the CMake package.
public struct SDKInstallation: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var folder: URL
    public var version: String
    /// `nil` when the source commit cannot be proved.
    public var commit: String?
    public var kind: SDKKind
    /// Checksum of the downloaded package, for a prebuilt SDK.
    public var packageSHA256: String?
    public var addedAt: Date

    public init(id: UUID = UUID(), folder: URL, version: String, commit: String?, kind: SDKKind, packageSHA256: String? = nil, addedAt: Date = Timestamp.now()) {
        self.id = id
        self.folder = folder
        self.version = version
        self.commit = commit
        self.kind = kind
        self.packageSHA256 = packageSHA256
        self.addedAt = addedAt
    }

    public var tool: URL { folder.appending(path: "bin/rexglue") }
    public var cmakeFolder: URL { folder.appending(path: "lib/cmake/rexglue", directoryHint: .isDirectory) }
    public var label: String { "ReXGlue \(version)" + (commit.map { " (\($0.prefix(8)))" } ?? "") }

    /// True when a project that was pinned to these values can use this SDK.
    public func satisfies(version: String, commit: String?) -> Bool {
        guard self.version == version else { return false }
        guard let commit, let own = self.commit else { return true }
        return commit == own
    }
}
