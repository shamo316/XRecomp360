import Foundation

/// The ReXGlue release this version of the app was tested with.
/// The values were checked on 2026-12-23 against the GitHub release and the tag of the source repository.
public enum SDKCatalog {
    public struct Release: Sendable, Equatable {
        public let version: String
        public let commit: String
        public let packageURL: URL
        public let packageBytes: Int64
        public let packageSHA256: String
        /// The folder inside the package.
        public let packageRoot: String
        public let sourceURL: URL
        public let sourceTag: String

        public var folderName: String { "\(version)-\(commit.prefix(8))" }
    }

    public static let current = Release(
        version: "0.15.0",
        commit: "0a5135fadf3befbf7782a7417cef68c730c5b443",
        packageURL: URL(string: "https://github.com/rexglue/rexglue-sdk/releases/download/v0.15.0/rexglue-sdk-0.15.0-mac-arm64.zip")!,
        packageBytes: 35_691_721,
        packageSHA256: "19bb730bb1c5a29f0b58be37d08a9d53b071932e781481bef80ce54f11a05365",
        packageRoot: "mac-arm64",
        sourceURL: URL(string: "https://github.com/rexglue/rexglue-sdk.git")!,
        sourceTag: "v0.15.0"
    )
}

/// The processor of this Mac, also when the app itself runs translated.
public enum HostArchitecture: String, Sendable {
    case appleSilicon, intel

    public static let current: HostArchitecture = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1 ? .appleSilicon : .intel
    }()

    public var title: String { self == .appleSilicon ? "Apple silicon" : "Intel" }
    /// The CMake configure preset in ReXGlue and in the projects it creates.
    public var preset: String { self == .appleSilicon ? "mac-arm64" : "mac-amd64" }
}
