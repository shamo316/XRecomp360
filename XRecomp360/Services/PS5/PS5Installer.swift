import CryptoKit
import Foundation
import os
import Virtualization

public enum PS5SetupStep: String, CaseIterable, Sendable, Identifiable {
    case check, macTools, linux, packages, sources, toolkit, cxx, graphics, rexglue, compiler, converter, finish

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .check: "Check this Mac"
        case .macTools: "Get Lima and the package tools"
        case .linux: "Set up the Linux system"
        case .packages: "Install the compiler in Linux"
        case .sources: "Get the source code of the tools"
        case .toolkit: "Build the PS5 toolkit"
        case .cxx: "Build the C++ library"
        case .graphics: "Build the graphics driver"
        case .rexglue: "Get the source code of ReXGlue"
        case .compiler: "Install the compiler for Apple chips"
        case .converter: "Get the tool for small game updates"
        case .finish: "Check the result"
        }
    }
}

public enum PS5SetupEvent: Sendable {
    case step(PS5SetupStep)
    case bytes(String, ByteProgress)
    case activity(RunActivity)
    case line(OutputLine)
    /// The setup goes on without the tool for small updates.
    case noUpdates(AppError)
}

/// Sets up everything that a PS5 build needs, without tools that a person has to install first. It uses programs of macOS itself and what it downloads.
/// Everything goes into one folder. A setup that was stopped goes on at the step where it was, and a newer app repeats only what changed.
public actor PS5Installer {
    public typealias Handler = @Sendable (PS5SetupEvent) -> Void

    /// What the setup takes while it runs, with some room to spare. The finished folder is smaller.
    public static let spaceNeeded: Int64 = 15_000_000_000

    /// The folder of the setup. Lima refuses long paths, so it is not in Application Support.
    public nonisolated let root: URL
    /// The PS5 runtime that comes with the app.
    public nonisolated let backend: URL?
    private let logger: AppLogger
    private var isWorking = false

    public init(root: URL, backend: URL?, logger: AppLogger) {
        self.root = root
        self.backend = backend
        self.logger = logger
    }

    nonisolated var toolchain: URL { root.appending(path: "ps5-check", directoryHint: .isDirectory) }
    nonisolated var packageTools: URL { PS5Kit.packageTools(toolchain) }
    private nonisolated var record: URL { root.appending(path: "setup.json") }
    private nonisolated var downloads: URL { toolchain.appending(path: "downloads", directoryHint: .isDirectory) }
    private nonisolated var shared: URL { toolchain.appending(path: "shared/setup", directoryHint: .isDirectory) }
    private nonisolated var limactl: URL { toolchain.appending(path: "lima/bin/limactl") }

    // MARK: State

    /// The room that a folder takes on the disk. The disk of the Linux system looks larger than it is.
    public static func size(_ folder: URL) -> Int64 {
        var total: Int64 = 0
        for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) ?? .init() {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// The folders for a build, once every step is done.
    public nonisolated var kit: PS5Kit? {
        guard let backend, let stamps = try? stamps(), stamps.allSatisfy({ done[$0.key] == $0.value }) else { return nil }
        let kit = PS5Kit(backend: backend, toolchain: toolchain)
        return kit.isComplete ? kit : nil
    }

    /// True after the first download, also when the setup is not complete or an update of the app needs more.
    public nonisolated var hasStarted: Bool { FileManager.default.fileExists(atPath: toolchain.path) }

    private nonisolated var done: [String: String] {
        (try? Data(contentsOf: record)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    /// Up to V0.4.5 the step `sources` got ReXGlue too and wrote down this commit. It stays, so that an update does not build the tools of those setups again.
    private static let firstReXGlue = "0a5135fadf3befbf7782a7417cef68c730c5b443"

    /// What each step was made from. A step is repeated when this changes.
    nonisolated func stamps() throws -> [String: String] {
        guard let backend else { throw Self.noBackend }
        var driver = SHA256()
        for name in ["build-driver.sh", "build-test.sh", "build-app.sh"] { driver.update(data: try Data(contentsOf: backend.appending(path: "graphics/\(name)"))) }
        let include = backend.appending(path: "graphics/include")
        for name in try FileManager.default.subpathsOfDirectory(atPath: include.path).sorted() where name.hasSuffix(".h") { driver.update(data: try Data(contentsOf: include.appending(path: name))) }
        typealias Catalog = PS5SetupCatalog
        let made: [PS5SetupStep: String] = [
            .macTools: Catalog.macTools.map(\.sha256).joined(separator: " "),
            .linux: "1 \(Catalog.linuxImage.sha256) \(Catalog.linuxBase.sha256)",
            .packages: "1",
            .sources: "1 \(Catalog.commits.merging(["REXGLUE_COMMIT": Self.firstReXGlue]) { $1 }.sorted { $0.key < $1.key }.map(\.value).joined(separator: " ")) \(Catalog.meson.sha256)",
            .toolkit: "1",
            .cxx: "1 \(Catalog.llvm.sha256)",
            .graphics: "1 " + driver.finalize().map { String(format: "%02x", $0) }.joined(),
            .rexglue: "1 \(SDKCatalog.current.commit)",
            .compiler: "1",
        ]
        return Dictionary(uniqueKeysWithValues: made.map { ($0.key.rawValue, $0.value) })
    }

    private func save(_ done: [String: String]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(done).write(to: record, options: .atomic)
    }

    // MARK: Setup

    /// `log` gets the whole output of the tools, and replaces the one of the last setup.
    @discardableResult
    public func install(log: URL? = nil, onEvent: @escaping Handler) async throws -> PS5Kit {
        guard let backend else { throw Self.noBackend }
        try begin()
        defer { isWorking = false }
        let onEvent = log.map { Self.recording(to: $0, onEvent) } ?? onEvent
        let files = FileManager.default, stamps = try stamps(), kit = PS5Kit(backend: backend, toolchain: toolchain)
        logger.info("PS5", "Setting up the PS5 build tools in \(root.path).")
        onEvent(.step(.check))
        try await checkMac()
        if files.isExecutableFile(atPath: limactl.path), await kit.isUsedByAnotherBuild { throw Self.inUse }
        for folder in [downloads, shared, packageTools] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        // The person's Time Machine need not keep gigabytes that can be made again.
        var excluded = root, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        try writeScripts()

        do {
            var repeatsRest = false
            for step in PS5SetupStep.allCases {
                try Task.checkCancellation()
                guard let stamp = stamps[step.rawValue] else { continue }
                // The package tools stand alone. Each step in Linux builds on the ones before.
                if done[step.rawValue] == stamp, !(repeatsRest && step != .macTools) { continue }
                if step != .macTools { repeatsRest = true }
                var record = done
                record[step.rawValue] = nil
                if step != .macTools { for later in PS5SetupStep.allCases.drop(while: { $0 != step }) { record[later.rawValue] = nil } }
                try save(record)
                onEvent(.step(step))
                logger.info("PS5", step.title)
                try await run(step, kit: kit, onEvent)
                record[step.rawValue] = stamp
                try save(record)
            }
            try await addConverter(kit, onEvent)
            onEvent(.step(.finish))
            try await startLinux(onEvent)
            let missing = await PS5Toolchain(folder: toolchain, backend: backend).report().filter { $0.state != .present && $0.part != .testProgram }
            guard missing.isEmpty else {
                // The next try makes everything in Linux again.
                try save(done.filter { $0.key == PS5SetupStep.macTools.rawValue })
                throw AppError(title: "The PS5 build tools are not complete", explanation: missing.map { "\($0.part.title): \($0.detail)" }.joined(separator: "\n"), suggestion: "Choose Set Up again. It makes the Linux system new.")
            }
            await stopLinux()
            for folder in [downloads, shared] { try? files.removeItem(at: folder) }
            logger.info("PS5", "The PS5 build tools are ready.")
            return kit
        } catch {
            await stopLinux()
            if Task.isCancelled { throw CancellationError() }
            logger.error("PS5", "The setup stopped. \((error as? AppError)?.explanation ?? error.localizedDescription)")
            throw error
        }
    }

    /// What the exit codes of this step in `linux.sh` mean.
    private static let converterProblems: [Int32: String] = [
        65: "The download of the tool for small updates is not the expected one, so it was not used.",
        69: "The tool for small updates could not be downloaded.",
        70: "The tool for small updates could not be built.",
    ]

    /// Without it everything but small updates works, so a problem here does not stop the setup.
    private func addConverter(_ kit: PS5Kit, _ onEvent: @escaping Handler) async throws {
        let step = PS5SetupStep.converter
        guard done[step.rawValue] != PS5SetupCatalog.converterStamp else { return }
        onEvent(.step(step))
        logger.info("PS5", step.title)
        do {
            try await run(step, kit: kit, onEvent)
            try save(done.merging([step.rawValue: PS5SetupCatalog.converterStamp]) { $1 })
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            var problem = AppError.wrap(error, title: "", suggestion: "")
            problem.title = "Small updates are not ready yet"
            problem.suggestion = Self.converterProblems[69] == problem.explanation ? "Check the internet connection, then choose Continue Setup again." : "Choose Continue Setup again. Making a .pkg works without it."
            logger.warning("PS5", "Small game updates cannot be made yet, everything else works. \(problem.explanation)")
            onEvent(.line(OutputLine(.app, "Small game updates cannot be made yet, everything else works. \(problem.explanation)")))
            onEvent(.noUpdates(problem))
        }
    }

    /// Deletes the folder of the setup. Projects and packages are elsewhere.
    public func remove() async throws {
        try begin()
        defer { isWorking = false }
        if let backend, FileManager.default.isExecutableFile(atPath: limactl.path), await PS5Kit(backend: backend, toolchain: toolchain).isUsedByAnotherBuild { throw Self.inUse }
        await stopLinux()
        for item in [record, toolchain, packageTools] where FileManager.default.fileExists(atPath: item.path) { try FileManager.default.removeItem(at: item) }
        logger.info("PS5", "Removed the PS5 build tools from \(root.path).")
    }

    private static func recording(to file: URL, _ onEvent: @escaping Handler) -> Handler {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = OSAllocatedUnfairLock(uncheckedState: try? FileHandle(forWritingTo: file))
        return { event in
            let text: String? = switch event {
            case .step(let step): "=== \(Date.now.formatted(date: .omitted, time: .standard)) \(step.title)"
            case .line(let line): line.text
            case .bytes, .activity, .noUpdates: nil
            }
            if let text { handle.withLock { try? $0?.write(contentsOf: Data((text + "\n").utf8)) } }
            onEvent(event)
        }
    }

    private func begin() throws {
        guard !isWorking else { throw Self.inUse }
        isWorking = true
    }

    private func checkMac() async throws {
        // The socket of the virtual machine is the longest path, and macOS allows 103 bytes.
        let socket = toolchain.appending(path: "home/ps5check/ssh.sock.1234567890123456").path
        guard socket.utf8.count <= 103 else {
            throw AppError(title: "The path of the setup is too long", explanation: "\(root.path) is \(socket.utf8.count - 103) characters too long for the virtual machine.", suggestion: "Use a Mac account with a shorter name.")
        }
        if done[PS5SetupStep.graphics.rawValue] == nil {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Recompiler.requireSpace(Self.spaceNeeded - Self.size(root), at: root, suggestion: "Free some space on this disk and choose Set Up again.")
        } else {
            try Recompiler.requireSpace(4 << 30, at: root, suggestion: "Free some space on this disk and choose Continue Setup again.")
        }
        // The app is for Apple silicon only, but Xcode also compiles a package for Intel in a Release build, and this class is missing there.
        #if arch(arm64)
        switch VZLinuxRosettaDirectoryShare.availability {
        case .installed: break
        case .notInstalled:
            // macOS asks the person itself.
            do { try await VZLinuxRosettaDirectoryShare.installRosetta() } catch {
                throw AppError(title: "Rosetta is needed", explanation: "The PS5 compiler runs in Linux with Apple's Rosetta, and it was not installed. \(error.localizedDescription)", suggestion: "Choose Set Up again and allow macOS to install Rosetta.")
            }
        default:
            throw AppError(title: "This macOS cannot run the Linux system", explanation: "The PS5 compiler needs Apple's Rosetta for Linux, and macOS says that it is not supported here.", suggestion: "It works on a Mac with Apple silicon that is not itself a virtual machine.")
        }
        #endif
    }

    private func writeScripts() throws {
        let source = AppData.folder.appending(path: "ps5-setup"), files = FileManager.default
        for (name, folder) in [("vm.sh", toolchain), ("start.sh", toolchain), ("linux.sh", shared)] {
            let file = folder.appending(path: name)
            try Data(contentsOf: source.appending(path: name)).write(to: file, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
    }

    /// Half of a small Mac's memory at most, so that it stays usable.
    static func machine(_ template: String, folder: URL, cores: Int, memory: UInt64) -> String {
        template.replacing("@FOLDER@", with: folder.path).replacing("@CPUS@", with: "\(min(8, max(2, cores)))").replacing("@MEMORY@", with: "\(min(8, max(4, memory >> 31)))")
    }

    private func run(_ step: PS5SetupStep, kit: PS5Kit, _ onEvent: @escaping Handler) async throws {
        let files = FileManager.default
        switch step {
        case .check, .finish: break
        case .macTools: try await installMacTools(onEvent)
        case .linux:
            let image = try await fetch(PS5SetupCatalog.linuxImage, onEvent), base = try await fetch(PS5SetupCatalog.linuxBase, onEvent)
            try place(base, "base.tar.gz")
            if files.fileExists(atPath: toolchain.appending(path: "home/ps5check").path) {
                // Only the machine of this setup, which has no finished system in it.
                try await tool(limactl, ["delete", "--force", "ps5check"], onEvent)
            }
            let template = try String(contentsOf: AppData.folder.appending(path: "ps5-setup/machine.yaml"), encoding: .utf8)
            let machine = Self.machine(template, folder: toolchain, cores: ProcessInfo.processInfo.activeProcessorCount, memory: ProcessInfo.processInfo.physicalMemory)
            try Data(machine.utf8).write(to: toolchain.appending(path: "ps5check.yaml"), options: .atomic)
            _ = image
            try await tool(kit.startScript, [], onEvent)
            try await tool(toolchain.appending(path: "vm.sh"), ["bash", "/shared/setup/linux.sh", "base"], onEvent)
            try await tool(kit.startScript, [], onEvent)
        case .packages: try await inLinux("packages", onEvent)
        case .sources:
            try place(try await fetch(PS5SetupCatalog.meson, onEvent), "meson.tar.gz")
            try await inLinux("sources", onEvent)
        case .toolkit: try await inLinux("toolkit", onEvent)
        case .cxx:
            try place(try await fetch(PS5SetupCatalog.llvm, onEvent), "llvm.tar.xz")
            try await inLinux("cxx", onEvent)
        case .rexglue: try await inLinux("rexglue", onEvent)
        case .converter: try await inLinux("converter", reasons: Self.converterProblems, onEvent)
        case .compiler:
            try await startLinux(onEvent)
            try await tool(toolchain.appending(path: "vm.sh"), ["bash", "/shared/setup/linux.sh", "compiler"], onEvent)
            // This shows it to the x86-64 system, where it then has to start.
            try await tool(kit.startScript, [], onEvent)
            try await tool(toolchain.appending(path: "vm.sh"), ["x64", "env", "LLVM_CONFIG=/usr/lib/llvm-20-arm64/bin/llvm-config", "/root/ps5sdk/bin/prospero-clang", "--version"], onEvent)
        case .graphics:
            try await startLinux(onEvent)
            try await tool(kit.backend.appending(path: "graphics/build-on-mac.sh"), [], extra: ["OUT": "none"], onEvent)
        }
    }

    private func installMacTools(_ onEvent: @escaping Handler) async throws {
        let archive = try await fetch(PS5SetupCatalog.lima, onEvent)
        try await replace(toolchain.appending(path: "lima")) { try await self.tool(URL(filePath: "/usr/bin/tar"), ["-xzf", archive.path, "-C", $0.path], onEvent) }
        let zip = try await fetch(PS5SetupCatalog.ultraPack, onEvent)
        try await replace(packageTools.appending(path: "ultrapack")) { try await self.tool(URL(filePath: "/usr/bin/ditto"), ["-x", "-k", zip.path, $0.path], onEvent) }
        let image = try await fetch(PS5SetupCatalog.packwright, onEvent)
        try await replace(packageTools.appending(path: "packwright")) { folder in
            let mount = self.toolchain.appending(path: ".packwright-image"), hdiutil = URL(filePath: "/usr/bin/hdiutil")
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            try await self.tool(hdiutil, ["attach", image.path, "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path], onEvent)
            let copy: Result<Void, any Error>
            do { copy = .success(try await self.tool(URL(filePath: "/usr/bin/ditto"), [mount.appending(path: "Packwright.app").path, folder.appending(path: "Packwright.app").path], onEvent)) } catch { copy = .failure(error) }
            // A cancelled task would not start it, so it runs in a task of its own.
            let detach = ToolCommand(hdiutil, ["detach", mount.path, "-force"], folder: self.toolchain, environment: self.environment([:]))
            _ = await Task { try? await ProcessRunner.capture(detach) }.value
            try? FileManager.default.removeItem(at: mount)
            try copy.get()
        }
        guard PS5Toolchain.packager(beside: toolchain).state == .present else {
            throw AppError(title: "The package tools have an unexpected layout", explanation: PS5Toolchain.packager(beside: toolchain).detail, suggestion: "This is a problem of XRecomp360.")
        }
    }

    /// Fills a new folder and puts it in place of the old one only when that worked.
    private func replace(_ folder: URL, _ fill: (URL) async throws -> Void) async throws {
        let files = FileManager.default, new = folder.deletingLastPathComponent().appending(path: ".new-\(folder.lastPathComponent)", directoryHint: .isDirectory)
        try? files.removeItem(at: new)
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: new) }
        try await fill(new)
        if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
        try files.moveItem(at: new, to: folder)
    }

    // MARK: Tools

    private func fetch(_ file: PS5SetupCatalog.File, _ onEvent: @escaping Handler) async throws -> URL {
        try await Self.fetch(file, into: downloads, logger: logger, onEvent)
    }

    /// A file that is there already is used again when it is the right one.
    static func fetch(_ file: PS5SetupCatalog.File, into folder: URL, logger: AppLogger, _ onEvent: @escaping Handler) async throws -> URL {
        let files = FileManager.default, target = folder.appending(path: file.name), partial = folder.appending(path: file.name + ".part")
        if files.fileExists(atPath: target.path), try await FileFingerprinter.fingerprint(target).sha256 == file.sha256 { return target }
        for old in [target, partial] { try? files.removeItem(at: old) }
        onEvent(.line(OutputLine(.app, "Downloading \(file.url.absoluteString)")))
        logger.info("PS5", "Downloading \(file.url.absoluteString)")
        try await FileDownloader.download(file.url, to: partial) { onEvent(.bytes(file.name, $0)) }
        let checksum = try await FileFingerprinter.fingerprint(partial).sha256
        guard checksum == file.sha256 else {
            try? files.removeItem(at: partial)
            throw AppError(title: "The download is not the expected file", explanation: "The SHA-256 of \(file.name) does not match, so it was deleted without being used.", suggestion: "Try again. If it happens again, do not use the file.",
                           details: "Expected \(file.sha256)\nReceived \(checksum ?? "nothing")")
        }
        try files.moveItem(at: partial, to: target)
        return target
    }

    /// Linux sees only the shared folder. The copy shares its data with the download.
    private func place(_ file: URL, _ name: String) throws {
        let target = shared.appending(path: name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: file, to: target)
    }

    private func inLinux(_ step: String, reasons: [Int32: String] = [:], _ onEvent: @escaping Handler) async throws {
        try await startLinux(onEvent)
        let rexglue = ["REXGLUE_COMMIT": SDKCatalog.current.commit, "REXGLUE_VERSION": SDKCatalog.current.version]
        let commits = PS5SetupCatalog.commits.merging(rexglue) { $1 }.merging(PS5SetupCatalog.converter) { $1 }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        try await tool(toolchain.appending(path: "vm.sh"), ["x64", "env"] + commits + ["bash", "/shared/setup/linux.sh", step], reasons: reasons, onEvent)
    }

    private func startLinux(_ onEvent: @escaping Handler) async throws {
        guard let backend, !(await PS5Kit(backend: backend, toolchain: toolchain).isLinuxRunning) else { return }
        try await tool(toolchain.appending(path: "start.sh"), [], onEvent)
    }

    private func stopLinux() async {
        guard FileManager.default.isExecutableFile(atPath: limactl.path) else { return }
        let stop = ToolCommand(toolchain.appending(path: "start.sh"), ["stop"], folder: toolchain, environment: environment([:]))
        let force = ToolCommand(limactl, ["stop", "--force", "ps5check"], folder: toolchain, environment: environment([:]))
        // A cancelled task would not start them, so they run in a task of their own.
        await Task {
            if (try? await ProcessRunner.capture(stop))?.result.succeeded != true { _ = try? await ProcessRunner.capture(force) }
        }.value
    }

    private nonisolated func environment(_ extra: [String: String]) -> [String: String] {
        // Only programs of macOS, so that the setup never depends on what else is on this Mac.
        ToolFinder(standardFolders: []).environment.merging(["LIMA_HOME": toolchain.appending(path: "home").path, "PS5_CHECK": toolchain.path]) { $1 }.merging(extra) { $1 }
    }

    private func tool(_ program: URL, _ arguments: [String], extra: [String: String] = [:], reasons: [Int32: String] = [:], _ onEvent: @escaping Handler) async throws {
        try await Self.run(ToolCommand(program, arguments, folder: toolchain, environment: environment(extra)), reasons: reasons, onEvent)
    }

    static func run(_ command: ToolCommand, reasons: [Int32: String] = [:], _ onEvent: @escaping Handler) async throws {
        onEvent(.line(OutputLine(.app, "$ \(command.display)")))
        let tail = LineTail()
        let result = try await ProcessRunner.run(command) { line in
            if let match = line.text.firstMatch(of: /^\[(\d+)\/(\d+)\]\s/) { onEvent(.activity(RunActivity("Building", step: Int(match.1), totalSteps: Int(match.2)))) }
            tail.add(line.text)
            onEvent(.line(line))
        }
        if result.wasCancelled { throw CancellationError() }
        guard result.succeeded else {
            throw AppError(title: "A step of the setup failed", explanation: reasons[result.status] ?? "\(command.executable.lastPathComponent) ended with code \(result.status).",
                           suggestion: "Check the internet connection and the free space, then choose Set Up again. It goes on where it stopped.", details: "\(command.display)\n\(tail.text)")
        }
    }

    private static let inUse = AppError(title: "The PS5 build tools are in use", explanation: "A build or another setup runs in the Linux system.", suggestion: "Wait until it has ended.")
    private static let noBackend = AppError(title: "The PS5 runtime is not in the app", explanation: "This copy of XRecomp360 was built without it.", suggestion: "Build the app with tools/build.sh, or choose the folder xrecomp360-ps5-runtime under PS5 Backend.")
}

/// CMake and Ninja for programs that run on this Mac. A `.pkg` does not need them.
public struct MacBuildTools: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// For `ToolFinder`.
    public var programFolders: [URL] { [folder.appending(path: "CMake.app/Contents/bin", directoryHint: .isDirectory), folder.appending(path: "ninja", directoryHint: .isDirectory)] }

    public static var bytes: Int64 { PS5SetupCatalog.buildTools.reduce(0) { $0 + $1.bytes } }

    public func install(logger: AppLogger, onEvent: @escaping PS5Installer.Handler) async throws {
        let files = FileManager.default, work = folder.appending(path: ".setup-\(UUID().uuidString)", directoryHint: .isDirectory)
        let environment = ToolFinder(standardFolders: []).environment, ninja = work.appending(path: "ninja", directoryHint: .isDirectory)
        try files.createDirectory(at: ninja, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        let cmake = try await PS5Installer.fetch(PS5SetupCatalog.cmake, into: work, logger: logger, onEvent)
        let zip = try await PS5Installer.fetch(PS5SetupCatalog.ninja, into: work, logger: logger, onEvent)
        try await PS5Installer.run(ToolCommand(URL(filePath: "/usr/bin/tar"), ["-xzf", cmake.path, "-C", work.path, "--strip-components", "1"], folder: work, environment: environment), onEvent)
        try await PS5Installer.run(ToolCommand(URL(filePath: "/usr/bin/ditto"), ["-x", "-k", zip.path, ninja.path], folder: work, environment: environment), onEvent)
        for name in ["CMake.app", "ninja"] {
            let target = folder.appending(path: name)
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
            try files.moveItem(at: work.appending(path: name), to: target)
        }
    }
}
