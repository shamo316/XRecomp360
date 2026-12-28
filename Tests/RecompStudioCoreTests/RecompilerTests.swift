import Foundation
import os
import Testing
@testable import RecompStudioCore

/// Runs the real ReXGlue tools on made up executables. These tests need the SDK in `ThirdParty` and Xcode.
enum LiveSDK {
    static let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../..").standardizedFileURL
    static let folder = repository.appending(path: "ThirdParty/rexglue-prebuilt-0.16.0/mac-arm64", directoryHint: .isDirectory)
    static let package = repository.appending(path: "ThirdParty/rexglue-prebuilt-0.16.0/\(SDKCatalog.current.packageName)")
    static let isPresent = SDKManager.looksLikeSDK(folder)
    static let sdk = SDKInstallation(folder: folder, version: "0.16.0", commit: SDKCatalog.current.commit, kind: .chosenFolder)
    /// Kept between runs, because building the helper takes a while. The key of a build changes with its source and the SDK.
    static let helpers = repository.appending(path: ".build/xexinfo-tests", directoryHint: .isDirectory)

    static func executable(_ mode: String, disc: String? = nil, in sandbox: Sandbox) async throws -> Data {
        let file = sandbox.url("make-\(UUID().uuidString).xex")
        let command = ToolCommand(URL(filePath: "/usr/bin/python3"), ["-I", repository.appending(path: "tools/make_synthetic_xex.py").path, file.path, mode] + (disc.map { [$0] } ?? []), folder: sandbox.root, environment: ToolFinder().environment)
        #expect(try await ProcessRunner.run(command) { _ in }.succeeded)
        return try Data(contentsOf: file)
    }
}

