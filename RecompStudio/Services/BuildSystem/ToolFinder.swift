import Foundation

public enum BuildTool: String, CaseIterable, Sendable, Identifiable {
    case cmake, ninja, git, compiler, vulkanSDK

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cmake: "CMake"
        case .ninja: "Ninja"
        case .git: "Git"
        case .compiler: "Apple Clang (Xcode)"
        case .vulkanSDK: "Vulkan SDK"
        }
    }

    /// The oldest version ReXGlue 0.16.0 accepts, from its getting started page and CMake files.
    public var minimum: ToolVersion? {
        switch self {
        case .cmake: ToolVersion("3.25")
        case .compiler: ToolVersion("17")
        case .vulkanSDK: ToolVersion("1.4.328")
        case .ninja, .git: nil
        }
    }

    /// Only needed to build the SDK itself from source.
    public var isOnlyForSourceBuild: Bool { self == .git || self == .vulkanSDK }

    /// A command to copy, or `nil` when there is none.
    public var installCommand: String? {
        switch self {
        case .cmake: "brew install cmake"
        case .ninja: "brew install ninja"
        case .git: "xcode-select --install"
        case .compiler, .vulkanSDK: nil
        }
    }

    public var installHint: String {
        switch self {
        case .cmake, .ninja: "The Recompiler page can download it. Or install it with Homebrew: \(installCommand ?? "")"
        case .git: "Install Apple's command line tools: \(installCommand ?? "")"
        case .compiler: "Install Xcode 26 or newer from the App Store and open it once."
        case .vulkanSDK: "Install it from vulkan.lunarg.com. It is needed only to build ReXGlue from source."
        }
    }
}

public struct ToolVersion: Sendable, Equatable, Comparable, CustomStringConvertible {
    public let parts: [Int]
    public let description: String

    /// Finds the first number such as 4.5.2 in a text.
    public init?(_ text: String) {
        guard let match = text.firstMatch(of: /\d+(\.\d+)*/) else { return nil }
        description = String(match.0)
        parts = match.0.split(separator: ".").compactMap { Int($0) }
    }

    public static func < (lhs: ToolVersion, rhs: ToolVersion) -> Bool { compare(lhs, rhs) < 0 }
    public static func == (lhs: ToolVersion, rhs: ToolVersion) -> Bool { compare(lhs, rhs) == 0 }

    private static func compare(_ lhs: ToolVersion, _ rhs: ToolVersion) -> Int {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0, right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right ? -1 : 1 }
        }
        return 0
    }
}

public struct ToolReport: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable {
        case ready
        case tooOld(minimum: String)
        case missing
        case broken(reason: String)
    }

    public var tool: BuildTool
    public var location: URL?
    public var version: ToolVersion?
    public var state: State

    public var id: String { tool.id }
    public var isReady: Bool { state == .ready }
}

/// Finds the tools a build needs. An app opened from Finder does not get the PATH of the person's shell.
public struct ToolFinder: Sendable {
    public static let standardFolders = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].map { URL(filePath: $0, directoryHint: .isDirectory) }

    public let folders: [URL]
    private let vulkanRoot: URL

    /// `extraFolder` is chosen by the person and is searched first. `ownFolders` hold what the app downloaded, and are searched last.
    public init(extraFolder: URL? = nil, ownFolders: [URL] = [], vulkanRoot: URL = URL.homeDirectory.appending(path: "VulkanSDK"), standardFolders: [URL] = Self.standardFolders) {
        folders = (extraFolder.map { [$0] } ?? []) + standardFolders + ownFolders
        self.vulkanRoot = vulkanRoot
    }

    public func locate(_ name: String) -> URL? {
        folders.map { $0.appending(path: name) }.first { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
                && FileManager.default.isExecutableFile(atPath: url.path)
        }
    }

    /// The environment for every tool: the person's own, with a PATH that has the searched folders and without colour codes.
    public var environment: [String: String] {
        var result = ProcessInfo.processInfo.environment
        let system = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var paths = folders.map(\.path)
        paths += system.filter { !paths.contains($0) }
        result["PATH"] = paths.joined(separator: ":")
        result["NO_COLOR"] = "1"
        result["TERM"] = "dumb"
        // These would change what the tools print or where CMake looks. The app passes such choices itself.
        for name in ["CLICOLOR_FORCE", "NINJA_STATUS", "CMAKE_PREFIX_PATH", "CMAKE_GENERATOR", "CMAKE_BUILD_PARALLEL_LEVEL", "VERBOSE"] { result[name] = nil }
        // Set by Xcode when it starts the app, and not meant for tools.
        for name in result.keys where name.hasPrefix("DYLD_") || name.hasPrefix("__XPC_DYLD") || name.hasPrefix("__XCODE") { result[name] = nil }
        return result
    }

    public func report() async -> [ToolReport] {
        var reports: [ToolReport] = []
        for tool in BuildTool.allCases { reports.append(await report(tool)) }
        return reports
    }

    public func report(_ tool: BuildTool) async -> ToolReport {
        if tool == .vulkanSDK { return vulkan() }
        let name = tool == .compiler ? "clang" : tool.rawValue
        guard let url = locate(name) else { return ToolReport(tool: tool, location: nil, version: nil, state: .missing) }
        do {
            let command = ToolCommand(url, ["--version"], folder: URL(filePath: "/"), environment: environment)
            let (result, output, errors) = try await ProcessRunner.capture(command)
            // The clang and git in /usr/bin are stand-ins that fail when Xcode is not installed.
            guard result.succeeded else {
                let reason = [errors, output].first { !$0.isEmpty } ?? "It ended with code \(result.status)."
                return ToolReport(tool: tool, location: url, version: nil, state: .broken(reason: reason))
            }
            if tool == .compiler, !output.contains("Apple clang") {
                return ToolReport(tool: tool, location: url, version: ToolVersion(output), state: .broken(reason: "This is not Apple's compiler, which ReXGlue needs on a Mac."))
            }
            return judge(tool, url, ToolVersion(output))
        } catch {
            return ToolReport(tool: tool, location: url, version: nil, state: .broken(reason: (error as? AppError)?.explanation ?? error.localizedDescription))
        }
    }

    private func judge(_ tool: BuildTool, _ url: URL, _ version: ToolVersion?) -> ToolReport {
        guard let version else { return ToolReport(tool: tool, location: url, version: nil, state: .broken(reason: "Its version could not be read.")) }
        if let minimum = tool.minimum, version < minimum {
            return ToolReport(tool: tool, location: url, version: version, state: .tooOld(minimum: minimum.description))
        }
        return ToolReport(tool: tool, location: url, version: version, state: .ready)
    }

    /// The newest LunarG SDK that has the loader and MoltenVK.
    private func vulkan() -> ToolReport {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: vulkanRoot.path)) ?? []
        let found = names.compactMap { name -> (URL, ToolVersion)? in
            let url = vulkanRoot.appending(path: "\(name)/macOS", directoryHint: .isDirectory)
            guard name.first?.isNumber == true, let version = ToolVersion(name),
                  FileManager.default.fileExists(atPath: url.appending(path: "lib/libMoltenVK.dylib").path) else { return nil }
            return (url, version)
        }.max { $0.1 < $1.1 }
        guard let found else { return ToolReport(tool: .vulkanSDK, location: nil, version: nil, state: .missing) }
        return judge(.vulkanSDK, found.0, found.1)
    }
}
