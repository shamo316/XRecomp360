import Foundation

/// The ReXGlue release that this version of the app works with.
/// ReXGlue's own Mac package lacks the repairs for games in `SDKData/sdk-patches`, so the app carries one that `tools/make_mac_sdk.sh` built from the tag
/// with them. The commit was checked on 2026-12-28 against the tag of the source repository.
public enum SDKCatalog {
    public struct Release: Sendable, Equatable {
        public let version: String
        public let commit: String
        /// A file in the app's resources.
        public let packageName: String
        public let packageBytes: Int64
        public let packageSHA256: String
        /// The folder inside the package.
        public let packageRoot: String
        public let sourceURL: URL
        public let sourceTag: String

        public var folderName: String { "\(version)-\(commit.prefix(8))" }
    }

    public static let current = Release(
        version: "0.16.1",
        commit: "62ca06cdb403dcd7c3b87407d8295d6ec90d5e60",
        packageName: "rexglue-sdk-0.16.1-mac-arm64.zip",
        packageBytes: 39_949_158,
        packageSHA256: "6f7e28c3d74f498eb95f12ea311833824ab44aa1b005764c6b18efc48be6e88f",
        packageRoot: "mac-arm64",
        sourceURL: URL(string: "https://github.com/rexglue/rexglue-sdk.git")!,
        sourceTag: "v0.16.1"
    )
}

extension SDKCatalog {
    /// The CMake configure preset in ReXGlue and in the projects it creates. The app is for Apple silicon only.
    public static let preset = "mac-arm64"

    /// What the app changes in the source of a release before it builds it, or `nil`.
    static func patch(for release: Release) -> URL? {
        let file = AppData.folder.appending(path: "sdk-patches/\(release.version)-mac.patch")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
