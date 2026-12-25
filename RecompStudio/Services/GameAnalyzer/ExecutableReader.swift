import CryptoKit
import Foundation

/// Runs the `xexinfo` helper, which reads executables with the SDK's own loader. XRecomp360 has no code of its own for that.
///
/// The app carries the helper for the SDK package that it downloads itself. For any other SDK it builds the helper once from its source,
/// because the libraries have no stable interface.
public actor ExecutableReader {
    public static let sourceFolder = AppData.folder.appending(path: "xexinfo", directoryHint: .isDirectory)

    private let cache: URL
    private let ready: URL?
    private let logger: AppLogger
    private let tools: @Sendable () -> ToolFinder
    private var builds: [String: Task<URL, any Error>] = [:]

    /// `ready` is the helper that comes with the app, or `nil`.
    public init(cache: URL, ready: URL? = nil, logger: AppLogger, tools: @escaping @Sendable () -> ToolFinder) {
        self.cache = cache
        self.ready = ready
        self.logger = logger
        self.tools = tools
    }

    /// The executables in a game source: files that start with the XEX magic, whatever their name.
    public func list(_ source: GameSource, sdk: SDKInstallation) async throws -> [ExecutableFile] {
        struct Output: Decodable { var executables: [ExecutableFile] }
        return try await run(["list", source.url.path], sdk: sdk, as: Output.self).executables
    }

    /// `path` is relative to the source, for a folder too.
    public func read(_ path: String, in source: GameSource, sdk: SDKInstallation) async throws -> ExecutableInfo {
        let info = try await run(["read", source.url.path, path], sdk: sdk, as: ExecutableInfo.self)
        guard info.format == 1 else {
            throw AppError(title: "The executable could not be read", explanation: "The helper answered in the unknown format \(info.format).", suggestion: "This is a problem of XRecomp360.")
        }
        return info
    }

    /// The name and pictures of a game. A part that the game does not have is `nil`.
    public func card(_ path: String, in source: GameSource, sdk: SDKInstallation) async throws -> GameCard {
        struct Output: Decodable { var title: String?, icon: [String]?, picture: [String]? }
        let output = try await run(["card", source.url.path, path], sdk: sdk, as: Output.self)
        let title = output.title.flatMap(Self.bytes).map { String(decoding: $0, as: UTF8.self) }.flatMap(ProjectNaming.tidied)
        return GameCard(title: title, icon: output.icon.flatMap { Self.bytes($0.joined()) }, picture: output.picture.flatMap { Self.bytes($0.joined()) })
    }

    private static func bytes(_ hex: String) -> Data? {
        let digits = Array(hex.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }
        var data = Data(capacity: digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = Character(UnicodeScalar(digits[index])).hexDigitValue, let low = Character(UnicodeScalar(digits[index + 1])).hexDigitValue else { return nil }
            data.append(UInt8(high << 4 | low))
        }
        return data
    }

    private func run<Output: Decodable>(_ arguments: [String], sdk: SDKInstallation, as type: Output.Type) async throws -> Output {
        let helper = try await helper(for: sdk)
        var environment = tools().environment
        // The helper of the app does not know where the libraries are on this Mac.
        if helper == ready { environment["DYLD_LIBRARY_PATH"] = sdk.folder.appending(path: "lib").path }
        let (result, output, problem) = try await ProcessRunner.capture(ToolCommand(helper, arguments, folder: helper.deletingLastPathComponent(), environment: environment))
        if result.wasCancelled { throw CancellationError() }
        guard result.succeeded else {
            throw AppError(title: "The executable could not be read", explanation: problem.isEmpty ? "The helper ended with code \(result.status)." : problem, suggestion: "Check that the file is a complete Xbox 360 executable.")
        }
        do {
            return try JSONDecoder().decode(type, from: Data(output.utf8))
        } catch {
            throw AppError.wrap(error, title: "The answer of the helper could not be read", suggestion: "This is a problem of XRecomp360. The Logs page has more information.")
        }
    }

    // MARK: Building

    public func helper(for sdk: SDKInstallation) async throws -> URL {
        if let ready, sdk.version == SDKCatalog.current.version, sdk.commit == SDKCatalog.current.commit, FileManager.default.isExecutableFile(atPath: ready.path) { return ready }
        let key = try Self.key(for: sdk)
        let program = cache.appending(path: "\(key)/xexinfo")
        if FileManager.default.isExecutableFile(atPath: program.path) { return program }
        if let running = builds[key] { return try await running.value }
        let task = Task { try await build(sdk, to: program) }
        builds[key] = task
        defer { builds[key] = nil }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// The program links to the libraries in the SDK folder, so the folder is part of the key.
    private static func key(for sdk: SDKInstallation) throws -> String {
        var hash = SHA256()
        for name in ["CMakeLists.txt", "xexinfo.cpp"] { hash.update(data: try Data(contentsOf: sourceFolder.appending(path: name))) }
        hash.update(data: Data("\(sdk.folder.standardizedFileURL.path) \(sdk.commit ?? "")".utf8))
        return "\(sdk.version)-" + hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private func build(_ sdk: SDKInstallation, to program: URL) async throws -> URL {
        let finder = tools()
        guard let cmake = finder.locate("cmake"), let ninja = finder.locate("ninja") else {
            throw AppError(title: "Build tools are not ready", explanation: "XRecomp360 builds a small program that reads executables with the ReXGlue SDK. That needs CMake and Ninja.", suggestion: "The Recompiler page shows what is missing.")
        }
        logger.info("Analyzer", "Building the helper for \(sdk.label).")
        let files = FileManager.default
        let work = files.temporaryDirectory.appending(path: "xexinfo-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        let steps = [
            ["-G", "Ninja", "-S", Self.sourceFolder.path, "-B", work.path, "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_MAKE_PROGRAM=\(ninja.path)", "-DCMAKE_PREFIX_PATH=\(sdk.folder.path)", "-Drexglue_DIR=\(sdk.cmakeFolder.path)"],
            ["--build", work.path],
        ]
        for arguments in steps {
            let (result, output, problem) = try await ProcessRunner.capture(ToolCommand(cmake, arguments, folder: work, environment: finder.environment))
            if result.wasCancelled { throw CancellationError() }
            guard result.succeeded else {
                logger.error("Analyzer", "The helper could not be built.\n\(output)\n\(problem)")
                throw AppError(title: "The helper could not be built", explanation: "XRecomp360 builds a small program that reads executables with the ReXGlue SDK. This failed for \(sdk.label).", suggestion: "Check the tools on the Recompiler page. The Logs page has the output.", details: output + "\n" + problem)
            }
        }
        try files.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !files.fileExists(atPath: program.path) { try files.moveItem(at: work.appending(path: "xexinfo"), to: program) }
        return program
    }
}

/// Files that come with the app: the helper's source, export lists of the SDK, and game profiles.
public enum AppData {
    public static let folder = Bundle.module.url(forResource: "SDKData", withExtension: nil) ?? Bundle.module.bundleURL.appending(path: "SDKData", directoryHint: .isDirectory)
}
