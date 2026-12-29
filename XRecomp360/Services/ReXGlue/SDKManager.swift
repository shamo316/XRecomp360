import Foundation

public enum SDKSetupEvent: Sendable {
    case step(String)
    case bytes(ByteProgress)
    case activity(RunActivity)
    case line(OutputLine)
}

public enum SDKResolution: Sendable, Equatable {
    case ready(SDKInstallation)
    /// No SDK is set up at all.
    case noneInstalled
    /// The project is pinned to an SDK that is not here. `available` could be used instead, if the person agrees.
    case pinnedMissing(version: String, commit: String?, available: SDKInstallation?)
}

/// Finds, checks and sets up ReXGlue SDKs. Several versions can be installed side by side.
public actor SDKManager {
    public typealias Handler = @Sendable (SDKSetupEvent) -> Void

    private let libraryURL: URL
    private let logger: AppLogger
    private let tools: @Sendable () -> ToolFinder
    private let registry: URL
    private var openLibrary: LibraryDatabase?
    /// Two games that are read at once wait for the same setup.
    private var settingUp: Task<SDKInstallation, any Error>?
    public nonisolated let sdkFolder: URL
    /// The folder with the package that comes with the app.
    private let packages: URL?

    /// `registry` is CMake's list of installed packages. The app reads it to find an SDK that is already on this Mac.
    public init(
        libraryURL: URL, sdkFolder: URL, packages: URL?, logger: AppLogger, tools: @escaping @Sendable () -> ToolFinder,
        registry: URL = URL.homeDirectory.appending(path: ".cmake/packages/rexglue")
    ) {
        self.libraryURL = libraryURL
        self.sdkFolder = sdkFolder
        self.packages = packages
        self.logger = logger
        self.tools = tools
        self.registry = registry
    }

    // MARK: The list

    /// The SDKs in the list that are still on disk, newest first.
    public func installed() throws -> [SDKInstallation] {
        try library().sdks().filter { Self.looksLikeSDK($0.folder) }
    }

    /// SDKs that are on this Mac but not in the list. They are only offered, never used without being asked.
    public func found() throws -> [URL] {
        let known = Set(try library().sdks().map { PathValidator.canonicalPath($0.folder) })
        let entries = (try? FileManager.default.contentsOfDirectory(at: registry, includingPropertiesForKeys: nil)) ?? []
        var seen: Set<String> = []
        return entries.compactMap { try? String(contentsOf: $0, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("/") }
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
            .filter { Self.looksLikeSDK($0) && !known.contains(PathValidator.canonicalPath($0)) && seen.insert(PathValidator.canonicalPath($0)).inserted }
    }

    /// The SDK for a project: one that fits its pin, or the newest one for a project without a pin.
    public func resolve(version: String?, commit: String?) throws -> SDKResolution {
        let installed = try installed()
        guard let newest = installed.first else {
            return version.map { .pinnedMissing(version: $0, commit: commit, available: nil) } ?? .noneInstalled
        }
        guard let version else { return .ready(newest) }
        if let match = installed.first(where: { $0.satisfies(version: version, commit: commit) }) { return .ready(match) }
        return .pinnedMissing(version: version, commit: commit, available: newest)
    }

    /// The SDK that this version of the app was made for, which the PS5 version needs. Sets it up from the app when it is not there.
    public func current(onEvent: @escaping Handler) async throws -> SDKInstallation {
        let release = SDKCatalog.current
        if let sdk = try installed().first(where: { $0.satisfies(version: release.version, commit: release.commit) }), !isOutdated(sdk, release) { return sdk }
        let task = settingUp ?? Task { try await installPackage(release, onEvent: onEvent) }
        settingUp = task
        defer { settingUp = nil }
        return try await task.value
    }

    /// Removes an SDK from the list. Its files stay where they are.
    public func remove(_ id: UUID) throws {
        try library().removeSDK(id)
        logger.info("SDK", "Removed a ReXGlue SDK from the list. Its files were not changed.")
    }

    /// Whether the app unpacked this SDK from another package of the same version, and carries the package of this release.
    private func isOutdated(_ sdk: SDKInstallation, _ release: SDKCatalog.Release) -> Bool {
        sdk.kind == .prebuilt && sdk.packageSHA256 != release.packageSHA256 && sdk.folder.lastPathComponent == release.folderName
            && package(of: release) != nil
    }

    private func package(of release: SDKCatalog.Release) -> URL? {
        packages.map { $0.appending(path: release.packageName) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    // MARK: Using an SDK that is already there

    @discardableResult
    public func add(folder: URL) async throws -> SDKInstallation {
        let folder = try Self.sdkRoot(from: folder)
        return try await register(folder, kind: .chosenFolder, commit: await sourceCommit(of: folder), checksum: nil)
    }

    private func register(_ folder: URL, kind: SDKKind, commit: String?, checksum: String?) async throws -> SDKInstallation {
        let version = try await readVersion(folder)
        let sdk = SDKInstallation(folder: folder.standardizedFileURL, version: version, commit: commit, kind: kind, packageSHA256: checksum)
        try library().put(sdk)
        logger.info("SDK", "Added \(sdk.label) from \(sdk.folder.path).")
        return sdk
    }

    static func looksLikeSDK(_ folder: URL) -> Bool {
        FileManager.default.isExecutableFile(atPath: folder.appending(path: "bin/rexglue").path)
            && FileManager.default.fileExists(atPath: folder.appending(path: "lib/cmake/rexglue/rexglueConfig.cmake").path)
    }

    /// Accepts the SDK folder itself, the folder above it, or a source folder that was built.
    static func sdkRoot(from folder: URL) throws -> URL {
        let preset = SDKCatalog.preset
        let candidates = [folder, folder.appending(path: preset), folder.appending(path: "out/install/\(preset)")]
        if let match = candidates.first(where: looksLikeSDK) { return URL(filePath: match.path, directoryHint: .isDirectory) }
        throw AppError(
            title: "This is not a ReXGlue SDK",
            explanation: "\(folder.path) has no bin/rexglue and lib/cmake/rexglue. A source folder has them only after it was built and installed.",
            suggestion: "Choose the unpacked package, or let XRecomp360 download it."
        )
    }

    private func readVersion(_ folder: URL) async throws -> String {
        let tool = folder.appending(path: "bin/rexglue")
        let (result, output, errors) = try await ProcessRunner.capture(ToolCommand(tool, ["--version"], folder: folder, environment: tools().environment))
        guard result.succeeded, let version = output.split(separator: "\n").first.flatMap({ ToolVersion(String($0)) }) else {
            throw AppError(
                title: "ReXGlue did not start",
                explanation: "\(tool.path) ended \(result.endedBySignal ? "with signal" : "with code") \(result.status).",
                suggestion: "If macOS blocked it, open System Settings, Privacy & Security, and allow it there. XRecomp360 does not remove that protection.",
                details: [output, errors].joined(separator: "\n")
            )
        }
        return version.description
    }

    /// The commit of an SDK that was installed inside its own source folder. Local changes make it unknown.
    private func sourceCommit(of folder: URL) async -> String? {
        let source = folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: source.appending(path: "cmake/rexglue_sdk.cmake").path),
              FileManager.default.fileExists(atPath: source.appending(path: ".git").path) else { return nil }
        guard let status = try? await git(["status", "--porcelain", "--untracked-files=no", "--ignore-submodules=untracked"], in: source), status.isEmpty else { return nil }
        return try? await git(["rev-parse", "HEAD"], in: source)
    }

    private func git(_ arguments: [String], in folder: URL) async throws -> String? {
        let finder = tools()
        guard let git = finder.locate("git") else { return nil }
        let (result, output, _) = try await ProcessRunner.capture(ToolCommand(git, arguments, folder: folder, environment: finder.environment))
        return result.succeeded ? output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    // MARK: Prebuilt package

    /// Checks the SHA-256 of the package in the app, unpacks it and adds it to the list. It takes the place of an older package of the same version.
    public func installPackage(_ release: SDKCatalog.Release = SDKCatalog.current, onEvent: @escaping Handler) async throws -> SDKInstallation {
        let destination = sdkFolder.appending(path: release.folderName, directoryHint: .isDirectory)
        let isThere = Self.looksLikeSDK(destination)
        let known = try library().sdks().first { PathValidator.canonicalPath($0.folder) == PathValidator.canonicalPath(destination) }
        if isThere, package(of: release) == nil || known?.packageSHA256 == release.packageSHA256 {
            onEvent(.step("Checking the SDK that is already there"))
            return try await register(destination, kind: .prebuilt, commit: release.commit, checksum: known?.packageSHA256)
        }
        if !isThere { try requireFree(destination) }
        let work = try workFolder()
        defer { try? FileManager.default.removeItem(at: work) }

        onEvent(.step("Checking the SHA-256"))
        guard let package = package(of: release) else {
            throw AppError(title: "ReXGlue is not in this copy of the app", explanation: "\(release.packageName) is missing.", suggestion: "Install XRecomp360 again from its .dmg.")
        }
        let checksum = try await FileFingerprinter.fingerprint(package).sha256
        guard checksum == release.packageSHA256 else {
            throw AppError(
                title: "The ReXGlue package in the app is damaged",
                explanation: "Its SHA-256 is not the expected one, so it was not unpacked.",
                suggestion: "Install XRecomp360 again from its .dmg.",
                details: "Expected \(release.packageSHA256)\nReceived \(checksum ?? "nothing")"
            )
        }

        onEvent(.step("Unpacking"))
        let unpacked = work.appending(path: "unpacked", directoryHint: .isDirectory)
        try await require(ToolCommand(URL(filePath: "/usr/bin/ditto"), ["-x", "-k", package.path, unpacked.path], folder: work, environment: tools().environment), "The package could not be unpacked", onEvent)
        let root = unpacked.appending(path: release.packageRoot, directoryHint: .isDirectory)
        guard Self.looksLikeSDK(root) else {
            throw AppError(title: "The package has an unexpected layout", explanation: "It has no \(release.packageRoot)/bin/rexglue.", suggestion: "Build the SDK from source instead.")
        }
        logger.info("SDK", "Quarantine mark on the unpacked tool: \(Self.hasQuarantineMark(root.appending(path: "bin/rexglue")) ? "yes" : "no")")

        onEvent(.step("Starting ReXGlue once"))
        _ = try await readVersion(root)
        try Task.checkCancellation()
        if isThere {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: root)
            logger.info("SDK", "Replaced an older package of ReXGlue \(release.version).")
        } else {
            try FileManager.default.moveItem(at: root, to: destination)
        }
        return try await register(destination, kind: .prebuilt, commit: release.commit, checksum: release.packageSHA256)
    }

    static func hasQuarantineMark(_ file: URL) -> Bool { getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0 }

    // MARK: Source build

    /// Clones the release tag from the official repository, checks its commit, and builds and installs it as its documentation says.
    public func buildFromSource(_ release: SDKCatalog.Release = SDKCatalog.current, onEvent: @escaping Handler) async throws -> SDKInstallation {
        let finder = tools()
        let reports = await finder.report()
        let problems = reports.filter { !$0.isReady }
        guard problems.isEmpty, let git = finder.locate("git"), let cmake = finder.locate("cmake"),
              let vulkan = reports.first(where: { $0.tool == .vulkanSDK })?.location else {
            throw AppError(
                title: "Tools for a source build are missing",
                explanation: "Not ready: \(problems.map(\.tool.title).joined(separator: ", ")).",
                suggestion: problems.map(\.tool.installHint).joined(separator: " ")
            )
        }
        let source = sdkFolder.appending(path: "source-\(release.folderName)", directoryHint: .isDirectory)
        let preset = SDKCatalog.preset
        var environment = finder.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        // The part of the Vulkan SDK's setup-env.sh that CMake needs.
        environment["VULKAN_SDK"] = vulkan.path
        environment["PATH"] = (environment["PATH"] ?? "") + ":" + vulkan.appending(path: "bin").path

        if !FileManager.default.fileExists(atPath: source.path) {
            onEvent(.step("Downloading the source code"))
            let work = try workFolder()
            defer { try? FileManager.default.removeItem(at: work) }
            let clone = work.appending(path: "source", directoryHint: .isDirectory)
            try await require(ToolCommand(git, [
                "clone", "--progress", "--branch", release.sourceTag, "--depth", "1", "--recurse-submodules", "--shallow-submodules",
                release.sourceURL.absoluteString, clone.path,
            ], folder: work, environment: environment), "The source code could not be downloaded", onEvent)
            try Task.checkCancellation()
            try requireFree(source)
            try FileManager.default.moveItem(at: clone, to: source)
        }
        onEvent(.step("Checking the source commit"))
        let commit = try await self.git(["rev-parse", "HEAD"], in: source)
        guard commit == release.commit else {
            throw AppError(
                title: "The source code is not the expected version",
                explanation: "\(source.path) is at commit \(commit ?? "unknown"), and this app expects \(release.commit).",
                suggestion: "Move that folder away and try again."
            )
        }
        if let patch = SDKCatalog.patch(for: release) {
            // After a build that was stopped, the change is there already.
            let isThere = try await ProcessRunner.capture(ToolCommand(git, ["apply", "--reverse", "--check", patch.path], folder: source, environment: environment)).result.succeeded
            if !isThere { try await require(ToolCommand(git, ["apply", patch.path], folder: source, environment: environment), "The change for the Mac does not fit the source code", onEvent) }
        }
        onEvent(.step("Configuring"))
        try await require(ToolCommand(cmake, ["--preset", preset], folder: source, environment: environment), "ReXGlue could not be configured", onEvent)
        onEvent(.step("Building"))
        try await require(ToolCommand(cmake, ["--build", "out/build/\(preset)", "--target", "install"], folder: source, environment: environment), "ReXGlue could not be built", onEvent)
        onEvent(.step("Starting ReXGlue once"))
        let installed = source.appending(path: "out/install/\(preset)", directoryHint: .isDirectory)
        guard Self.looksLikeSDK(installed) else {
            throw AppError(title: "The build made no SDK", explanation: "There is no SDK in \(installed.path).", suggestion: "Read the output for the reason.")
        }
        return try await register(installed, kind: .sourceBuild, commit: release.commit, checksum: nil)
    }

    // MARK: Helpers

    /// Runs a setup tool and turns a failure into an error with the last lines of its output.
    private func require(_ command: ToolCommand, _ title: String, _ onEvent: @escaping Handler) async throws {
        onEvent(.line(OutputLine(.app, "$ \(command.display)")))
        logger.info("SDK", command.display)
        let tail = LineTail()
        let result = try await ProcessRunner.run(command) { line in
            // Git prints one line for each percent.
            if let match = line.text.wholeMatch(of: /(?:remote: )?(.+?): +(\d+)% \((\d+)\/(\d+)\).*/), match.2 != "100" {
                onEvent(.activity(RunActivity(String(match.1), step: Int(match.3), totalSteps: Int(match.4))))
                return
            }
            if let match = line.text.wholeMatch(of: /\[(\d+)\/(\d+)\] (.+)/) {
                onEvent(.activity(RunActivity("Building", step: Int(match.1), totalSteps: Int(match.2))))
            }
            tail.add(line.text)
            onEvent(.line(line))
        }
        if result.wasCancelled { throw CancellationError() }
        guard result.succeeded else {
            throw AppError(title: title, explanation: "\(command.executable.lastPathComponent) ended with code \(result.status).",
                           suggestion: "Read the output for the reason, then try again.", details: "\(command.display)\n\(tail.text)")
        }
    }

    private func workFolder() throws -> URL {
        let folder = sdkFolder.appending(path: ".setup-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw AppError.wrap(error, title: "The SDK folder could not be created", suggestion: "Check that you can write to \(sdkFolder.path).")
        }
        return folder
    }

    private func requireFree(_ destination: URL) throws {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw AppError(title: "The SDK folder is in use", explanation: "\(destination.path) exists but does not hold a complete SDK.", suggestion: "Move that folder away and try again. XRecomp360 did not delete it.")
        }
    }

    private func library() throws -> LibraryDatabase {
        if let openLibrary { return openLibrary }
        let library = try LibraryDatabase(url: libraryURL)
        openLibrary = library
        return library
    }
}
