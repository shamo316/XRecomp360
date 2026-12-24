import Foundation
import Testing
@testable import RecompStudioCore

/// Runs the whole analysis with the real SDK on made up executables.
@Suite(.enabled(if: LiveSDK.isPresent, "The ReXGlue SDK is not in ThirdParty")) struct AnalyzerTests {
    let sandbox: Sandbox
    let store: ProjectStore
    let recompiler: Recompiler
    let reader: ExecutableReader
    let analyzer: GameAnalyzer

    init() throws {
        sandbox = try Sandbox()
        store = sandbox.store()
        let logger = AppLogger(folder: sandbox.url("logs"))
        recompiler = Recompiler(store: store, logger: logger, tools: { ToolFinder() })
        reader = ExecutableReader(cache: LiveSDK.helpers, logger: logger, tools: { ToolFinder() })
        analyzer = GameAnalyzer(store: store, reader: reader, logger: logger)
    }

    private func project(_ mode: String) async throws -> Project {
        try sandbox.file("a game/default.xex", try await LiveSDK.executable(mode, in: sandbox))
        let project = try await store.create(sandbox.draft(folder: "projects/one", game: sandbox.url("a game")))
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        return try await store.load(project.id)
    }

    private func generate(_ project: Project, force: Bool = false) async throws -> ToolRun {
        let run = try await recompiler.generate(project, sdk: LiveSDK.sdk, force: force) { _ in }
        if run.outcome == .succeeded { try await analyzer.update(project, sdk: LiveSDK.sdk) }
        return run
    }

    private func entries(_ project: Project, release: Int = 0, module: Int = 0) async throws -> [FunctionEntry] {
        let facts = try await analyzer.facts(project)
        return try await analyzer.entries(project, module: facts.releases[release].modules[module], facts: facts)
    }

    @Test func readsFoldersAndImages() async throws {
        let xex = try await LiveSDK.executable("good", in: sandbox), dll = try await LiveSDK.executable("dll", in: sandbox)
        try sandbox.file("folder/default.xex", xex)
        try sandbox.file("folder/sub/plug.dll", dll)
        try sandbox.file("folder/readme.txt", "text")
        let image = try sandbox.file("a disc.iso", TestImages.disc(["default.xex": xex, "readme.txt": Data("text".utf8)]))
        let before = try await sandbox.snapshot(sandbox.url("folder"))
        let folder = GameSource(kind: .folder, url: sandbox.url("folder"))
        #expect(try await reader.list(folder, sdk: LiveSDK.sdk).map(\.path) == ["default.xex", "sub/plug.dll"])
        #expect(try await reader.list(GameSource(kind: .discImage, url: image), sdk: LiveSDK.sdk).map(\.path) == ["default.xex"])

        let info = try await reader.read("default.xex", in: folder, sdk: LiveSDK.sdk)
        #expect(info.titleID == "4D5307E6" && info.mediaID == "11223344" && info.entryPoint == 0x82001000 && info.isTitle && !info.isDLL)
        #expect(info.sections.map(\.name) == [".text", ".pdata"] && info.sectionDigest?.count == 40)
        #expect(info.imports.first?.functions.first?.name == "DbgPrint" && info.imports.first?.functions.first?.ordinal == 3)
        #expect(info.sha256 == (try await FileFingerprinter.fingerprint(sandbox.url("folder/default.xex")).sha256))
        #expect(try await reader.read("default.xex", in: GameSource(kind: .discImage, url: image), sdk: LiveSDK.sdk) == info)
        let module = try await reader.read("sub/plug.dll", in: folder, sdk: LiveSDK.sdk)
        #expect(module.isDLL && module.exports == [.init(ordinal: 1, name: nil, address: 0x83001014)])
        await #expect(throws: AppError.self) { try await reader.read("readme.txt", in: folder, sdk: LiveSDK.sdk) }
        await #expect(throws: AppError.self) { try await reader.read("none.xex", in: folder, sdk: LiveSDK.sdk) }
        #expect(try await sandbox.snapshot(sandbox.url("folder")) == before, "The original files must stay as they are")
    }

    @Test func aHookSurvivesANewCodegenAndIsCompiled() async throws {
        let project = try await project("good")
        try await analyzer.analyze(project, sdk: LiveSDK.sdk)
        #expect(try await generate(project).isCleanSuccess)
        var rows = try await entries(project)
        #expect(rows.map(\.function.name) == ["xstart", "sub_82001014", "sub_82001034"])
        #expect(rows[0].function.imports == ["DbgPrint"] && rows[0].function.byteCount == 16)
        #expect(rows.allSatisfy { $0.primary == .generated }, "Nothing is built yet")
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
        rows = try await entries(project)
        #expect(rows.allSatisfy { $0.primary == .compiled && !$0.statuses.contains(.tested) })

        let module = try #require(try await store.releases(for: project.id).first?.modules.first)
        let subject = Subject.function(0x82001014, module: module.id)
        var test = EvidenceDraft()
        test.method = "Ran it"
        try await store.addEvidence(test, on: subject, codeDigest: rows[1].codeDigest, for: project.id)
        #expect(try await entries(project)[1].primary == .tested)

        // Every template must build, one hook for each function.
        let file = try await analyzer.createHook(.around, for: rows[1].function, name: "Helper", module: module, project: project)
        try await analyzer.createHook(.returnValue, for: rows[2].function, name: nil, value: 5, module: module, project: project)
        try await analyzer.createHook(.middle, for: rows[0].function, name: nil, at: 0x82001004, module: module, project: project)
        await #expect(throws: AppError.self, "Outside the function") { try await analyzer.createHook(.middle, for: rows[0].function, name: "Far", at: 0x82001014, module: module, project: project) }
        let written = try String(contentsOf: file, encoding: .utf8)
        #expect(try await generate(project, force: false).isCleanSuccess)
        rows = try await entries(project)
        #expect(rows[1].function.name == "Helper" && rows[1].statuses.contains(.implemented) && rows[1].hook?.name == "Helper")
        #expect(rows[1].primary == .implemented && rows[1].evidence.count == 1, "The earlier test was of other code")
        #expect(rows[0].hook?.address == 0x82001004 && rows[2].hook?.name == "sub_82001034")
        let build = try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }
        let buildProblems = try await store.diagnostics(run: build.id, project: project.id)
        #expect(build.isCleanSuccess, "\(buildProblems)")
        rows = try await entries(project)
        #expect(rows.allSatisfy { $0.primary == .compiled && $0.statuses.contains(.implemented) })

        // The project files again, and code generation from the start.
        #expect(try await recompiler.createProject(project, sdk: LiveSDK.sdk, replacing: true) { _ in }.outcome == .succeeded)
        #expect(try await recompiler.generate(project, sdk: LiveSDK.sdk, ignoringStamp: true) { _ in }.isCleanSuccess)
        try await analyzer.importFunctions(project)
        #expect(try String(contentsOf: file, encoding: .utf8) == written)
        #expect(try await entries(project)[1].function.name == "Helper")
        #expect(try await analyzer.facts(project).lostHooks.isEmpty)
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
    }

    @Test func theOtherTemplatesBuildAndAnErrorPointsToItsFunction() async throws {
        let project = try await project("good")
        #expect(try await generate(project).isCleanSuccess)
        let rows = try await entries(project), module = try #require(try await store.releases(for: project.id).first?.modules.first)
        try await analyzer.createHook(.replace, for: rows[1].function, name: nil, module: module, project: project)
        let file = try await analyzer.createHook(.log, for: rows[2].function, name: nil, module: module, project: project)
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.replacingOccurrences(of: "ctx.r3.u64 = 0;", with: "ctx.r3.nothing = 0;").write(to: file, atomically: true, encoding: .utf8)
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.outcome == .failed)
        let after = try await entries(project)
        #expect(after.map(\.primary) == [.generated, .failed, .implemented], "\(after.map(\.problems))")
        try "".write(to: file, atomically: true, encoding: .utf8)
        #expect(try await analyzer.facts(project).lostHooks.count == 2)
    }

    @Test func forcedCodegenShowsAnUnresolvedCall() async throws {
        let project = try await project("bad")
        #expect(try await generate(project).outcome == .failed)
        #expect(try await entries(project).isEmpty)
        #expect(try await generate(project, force: true).isForced)
        #expect(try await entries(project).first?.primary == .needsImplementation)
        #expect(try await entries(project).first?.function.unresolved == ["0x82001600"])
    }

    @Test func hintsReachReXGlue() async throws {
        let project = try await project("good"), module = try #require(try await store.releases(for: project.id).first?.modules.first)
        #expect(try await generate(project).isCleanSuccess)
        try await store.saveHints([.init(address: 0x82001034, name: "Late", reason: "By hand")], module: module.id, for: project.id)
        #expect(try await generate(project).isCleanSuccess)
        #expect(try await entries(project).map(\.function.name) == ["xstart", "sub_82001014", "Late"])
        try await store.removeHint(0x82001034, module: module.id, for: project.id)
        #expect(try await generate(project).isCleanSuccess)
        #expect(try await entries(project).last?.function.name == "sub_82001034")
    }

    @Test func holdsADLLModule() async throws {
        let project = try await project("good")
        try sandbox.file("a game/plugins/plug-in.dll", try await LiveSDK.executable("dll", in: sandbox))
        try await analyzer.analyze(project, sdk: LiveSDK.sdk)
        let others = try await analyzer.otherExecutables(project, sdk: LiveSDK.sdk)
        #expect(others.map(\.path) == ["plugins/plug-in.dll"])
        try await analyzer.addModule(others[0], to: project, sdk: LiveSDK.sdk)
        let modules = try await store.releases(for: project.id)[0].modules
        #expect(modules.map(\.name) == ["default", "plug_in"] && modules[1].guestPath == "game:\\plugins\\plug-in.dll")
        try await store.saveHints([.init(address: 0x83001034, name: "Inside")], module: modules[1].id, for: project.id)
        #expect(try await generate(project).isCleanSuccess)
        #expect(try await entries(project).map(\.function.address) == [0x82001000, 0x82001014, 0x82001034])
        #expect(try await entries(project, module: 1).map(\.function.name) == ["xstart", "sub_83001014", "Inside"])
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
        let source = GameSource(kind: .folder, url: try sandbox.folder("b"))
        await #expect(throws: AppError.self, "ReXGlue does not allow both") { try await store.addRelease("asia", mainName: "main", source: source, entrypoint: "default.xex", for: project.id, progress: nil) }
        try await store.removeModule(modules[1].id, for: project.id)
        #expect(try await generate(project).isCleanSuccess)
        #expect(try String(contentsOf: #require(try Recompiler.manifest(of: project)), encoding: .utf8).contains("[[modules]]") == false)
    }

    @Test func holdsTwoReleasesWithoutMixingAddresses() async throws {
        let project = try await project("good")
        #expect(try await generate(project).isCleanSuccess)
        try await analyzer.analyze(project, sdk: LiveSDK.sdk)
        let first = try #require(try await store.releases(for: project.id).first?.modules.first)
        try sandbox.file("asia/default.xex", try await LiveSDK.executable("moved", in: sandbox))
        try sandbox.file("same/default.xex", try await LiveSDK.executable("good", in: sandbox))
        await #expect { try await analyzer.addRelease("copy", mainName: nil, source: GameSource(kind: .folder, url: sandbox.url("same")), entrypoint: "default.xex", to: project, sdk: LiveSDK.sdk) } throws: { ($0 as? AppError)?.title == "Both releases have the same code" }
        try await analyzer.addRelease("asia", mainName: "europe", source: GameSource(kind: .folder, url: sandbox.url("asia")), entrypoint: "default.xex", to: project, sdk: LiveSDK.sdk)
        let releases = try await store.releases(for: project.id)
        #expect(releases.map(\.name) == ["europe", "asia"] && releases[0].modules[0].id == first.id)

        let helper = try await entries(project)[1].function
        await #expect { try await analyzer.createHook(.around, for: helper, name: "Helper", module: first, project: project) } throws: { ($0 as? AppError)?.title == "The function has no name in every release" }
        try await store.saveHints([.init(address: 0x82001024, name: "Helper")], module: releases[1].modules[0].id, for: project.id)
        try await analyzer.createHook(.around, for: helper, name: "Helper", module: first, project: project)
        let run = try await generate(project)
        let runProblems = try await store.diagnostics(run: run.id, project: project.id)
        #expect(run.isCleanSuccess, "\(runProblems)")
        let europe = try await entries(project), asia = try await entries(project, release: 1)
        #expect(europe.map(\.function.address) == [0x82001000, 0x82001014, 0x82001034] && asia.map(\.function.address) == [0x82001000, 0x82001010, 0x82001024, 0x82001044])
        #expect(europe[1].function.name == "Helper" && asia[2].function.name == "Helper" && europe[1].hook != nil && asia[2].hook != nil)
        try await store.setNote("europe only", on: .function(0x82001000, module: first.id), for: project.id)
        #expect(try await entries(project)[0].note == "europe only")
        #expect(try await entries(project, release: 1)[0].note == nil)
        let build = try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }
        let buildProblems = try await store.diagnostics(run: build.id, project: project.id)
        #expect(build.isCleanSuccess, "\(buildProblems)")
        #expect(FileManager.default.fileExists(atPath: project.folder.appending(path: "backups").path))

        // A changed file of any release stops the next step.
        try sandbox.file("asia/default.xex", try await LiveSDK.executable("bad", in: sandbox))
        await #expect(throws: AppError.self) { try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in } }
        try await store.removeRelease(releases[1].id, for: project.id)
        #expect(try await generate(project).isCleanSuccess)
        #expect(try await entries(project).count == 3)
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
    }

    @Test func codeOfAnEarlierGameFileIsNotUsed() async throws {
        var project = try await project("good")
        #expect(try await generate(project).isCleanSuccess)
        try sandbox.file("other/default.xex", try await LiveSDK.executable("moved", in: sandbox))
        project.gameSource = GameSource(kind: .folder, url: sandbox.url("other"))
        project = try await store.save(project)
        try await analyzer.analyze(project, sdk: LiveSDK.sdk)
        #expect(try await analyzer.importFunctions(project).isEmpty)
        #expect(try await entries(project).isEmpty)
        #expect(try await generate(project).isCleanSuccess)
        #expect(try await entries(project).count == 4)
    }
}
