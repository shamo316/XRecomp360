import Foundation

public enum GameSourceKind: String, Codable, Sendable {
    case folder, package, discImage

    public var label: String {
        switch self {
        case .folder: "Folder"
        case .package: "Package (STFS or SVOD)"
        case .discImage: "Disc image (GDFX)"
        }
    }
}

/// Where the original game files are. XRecomp360 only reads them.
public struct GameSource: Sendable, Equatable {
    public var kind: GameSourceKind
    public var url: URL

    public init(kind: GameSourceKind, url: URL) {
        self.kind = kind
        self.url = url
    }

    /// The executable as a file. `nil` for a package or disc image, where it is inside the source.
    public func file(at entrypointPath: String?) -> URL? {
        guard kind == .folder, let entrypointPath else { return nil }
        return url.appending(path: entrypointPath)
    }
}