@Suite(.enabled(if: LiveSDK.isPresent, "The ReXGlue SDK is not in ThirdParty")) struct RecompilerTests {
    let sandbox: Sandbox
    let store: ProjectStore
    let recompiler: Recompiler

    init() throws {
        sandbox = try Sandbox()
        store = sandbox.store()
        recompiler = Recompiler(store: store, logger: AppLogger(folder: sandbox.url("logs")), tools: { ToolFinder() })
    }

    private final class Events: Sendable {
        let all = OSAllocatedUnfairLock<[RunEvent]>(initialState: [])
        var handler: Recompiler.Handler { { event in self.all.withLock { $0.append(event) } } }
        var activities: [RunActivity] { all.withLock { $0.compactMap { if case .activity(let value) = $0 { value } else { nil } } } }
        var lines: [String] { all.withLock { $0.compactMap { if case .line(let line) = $0 { line.text } else { nil } } } }
    }

    private func executable(_ mode: String) async throws -> Data { try await LiveSDK.executable(mode, in: sandbox) }

    private func project(_ source: GameSource, entrypoint: String = "default.xex", folder: String = "my projects/it's a game") async throws -> Project {
        var draft = sandbox.draft(folder: folder)
        draft.gameSource = source
        draft.entrypointPath = entrypoint
        return try await store.create(draft)
    }

    private func folderGame(_ mode: String, entrypoint: String = "default.xex") async throws -> Project {
        try sandbox.file("a game/\(entrypoint)", try await executable(mode))
        return try await project(GameSource(kind: .folder, url: sandbox.url("a game")), entrypoint: entrypoint)
    }

    @Test func goodFileGoesFromProjectToProgram() async throws {
        var project = try await folderGame("good", entrypoint: "sub folder/main.xex")
        let before = try await sandbox.snapshot(sandbox.url("a game"))
        let created = try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        #expect(created.outcome == .succeeded, "\(created)")
        let manifest = try RexManifestReader.read(#require(try Recompiler.manifest(of: project)))
        #expect(manifest.gameRoot == project.gameSource?.url.path)
        #expect(manifest.entrypointPath == project.executable?.path)

        project = try await store.load(project.id)
        #expect(project.sdkVersion == "0.16.0" && project.sdkCommit == SDKCatalog.current.commit)
        let events = Events()
        let codegen = try await recompiler.generate(project, sdk: LiveSDK.sdk, onEvent: events.handler)
        #expect(codegen.isCleanSuccess && codegen.exitCode == 0 && codegen.errorCount == 0, "\(codegen)")
        #expect(codegen.image?.name == "main.xex")
        #expect(try #require(codegen.generatedBytes) > 1_000)
        #expect(events.activities.contains { $0.operation.hasSuffix(": Write") })
        let log = try String(contentsOf: #require(codegen.logFile), encoding: .utf8)
        #expect(log.contains("Codegen summary: ") && log.contains("exit code 0"))

        project.buildJobs = 2
        project = try await store.save(project)
        let build = try await recompiler.build(project, sdk: LiveSDK.sdk, onEvent: events.handler)
        #expect(build.kind == .build && build.isCleanSuccess && build.configuration == .release, "\(build) \(events.lines.suffix(20))")
        #expect(build.command.contains("--parallel 2"))
        #expect(events.activities.contains { $0.totalSteps ?? 0 > 2 })
        #expect(Recompiler.program(of: project) != nil)
        #expect(try await store.runs(for: project.id, limit: 9).map(\.kind) == [.build, .configure, .codegen, .createProject])
        #expect(try await sandbox.snapshot(sandbox.url("a game")) == before, "The original files must stay as they are")
    }

    @Test func badFileShowsItsUnresolvedCall() async throws {
        let project = try await folderGame("bad")
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        let failed = try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        #expect(failed.outcome == .failed && failed.exitCode == 1 && failed.errorCount == 1)
        let problem = try await store.diagnostics(run: failed.id, project: project.id).first
        #expect(problem?.address == "0x82001600" && problem?.callSite == "0x82001000")
        await #expect { try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in } } throws: { ($0 as? AppError)?.title == "There is no generated code yet" }

        let forced = try await recompiler.generate(project, sdk: LiveSDK.sdk, force: true) { _ in }
        #expect(forced.outcome == .succeeded && forced.isForced && !forced.isCleanSuccess && forced.errorCount == 1)
        let build = try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }
        #expect(build.outcome == .succeeded && build.isForced && !build.isCleanSuccess, "\(build)")
        // ReXGlue alone would now say that everything is up to date.
        let again = try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        #expect(again.outcome == .failed && again.errorCount == 1)
    }

    @Test func readsAPackageAndADiscImage() async throws {
        let xex = try await executable("good")
        let sources = [
            GameSource(kind: .discImage, url: try sandbox.file("images/a disc.iso", TestImages.disc(["default.xex": xex]))),
            GameSource(kind: .package, url: try sandbox.file("images/pack", TestImages.package("default.xex", xex))),
        ]
        let before = try await sandbox.snapshot(sandbox.url("images"))
        for (index, source) in sources.enumerated() {
            let project = try await project(source, folder: "projects/\(index)")
            #expect(try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }.outcome == .succeeded)
            let events = Events()
            let run = try await recompiler.generate(project, sdk: LiveSDK.sdk, onEvent: events.handler)
            #expect(run.isCleanSuccess && run.image?.name == "default.xex", "\(source.kind) \(events.lines)")
            #expect(try await recompiler.build(project, sdk: LiveSDK.sdk, onEvent: events.handler).isCleanSuccess, "\(source.kind) \(events.lines.suffix(20))")
        }
        #expect(try await sandbox.snapshot(sandbox.url("images")) == before, "The original files must stay as they are")
    }

    @Test func aMissingExecutableInsideAnImageFails() async throws {
        let image = try sandbox.file("a.iso", TestImages.disc(["other.xex": try await executable("good")]))
        let project = try await project(GameSource(kind: .discImage, url: image))
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        let run = try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        #expect(run.outcome == .failed && run.errorCount == 1 && run.summary?.isEmpty == false, "\(run)")
    }

    @Test func followsAChangeOfTheGame() async throws {
        var project = try await folderGame("good")
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        try sandbox.file("other/default.xex", try await executable("bad"))
        project = try await store.load(project.id)
        project.gameSource = GameSource(kind: .folder, url: sandbox.url("other"))
        project = try await store.save(project)
        #expect(try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }.outcome == .failed)
    }

    @Test func stopsWhenTheOriginalChanged() async throws {
        let project = try await folderGame("good")
        try sandbox.file("a game/default.xex", try await executable("bad"))
        await #expect { try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in } } throws: { ($0 as? AppError)?.title == "The game file needs your attention" }
        #expect(try await store.runs(for: project.id, limit: 5).isEmpty)
    }

    @Test func createsProjectFilesAgainOnlyWhenAsked() async throws {
        let project = try await folderGame("good")
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        let main = project.rexFolder.appending(path: "src/main.cpp"), lists = project.rexFolder.appending(path: "CMakeLists.txt")
        try "// mine".write(to: main, atomically: true, encoding: .utf8)
        try "# mine".write(to: lists, atomically: true, encoding: .utf8)
        #expect(try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }.outcome == .failed)
        #expect(try String(contentsOf: lists, encoding: .utf8) == "# mine")
        #expect(try await recompiler.createProject(project, sdk: LiveSDK.sdk, replacing: true) { _ in }.outcome == .succeeded)
        #expect(try String(contentsOf: main, encoding: .utf8) == "// mine")
        #expect(try String(contentsOf: lists, encoding: .utf8) != "# mine")
    }

    @Test func importedProjectNeedsPermission() async throws {
        let original = try await folderGame("good")
        try await recompiler.createProject(original, sdk: LiveSDK.sdk) { _ in }
        try FileManager.default.copyItem(at: original.rexFolder, to: sandbox.url("import"))
        var project = try await store.importReXGlueProject(at: sandbox.url("import"))
        let before = try await sandbox.snapshot(sandbox.url("import"))
        await #expect { try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in } } throws: { ($0 as? AppError)?.title == "The imported project is read only" }
        #expect(try await sandbox.snapshot(sandbox.url("import")) == before)
        project.allowsImportWrites = true
        project = try await store.save(project)
        #expect(try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
    }

    @Test func aMovedProjectBuildsAgain() async throws {
        var project = try await folderGame("good")
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.outcome == .succeeded)
        try await store.removeFromLibrary(project.id)
        try FileManager.default.moveItem(at: project.folder, to: sandbox.url("moved"))
        project = try await store.openExisting(at: sandbox.url("moved"))
        let events = Events()
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk, onEvent: events.handler).outcome == .succeeded, "\(events.lines.suffix(20))")
    }

    @Test func cancellingABuildIsRecorded() async throws {
        let project = try await folderGame("good")
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        let (started, continuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await recompiler.build(project, sdk: LiveSDK.sdk) { event in
                if case .activity(let activity) = event, activity.totalSteps != nil { continuation.finish() }
            }
        }
        for await _ in started {}
        await #expect(throws: AppError.self, "Only one step at a time") { try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in } }
        task.cancel()
        #expect(try await task.value.outcome == .cancelled)
        let last = try #require(try await store.runs(for: project.id, limit: 1).first)
        #expect(last.kind == .build && last.outcome == .cancelled && last.endedAt != nil)
    }
}

