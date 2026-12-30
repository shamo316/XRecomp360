import Foundation
import os
import Testing
import Virtualization
@testable import XRecomp360Core

@Suite struct PS5InstallerTests {
    let sandbox: Sandbox
    let logger: AppLogger
    init() throws {
        sandbox = try Sandbox()
        logger = AppLogger(folder: sandbox.url("logs"))
    }

    private var repositoryRuntime: URL { LiveSDK.repository.appending(path: "xrecomp360-ps5-runtime", directoryHint: .isDirectory) }

    @Test func usesOnlyTheExpectedDownload() async throws {
        let source = try sandbox.file("web/tool.zip", "the right file"), folder = try sandbox.folder("downloads")
        let sum = try #require(try await FileFingerprinter.fingerprint(source).sha256)
        let wrong = PS5SetupCatalog.File(url: source, bytes: 0, sha256: String(repeating: "0", count: 64))
        await #expect { try await PS5Installer.fetch(wrong, into: folder, logger: logger) { _ in } } throws: { ($0 as? AppError)?.title == "The download is not the expected file" }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)

        let right = PS5SetupCatalog.File(url: source, bytes: 0, sha256: sum)
        try sandbox.file("downloads/tool.zip", "damaged")
        let file = try await PS5Installer.fetch(right, into: folder, logger: logger) { _ in }
        #expect(try String(contentsOf: file, encoding: .utf8) == "the right file")
        try FileManager.default.removeItem(at: source)
        #expect(try await PS5Installer.fetch(right, into: folder, logger: logger) { _ in } == file, "It is there already")
    }

    @Test func fitsTheMachineToTheMac() throws {
        let template = try String(contentsOf: AppData.folder.appending(path: "ps5-setup/machine.yaml"), encoding: .utf8)
        let large = PS5Installer.machine(template, folder: URL(filePath: "/a"), cores: 24, memory: 64 << 30)
        #expect(large.contains("cpus: 8\n") && large.contains("memory: 8GiB") && large.contains("\"/a/shared\"") && !large.contains("@"))
        #expect(PS5Installer.machine(template, folder: URL(filePath: "/a"), cores: 8, memory: 8 << 30).contains("memory: 4GiB"))
    }

    @Test func offersNoToolsBeforeTheSetupIsDone() throws {
        let installer = PS5Installer(root: sandbox.url("tools"), backend: repositoryRuntime, logger: logger)
        #expect(installer.kit == nil && !installer.hasStarted)
        try sandbox.file("tools/setup.json", "{\"linux\": \"old\"}")
        try sandbox.folder("tools/ps5-check")
        #expect(installer.kit == nil && installer.hasStarted)
    }

    /// The step as V0.4.5 wrote it down. If this changes, an update builds all tools in Linux again, which takes most of the setup's time.
    @Test func keepsTheToolsOfAnOlderSetup() throws {
        let stamps = try PS5Installer(root: sandbox.url("tools"), backend: repositoryRuntime, logger: logger).stamps()
        #expect(stamps["sources"] == "1 25771336e69cad54f8d8a6dacdfa198fd00cf9a9 dfcd88c5b30c6afd60a8ee771e46fef23e6a6aa0 0a5135fadf3befbf7782a7417cef68c730c5b443 7f492b4c6f67a4e8c8c67a4272cfeef22abea9cc 1eca49eb6c26d58bbee67fd3337d8ef557c0804e30a6d16bfdf269db997464de")
        #expect(stamps["rexglue"]?.contains(SDKCatalog.current.commit) == true)
        let steps = PS5SetupStep.allCases
        #expect(steps.firstIndex(of: .rexglue)! > steps.firstIndex(of: .graphics)!, "Every step after a changed one runs again")
        #expect(steps.firstIndex(of: .compiler) == steps.count - 3, "A setup of V0.5.2 only adds this step and the next")
        #expect(steps[steps.count - 2] == .converter && stamps["converter"] == nil, "A setup of v0.6.0 is complete without the tool for small updates")
        // The step in Linux and the list of its files belong together.
        let script = try String(contentsOf: AppData.folder.appending(path: "ps5-setup/linux.sh"), encoding: .utf8)
        #expect(PS5SetupCatalog.converter.keys.allSatisfy { script.contains("$\($0)") } && script.contains("|converter)"))
    }

    @Test func removesOnlyItsOwnFolders() async throws {
        try sandbox.file("tools/ps5-check/shared/x", "")
        try sandbox.file("tools/pkg-tools/y", "")
        try sandbox.file("tools/setup.json", "{}")
        try sandbox.file("tools/something else", "")
        try await PS5Installer(root: sandbox.url("tools"), backend: repositoryRuntime, logger: logger).remove()
        #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.url("tools").path) == ["something else"])
    }

