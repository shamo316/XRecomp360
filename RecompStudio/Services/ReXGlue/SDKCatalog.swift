import Foundation

/// The ReXGlue release that this version of the app works with.
/// ReXGlue has published no package for the Mac for it, so the app carries one that `tools/make_mac_sdk.sh` built from the tag, with the small change in
/// `SDKData/sdk-patches`. The commit was checked on 2026-12-25 against the tag of the source repository.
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
        version: "0.16.0",
        commit: "f46d2b821c3339c5c00bf5f486ef08365a8a5042",
        packageName: "rexglue-sdk-0.16.0-mac-arm64.zip",
        packageBytes: 39_919_483,
        packageSHA256: "f093ef9bc41928d0e032e33e93c6d3de70f42f0db6d6e7bf28ee7a82876b44d9",
        packageRoot: "mac-arm64",
        sourceURL: URL(string: "https://github.com/rexglue/rexglue-sdk.git")!,
        sourceTag: "v0.16.0"
    )
}

extension SDKCatalog {
    /// The CMake configure preset in ReXGlue and in the projects it creates. The app is for Apple silicon only.
    public static let preset = "mac-arm64"

    /// What the app changes in the source of a release to build it on a Mac, or `nil`.
    static func patch(for release: Release) -> URL? {
        let file = AppData.folder.appending(path: "sdk-patches/\(release.version)-mac.patch")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