/// Small images with made up content.
enum TestImages {
    private static func little(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }

    /// The same layout as `tests/gdfx_image.h` in the SDK: one folder, and entries that form a list to the right.
    static func disc(_ files: some Collection<(key: String, value: Data)>) -> Data {
        let sector = 0x800, volume = 32, root = 33
        var image = Data(count: (root + 1) * sector)
        func put(_ bytes: [UInt8], _ offset: Int) { image.replaceSubrange(offset..<offset + bytes.count, with: bytes) }
        put(Array("MICROSOFT*XBOX*MEDIA".utf8), volume * sector)
        put(little(root, 4) + little(sector, 4), volume * sector + 20)
        /// Fills the table of one folder. A name with / belongs into a folder of its own.
        func fill(_ table: Int, _ files: [String: Data]) {
            let folders = Dictionary(grouping: files.filter { $0.key.contains("/") }) { String($0.key.prefix { $0 != "/" }) }
            let names = (files.keys.filter { !$0.contains("/") } + folders.keys).sorted { $0.lowercased() < $1.lowercased() }
            var entry = 0
            for (index, name) in names.enumerated() {
                let next = (entry + 14 + name.utf8.count + 3) & ~3, start = image.count / sector, inside = folders[name]
                let content = inside == nil ? files[name] ?? Data() : Data(count: sector)
                put(little(0, 2) + little(index + 1 < names.count ? next / 4 : 0, 2) + little(start, 4) + little(content.count, 4) + [inside == nil ? 0x80 : 0x10, UInt8(name.utf8.count)] + Array(name.utf8), table * sector + entry)
                image.append(content)
                image.append(Data(count: (sector - content.count % sector) % sector))
                if let inside { fill(start, Dictionary(uniqueKeysWithValues: inside.map { (String($0.key.dropFirst(name.count + 1)), $0.value) })) }
                entry = next
            }
        }
        fill(root, Dictionary(uniqueKeysWithValues: files.map { ($0.key, $0.value) }))
        return image
    }

    /// Puts one file into the header of the SDK's own made up package. It has no valid signature.
    static func package(_ name: String, _ content: Data) throws -> Data {
        let sample = try Data(contentsOf: LiveSDK.repository.appending(path: "ThirdParty/rexglue-sdk/tests/fixtures/filesystem/stfs_con.bin"))
        let block = 0x1000, table = 0xB000, hashes = 0xA000
        let blocks = (content.count + block - 1) / block
        precondition(blocks < 160)
        var image = Data(sample.prefix(table))
        func put(_ bytes: [UInt8], _ offset: Int) { image.replaceSubrange(offset..<offset + bytes.count, with: bytes) }
        func big(_ value: Int, _ size: Int) -> [UInt8] { little(value, size).reversed() }
        put(big(blocks + 1, 4), 0x395)
        for index in 0...blocks { put([0x80] + (index == 0 || index == blocks ? [0xFF, 0xFF, 0xFF] : big(index + 1, 3)), hashes + index * 0x18 + 20) }
        image.append(Data(count: block))
        // Length with the flag for consecutive blocks, block count twice, first block, parent folder, size.
        put(Array(name.utf8), table)
        put([UInt8(name.utf8.count) | 0x40] + little(blocks, 3) + little(blocks, 3) + little(1, 3) + [0xFF, 0xFF] + big(content.count, 4), table + 0x28)
        image.append(content)
        image.append(Data(count: blocks * block - content.count))
        return image
    }
}