    @Test func refusesAPathThatLimaCannotUse() async throws {
        let installer = PS5Installer(root: sandbox.url(String(repeating: "long", count: 20)), backend: repositoryRuntime, logger: logger)
        await #expect { try await installer.install { _ in } } throws: { ($0 as? AppError)?.title == "The path of the setup is too long" }
        #expect(!installer.hasStarted)
    }

    private static var hasRosetta: Bool {
        #if arch(arm64)
        VZLinuxRosettaDirectoryShare.availability == .installed
        #else
        false
        #endif
    }

    /// A stand-in for Lima answers as a finished Linux system does, and the step for small updates ends with the code that linux.sh gives.
    @Test(.enabled(if: hasRosetta), arguments: [
        (69, "The tool for small updates could not be downloaded.", "Check the internet connection, then choose Continue Setup again."),
        (65, "The download of the tool for small updates is not the expected one, so it was not used.", "Choose Continue Setup again. Making a .pkg works without it."),
        (70, "The tool for small updates could not be built.", "Choose Continue Setup again. Making a .pkg works without it."),
        (0, "", ""),
    ]) func saysWhyThereAreNoSmallUpdates(code: Int, explanation: String, suggestion: String) async throws {
        // Lima's paths must be short, and the folder for temporary files is not.
        let root = URL(filePath: "/tmp/xr-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        func program(_ path: String, _ text: String) throws {
            let file = root.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            #expect(FileManager.default.createFile(atPath: file.path, contents: Data(("#!/bin/sh\n" + text).utf8), attributes: [.posixPermissions: 0o755]))
        }
        for name in ["ultrapack/PS5 UltraPack.app/Contents/Resources/backend/native/ultrapkg-tool", "packwright/Packwright.app/Contents/MacOS/Packwright"] { try program("pkg-tools/\(name)", "") }
        try program("ps5-check/lima/bin/limactl", """
            [ "$1" != list ] || { echo Running; exit; }
            [ "$1" != --version ] || { echo limactl; exit; }
            case "$*" in
            *pgrep*) exit 1 ;;
            *"linux.sh converter") exit \(code) ;;
            *linux.sh*) exit 9 ;;
            *'clang=$('*) printf 'clang=1\\nlld=1\\ntoolkit=yes\\ncxx=200108\\ndriver=yes\\nsource=yes\\nend=yes\\n' ;;
            esac
            """)
        let installer = PS5Installer(root: root, backend: repositoryRuntime, logger: logger), problems = OSAllocatedUnfairLock(initialState: [AppError]())
        try JSONEncoder().encode(installer.stamps()).write(to: root.appending(path: "setup.json"))
        let kit = try await installer.install { if case .noUpdates(let problem) = $0 { problems.withLock { $0.append(problem) } } }
        #expect(kit.isComplete && installer.kit != nil && kit.makesUpdates == (code == 0), "Packages can be made")
        let problem = problems.withLock { $0 }
        #expect(problem.map(\.explanation) == (code == 0 ? [] : [explanation]) && problem.allSatisfy { $0.suggestion == suggestion })
        let script = try String(contentsOf: AppData.folder.appending(path: "ps5-setup/linux.sh"), encoding: .utf8)
        #expect(code == 0 || script.contains("exit \(code); }"))
    }

    /// The real setup: PS5_SETUP_ROOT is a new or half finished folder with a short path. Takes long and downloads about 2 GB.
    /// PS5_SETUP_STOP names a step to cancel in, to see that the next run goes on.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PS5_SETUP_ROOT"] != nil)) func realSetup() async throws {
        let environment = ProcessInfo.processInfo.environment, root = URL(filePath: try #require(environment["PS5_SETUP_ROOT"]), directoryHint: .isDirectory)
        let installer = PS5Installer(root: root, backend: environment["PS5_BACKEND"].map { URL(filePath: $0, directoryHint: .isDirectory) } ?? repositoryRuntime, logger: logger)
        // As on a Mac without Xcode: python3, git, make and clang of macOS are only stand-ins, and fail now.
        setenv("DEVELOPER_DIR", "/var/empty", 1)
        let stop = environment["PS5_SETUP_STOP"], reached = OSAllocatedUnfairLock(initialState: false)
        let task = Task {
            try await installer.install(log: root.appending(path: "setup.log")) { event in
                if case .step(let step) = event {
                    print("SETUP \(Date.now.formatted(date: .omitted, time: .standard)) \(step.title)")
                    if step.rawValue == stop { reached.withLock { $0 = true } }
                }
            }
        }
        if stop != nil {
            while !reached.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(100)) }
            try await Task.sleep(for: .seconds(15))
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(installer.kit == nil)
            return
        }
        let kit = try await task.value
        #expect(installer.kit?.toolchain == kit.toolchain)
        #expect(await !kit.isLinuxRunning)
        print("SETUP size \(PS5Installer.size(root))")
    }

    /// From a game of your own to a `.pkg` with nothing but the app and the tools of `realSetup`: no Homebrew, Xcode or folder of this repository.
    /// FRESH_GAME is the game, FRESH_OUT a new folder or one that an older version used, and FRESH_APP the app, whose helper and runtime are used.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FRESH_GAME"] != nil)) func gameToPackageOnAFreshMac() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(filePath: try #require(environment["FRESH_OUT"]), directoryHint: .isDirectory), app = URL(filePath: try #require(environment["FRESH_APP"]), directoryHint: .isDirectory)
        setenv("DEVELOPER_DIR", "/var/empty", 1)
        let tools: @Sendable () -> ToolFinder = { ToolFinder(standardFolders: []) }
        let library = folder.appending(path: "library.sqlite"), logger = AppLogger(folder: folder.appending(path: "applogs"))
        let store = ProjectStore(libraryURL: library, logger: logger, projectsFolder: { folder }), recompiler = Recompiler(store: store, logger: logger, tools: tools)
        let reader = ExecutableReader(cache: folder.appending(path: "Helpers"), ready: app.appending(path: "Contents/Helpers/xexinfo-0.16.1"), logger: logger, tools: tools)
        let analyzer = GameAnalyzer(store: store, reader: reader, logger: logger)
        let installer = PS5Installer(root: URL(filePath: try #require(environment["PS5_SETUP_ROOT"]), directoryHint: .isDirectory), backend: app.appending(path: "Contents/Resources/PS5Runtime"), logger: logger)
        print("FRESH kit before: \(installer.kit != nil), started: \(installer.hasStarted)")
        let kit = try #require(installer.kit)
        let sdk = try await SDKManager(libraryURL: library, sdkFolder: folder.appending(path: "SDKs"), packages: app.appending(path: "Contents/Resources"), logger: logger, tools: tools, registry: folder.appending(path: "none")).installPackage { _ in }
        var draft = ProjectDraft(folder: folder.appending(path: "project"))
        draft.displayName = "Fresh Mac"
        draft.rexName = environment["FRESH_NAME"] ?? "fresh"
        draft.gameSource = try GameSourceDetector.detect(URL(filePath: try #require(environment["FRESH_GAME"])))
        draft.entrypointPath = "default.xex"
        // A folder that an older version of the app used holds its project, which goes on.
        let project: Project
        if let known = try await store.list().first {
            project = try await store.load(known.id)
            print("FRESH goes on with the project made with ReXGlue \(project.sdkVersion ?? "none")")
        } else {
            project = try await store.create(draft)
        }
        let package = try await AutomaticPackager(store: store, recompiler: recompiler, analyzer: analyzer).run(project.id, sdk: sdk, kit: kit) { event in
            switch event {
            case .step(let step): print("FRESH \(Date.now.formatted(date: .omitted, time: .standard)) \(step.title)")
            case .note(let note): print("FRESH note: \(note.text)")
            case .run(.finished(let run, _)): print("FRESH \(run.kind.rawValue) \(run.outcomeTitle) \(Int(run.duration ?? 0)) s. \(run.summary ?? "")")
            case .run: break
            }
        }
        #expect(FileManager.default.fileExists(atPath: package.path))
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Helpers").path), "The helper of the app was enough")
        print("FRESH package \(package.path)")
    }

    /// Downloads CMake and Ninja (93 MB) and starts them. MAC_TOOLS=1 runs it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAC_TOOLS"] != nil)) func downloadsCMakeAndNinja() async throws {
        let sandbox = try Sandbox(), own = MacBuildTools(folder: sandbox.url("Tools")), logger = AppLogger(folder: sandbox.url("logs"))
        for _ in 0..<2 { try await own.install(logger: logger) { _ in } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: own.folder.path).sorted() == ["CMake.app", "ninja"], "The second download replaces the first")
        let finder = ToolFinder(ownFolders: own.programFolders, standardFolders: [])
        for tool in [BuildTool.cmake, .ninja] {
            let report = await finder.report(tool)
            #expect(report.isReady)
            print("TOOLS \(report.location?.path ?? "") \(report.version?.description ?? "")")
        }
    }
}
