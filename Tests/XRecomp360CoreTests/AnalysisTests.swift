import Foundation
import Testing
@testable import XRecomp360Core

@Suite struct FunctionStatusTests {
    private func facts(_ edit: (inout FunctionFacts) -> Void) -> Set<FunctionStatus> {
        var facts = FunctionFacts()
        facts.hasBody = true
        edit(&facts)
        return FunctionStatusRules.statuses(facts)
    }

    @Test func generatedCodeIsDiscoveredAnalyzedAndGenerated() {
        #expect(facts { _ in } == [.discovered, .analyzed, .generated])
        #expect(facts { $0.hasBody = false } == [.discovered, .analyzed])
    }

    @Test func anAnalysisErrorIsNotAnalyzed() {
        let statuses = facts { $0.hasAnalysisError = true }
        #expect(!statuses.contains(.analyzed) && FunctionStatusRules.primary(statuses) == .needsImplementation)
    }

    @Test func missingImportsAndInstructionsNeedAnImplementation() {
        #expect(facts { $0.usesMissingImport = true }.contains(.needsImplementation))
        #expect(facts { $0.hasUntranslatedCode = true }.contains(.needsImplementation))
    }

    @Test func aHookImplementsAFunction() {
        #expect(facts { $0.isHooked = true; $0.usesMissingImport = true } == [.discovered, .analyzed, .generated, .implemented])
        #expect(facts { $0.isHooked = true; $0.hookCallsOriginal = true; $0.usesMissingImport = true }.contains(.needsImplementation))
    }

    @Test func compiledNeverBecomesTestedByItself() {
        // Every combination of facts without a recorded test.
        for bits in 0..<256 {
            var facts = FunctionFacts()
            facts.hasBody = bits & 1 != 0
            facts.hasAnalysisError = bits & 2 != 0
            facts.hasUntranslatedCode = bits & 4 != 0
            facts.usesMissingImport = bits & 8 != 0
            facts.isHooked = bits & 16 != 0
            facts.hookCallsOriginal = bits & 32 != 0
            facts.isInLastBuild = bits & 64 != 0
            facts.hasCompileError = bits & 128 != 0
            #expect(!FunctionStatusRules.statuses(facts).contains(.tested))
        }
        #expect(FunctionStatusRules.primary(facts { $0.isInLastBuild = true }) == .compiled)
        #expect(FunctionStatusRules.primary(facts { $0.isInLastBuild = true; $0.testPassed = true }) == .tested)
    }

    @Test func failuresComeFirst() {
        #expect(FunctionStatusRules.primary(facts { $0.isInLastBuild = true; $0.testPassed = false }) == .failed)
        let statuses = facts { $0.isInLastBuild = true; $0.hasCompileError = true }
        #expect(statuses.contains(.failed) && !statuses.contains(.compiled))
    }
}

@Suite struct GeneratedCodeTests {
    private let code = """
        #include "x_funcs.0.h"

        DEFINE_REX_FUNC(sub_82001000) {
        \tREX_FUNC_PROLOGUE();
        \t// mflr r12
        \tctx.r12.u64 = ctx.lr;
        \t// bl 0x82001014
        \tctx.lr = 0x82001008;
        \tHelper(ctx, base);
        \t// bl 0x82001020
        \t__imp__DbgPrint(ctx, base);
        \t// bl 0x82001600
        \tREXCPU_FATAL("Unresolved call from 0x82001000 to 0x82001600");
        \t// b 0x82001014
        \tREX_MUSTTAIL return Helper(ctx, base);
        }

        DEFINE_REX_FUNC(Helper) {
        \t// strange r3
        \t// UNIMPLEMENTED: strange
        \tREX_UNIMPLEMENTED(0x82001014, "strange");
        }

        """

    @Test func scansBodies() throws {
        let found = try FunctionImporter.scan(Data(code.utf8), file: "x_recomp.0.cpp")
        #expect(found.map(\.name) == ["sub_82001000", "Helper"])
        #expect(found[0].instructions == 5 && found[0].calls == ["Helper", "__imp__DbgPrint"] && found[0].unresolved == ["0x82001600"])
        #expect(found[0].firstLine == 3 && found[0].lastLine == 16)
        #expect(found[1].instructions == 1 && found[1].untranslated == ["strange"])
        #expect(found[0].losesItsWay && !found[1].losesItsWay)
        let branches = try FunctionImporter.scan(Data("DEFINE_REX_FUNC(a) {\n\t// bdz 0x82001600\n\tif (ctx.ctr.u32 == 0) { /* branch to 0x82001600 outside function */ return; }\n}\nDEFINE_REX_FUNC(b) {\n\tif (ctx.cr0.eq) REXCPU_FATAL(\"Unresolved branch from 0x82001000 to 0x82001600\");\n}\nDEFINE_REX_FUNC(c) {\n\t// blr\n\treturn;\n}\n".utf8), file: "x_recomp.0.cpp")
        #expect(branches.map(\.losesItsWay) == [true, true, false])
        #expect(found[0].digest.count == 24 && found[0].digest != found[1].digest)
    }

    @Test func importsAFolderAndChecksTheCount() async throws {
        let sandbox = try Sandbox()
        try sandbox.file("g/x_recomp.0.cpp", code)
        func map(_ more: String = "") throws {
            try sandbox.file("g/x_init.cpp", "    .section_digest = {0x01, \(Array(repeating: "0x00", count: 19).joined(separator: ", "))},\nconst PPCFuncMapping kPPCFuncMappings[] = {\n\t{ 0x82001000, sub_82001000 },\n\t{ 0x82001014, Helper },\n\t{ 0x82001020, __imp__DbgPrint },\n\(more)\t{ 0, nullptr }\n};\n")
        }
        try map()
        try sandbox.file("g/codegen.partition.json", #"{"assignments":{"82001000":0,"82001014":0},"file_count":1}"#)
        let batch = try await FunctionImporter.read(sandbox.url("g"), sdkVersion: "0.16.1")
        #expect(batch.functions.map(\.address) == [0x82001000, 0x82001014] && batch.reported == 2)
        #expect(batch.functions[0].imports == ["DbgPrint"] && batch.calls == [FunctionCall(caller: 0x82001000, callee: 0x82001014)])
        #expect(batch.codeIdentity == "01" + String(repeating: "00", count: 19))
        await #expect(throws: AppError.self) { try await FunctionImporter.read(sandbox.url("g"), sdkVersion: "0.99.0") }
        try map("\t{ 0x82001030, rexshim_CreateFiber },\n")
        let withFiber = try await FunctionImporter.read(sandbox.url("g"), sdkVersion: "0.16.1")
        #expect(withFiber.functions.map(\.address) == [0x82001000, 0x82001014], "ReXGlue's own code for a function is no mismatch")
        let stamp = FunctionImporter.stamp(of: sandbox.url("g"))
        try map("\t{ 0x82001030, sub_82001030 },\n")
        #expect(FunctionImporter.stamp(of: sandbox.url("g")) != stamp)
        await #expect { try await FunctionImporter.read(sandbox.url("g"), sdkVersion: "0.16.1") } throws: { ($0 as? AppError)?.title == "The function list does not match codegen's" }
    }

    @Test func removesTheReleaseNameFromNames() throws {
        let map = try FunctionImporter.readMap("asia_kPPCFuncMappings[] = {\n\t{ 0x82001000, asia_Helper },\n\t{ 0x82001010, __imp__DbgPrint },\n\t{ 0, nullptr }", prefix: "asia_")
        #expect(map == ["Helper": 0x82001000, "__imp__DbgPrint": 0x82001010])
    }
}

@Suite struct HookScannerTests {
    @Test func findsHooksAndSkipsComments() {
        var scanner = HookScanner()
        scanner.add("""
            #include <rex/ppc/hook.h>
            // REX_HOOK_RAW(NotThis) {}
            /* REX_STUB(NorThis);
            */
            #define MINE(x) REX_STUB(x)
            const char* url = "http://example.com"; REX_STUB_LOG(Logged, "REX");
            REX_EXTERN(__imp__Around);
            REX_HOOK_RAW(Around) {
              __imp__Around(ctx, base);
            }
            REX_HOOK( Replaced, my_function );
            REX_DETOUR(Detoured, u32, (u32 a)) { return original(a); }
            REX_EXPORT(__imp__XamOne, one)
            REX_EXPORT_STUB(__imp__XamTwo);
            REX_MIDASM_HOOK(Mid, (PPCContext& ctx)) {}
            REX_MIDASM_AT(Mid, 0x82001004, before, ctx);
            """, file: URL(filePath: "/x.cpp"))
        #expect(scanner.hooks.keys.sorted() == ["Around", "Detoured", "Logged", "Replaced"])
        #expect(scanner.hooks["Around"]?.line == 8 && scanner.hooks["Around"]?.callsOriginal == true)
        #expect(scanner.hooks["Replaced"]?.callsOriginal == false && scanner.hooks["Detoured"]?.callsOriginal == true)
        #expect(scanner.exports["XamOne"]?.isStub == false && scanner.exports["XamTwo"]?.isStub == true)
        #expect(scanner.middle.map(\.address) == [0x82001004])
    }
}

@Suite struct ProfileAndHintTests {
    static func info(sha: String = String(repeating: "a", count: 64), digest: String? = String(repeating: "b", count: 40), path: String = "default.xex", title: String = "12345678", imports: [ExecutableInfo.Library] = []) -> ExecutableInfo {
        ExecutableInfo(format: 1, sdkVersion: "0.16.1", path: path, byteCount: 10, sha256: sha, titleID: title, mediaID: nil, version: "0.0.0.1", baseVersion: nil, originalName: nil, isTitle: true, isDLL: false,
                       loadAddress: 0x82000000, imageSize: 65536, entryPoint: 0x82001000, sectionDigest: digest, sections: [.init(name: ".text", address: 0x82001000, size: 2048, executable: true, writable: false)], imports: imports, exports: [], warnings: [])
    }

    static func profile(_ functions: [GameProfile.Function] = [.init(address: "0x82001000", name: "Start", size: nil, reason: "a\n[project]", source: "s")]) -> GameProfile {
        GameProfile(name: "Example", game: .init(titleID: nil, version: nil, region: nil, executableSHA256: String(repeating: "a", count: 64), sectionDigest: String(repeating: "b", count: 40)),
                    testedWithSDK: ["0.16.1"], functions: functions, knownProblems: [], sources: [.init(id: "s", title: "Test", author: "Nobody", licence: "CC0", link: nil)])
    }

    @Test func aProfileMatchesOnlyTheSameCode() {
        let profile = Self.profile()
        #expect(profile.matches(Self.info()))
        #expect(profile.matches(Self.info(sha: String(repeating: "c", count: 64))), "Another file with the same code")
        #expect(!profile.matches(Self.info(sha: String(repeating: "c", count: 64), digest: String(repeating: "d", count: 40))))
        #expect(!profile.matches(Self.info(sha: String(repeating: "c", count: 64), digest: nil)))
    }

    @Test func aProfileSurvivesExportAndImport() throws {
        #expect(try GameProfile.parse(Self.profile().data()) == Self.profile())
    }

    @Test(arguments: [
        GameProfile.Function(address: "0x82001002", name: nil, size: nil, reason: "", source: "s"), .init(address: "hello", name: nil, size: nil, reason: "", source: "s"),
        .init(address: "0x82001000", name: "x\"} [project]", size: nil, reason: "", source: "s"), .init(address: "0x82001000", name: "malloc", size: nil, reason: "", source: "s"),
        .init(address: "0x82001000", name: nil, size: 3, reason: "", source: "s"), .init(address: "0x82001000", name: nil, size: nil, reason: "", source: "nobody"),
    ]) func refusesABadProfile(_ function: GameProfile.Function) {
        #expect(throws: AppError.self) { try GameProfile.parse(Self.profile([function]).data()) }
    }

    @Test func profilesOfTheAppAreValid() throws {
        let folder = AppData.folder.appending(path: "profiles")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }
        #expect(!files.isEmpty)
        for file in files {
            let profile = try GameProfile.parse(Data(contentsOf: folder.appending(path: file)))
            // The app leaves out the fixes of a game that do not name its ReXGlue. After a change of the version, check them and add it.
            #expect(([profile.testedWithSDK] + (profile.hooks ?? []).map(\.testedWithSDK)).allSatisfy { $0.contains(SDKCatalog.current.version) }, "\(file)")
        }
    }

    @Test func hintsBecomeAFunctionsTable() {
        let text = ProjectFiles.config([.init(address: 0x82002000, name: "Later", size: 0x40, reason: "line\n0x1 = {}"), .init(address: 0x82001000)])
        #expect(text.hasSuffix("[functions]\n0x82001000 = {}\n# line 0x1 = {}\n0x82002000 = { name = \"Later\", size = 0x40 }\n"))
        #expect(ProjectFiles.config([], replacing: ["SwitchToFiber": 0x82003000, "CreateFiber": 0x82002000]).hasSuffix("[shim]\nCreateFiber = 0x82002000\nSwitchToFiber = 0x82003000\n"))
        #expect(!ProjectFiles.config([]).contains("[shim]"))
        #expect(ProjectFiles.config([], jumps: ["setjmp": 0x82002000, "longjmp": 0x82001000]).hasSuffix("\nlongjmp_address = 0x82001000\nsetjmp_address = 0x82002000\n\n[functions]\n"))
        #expect(!ProjectFiles.config([]).contains("jmp"))
    }

    @Test func releaseNames() throws {
        try ReleaseNaming.check(["europe", "asia"])
        for names in [["pal", "pal_demo"], ["a", "A"], ["linux"], ["_x"], ["a b"], (1...9).map { "r\($0)" }] { #expect(throws: AppError.self) { try ReleaseNaming.check(names) } }
    }

    @Test func manifestTables() throws {
        let start = "# Made by a test\n\n[project]\nname = \"x\"\ngame_root = \"/g\"\n\n[entrypoint]\nfile_path = \"default.xex\"\nincludes = []\n"
        let once = try RexManifestEditor.settingInclude(in: start, "config/default.toml")
        #expect(once.contains("includes = [\"config/default.toml\"]"))
        #expect(try RexManifestEditor.settingInclude(in: once, "config/default.toml") == once)
        #expect(try RexManifestEditor.settingInclude(in: start.replacingOccurrences(of: "[]", with: "[\"own.toml\"]"), "config/default.toml").contains("[\"own.toml\", \"config/default.toml\"]"))

        let module = try RexManifestEditor.settingModule(in: once, name: "plug", guestPath: "game:\\plug.dll", file: "plug.dll", include: nil)
        #expect(module.contains("guest_path = \"game:\\\\plug.dll\"") && module.contains("out_directory_path = \"generated/plug\""))
        #expect(try RexManifestEditor.settingModule(in: module, name: "plug", guestPath: "game:\\plug.dll", file: "plug.dll", include: nil) == module)
        #expect(RexManifestEditor.removingModules(in: module, except: ["game:\\plug.dll"]) == module)
        #expect(RexManifestEditor.removingModules(in: module, except: []) == once)

        let releases = [RexManifestEditor.Release(name: "main", gameRoot: "/g", entrypoint: "default.xex", include: "config/main.toml"), .init(name: "asia", gameRoot: "/h", entrypoint: "default.xex", include: "config/asia.toml")]
        let several = try RexManifestEditor.settingReleases(in: once, releases: releases)
        #expect(several.contains("[variant.asia.entrypoint]") && !several.contains("\n[entrypoint]") && !several.contains("game_root = \"/g\"\n\n[entrypoint]"))
        #expect(several.range(of: "out_directory_path")!.lowerBound < several.range(of: "[project]")!.lowerBound)
        #expect(try RexManifestEditor.settingReleases(in: several, releases: releases) == several)
        #expect(throws: AppError.self) { try RexManifestEditor.settingReleases(in: start + "\n[entrypoint.functions]\n0x82001000 = {}\n", releases: releases) }
    }
}

@Suite struct AnalysisStoreTests {
    let sandbox: Sandbox
    let store: ProjectStore

    init() throws {
        sandbox = try Sandbox()
        store = sandbox.store()
    }

    private func project() async throws -> Project { try await store.create(sandbox.draft(game: try sandbox.game())) }
    private func module(_ project: Project) async throws -> GameModule { try #require(try await store.releases(for: project.id).first?.modules.first) }

    private func batch(_ addresses: [UInt32], identity: String? = nil) -> FunctionBatch {
        FunctionBatch(functions: addresses.map { address in
            var item = GameFunction(address: address, name: "sub_\(String(format: "%08X", address))")
            item.file = "x_recomp.0.cpp"
            item.instructions = 4
            item.digest = "d"
            return item
        }, calls: [FunctionCall(caller: addresses[0], callee: addresses.last!)], reported: addresses.count, sdkVersion: "0.16.1", stamp: "1", codeIdentity: identity)
    }

    private func build(_ project: Project) async throws {
        var run = ToolRun(kind: .build, command: "x", folder: project.folder, sdkVersion: "0.16.1")
        run.outcome = .succeeded
        run.endedAt = .now
        try await store.saveRun(run, diagnostics: [], for: project.id)
    }

    @Test func aNewCodegenKeepsNotesHintsAndEvidence() async throws {
        let project = try await project(), module = try await module(project)
        try await store.saveFunctions(batch([0x82001000, 0x82002000]), module: module.id, for: project.id)
        let subject = Subject.function(0x82001000, module: module.id)
        try await store.setNote(" Draws the menu ", on: subject, for: project.id)
        try await store.saveHints([.init(address: 0x82003000, name: "Later")], module: module.id, for: project.id)
        await #expect(throws: AppError.self, "Without a build there is nothing to test") {
            var draft = EvidenceDraft(); draft.method = "Looked"
            try await store.addEvidence(draft, on: subject, codeDigest: "a", for: project.id)
        }
        try await build(project)
        var draft = EvidenceDraft()
        await #expect(throws: AppError.self, "A test needs a method") { try await store.addEvidence(draft, on: subject, codeDigest: "a", for: project.id) }
        draft.method = "Opened the menu"
        try await store.addEvidence(draft, on: subject, codeDigest: "a", for: project.id)
        try await store.saveFunctions(batch([0x82001000]), module: module.id, for: project.id)
        #expect(try await store.functions(module: module.id, for: project.id).map(\.address) == [0x82001000])
        #expect(try await store.callers(of: 0x82002000, module: module.id, for: project.id).isEmpty)
        #expect(try await store.notes(for: project.id) == [subject: "Draws the menu"])
        #expect(try await store.hints(module: module.id, for: project.id).count == 1)
        #expect(try await store.evidence(for: project.id).first?.sdkVersion == "0.16.1")
        try await store.setNote("", on: subject, for: project.id)
        #expect(try await store.notes(for: project.id).isEmpty)
    }

    /// Addresses of one executable must never be used for another one.
    @Test func anotherGameFileStartsEmptyAndTheOldOneComesBack() async throws {
        var project = try await project()
        let first = try await module(project)
        let info = ProfileAndHintTests.info()
        #expect(try await store.saveInfo(info, module: first.id, for: project.id) == first.id)
        try await store.saveHints([.init(address: 0x82003000)], module: first.id, for: project.id)
        try await store.setNote("old", on: .function(0x82001000, module: first.id), for: project.id)

        try sandbox.file("other/default.xex", "XEX2 other")
        let original = project.gameSource
        project.gameSource = GameSource(kind: .folder, url: sandbox.url("other"))
        project = try await store.save(project)
        let second = try await module(project)
        #expect(second.id != first.id && second.info == nil)
        #expect(try await store.hints(module: second.id, for: project.id).isEmpty)
        try await store.saveInfo(ProfileAndHintTests.info(sha: String(repeating: "c", count: 64), digest: String(repeating: "d", count: 40)), module: second.id, for: project.id)

        project.gameSource = original
        project = try await store.save(project)
        let third = try await module(project)
        #expect(try await store.saveInfo(info, module: third.id, for: project.id) == first.id)
        #expect(try await module(project).id == first.id)
        #expect(try await store.hints(module: first.id, for: project.id).count == 1)
    }

    @Test func aProfileIsRefusedForAnotherExecutable() async throws {
        let project = try await project(), module = try await module(project), profile = ProfileAndHintTests.profile()
        await #expect(throws: AppError.self) { try await store.applyProfile(profile, hints: profile.hints(), module: module.id, for: project.id) }
        try await store.saveInfo(ProfileAndHintTests.info(sha: String(repeating: "c", count: 64), digest: nil), module: module.id, for: project.id)
        await #expect(throws: AppError.self) { try await store.applyProfile(profile, hints: profile.hints(), module: module.id, for: project.id) }
        #expect(try await store.hints(module: module.id, for: project.id).isEmpty)
    }

    @Test func aProfileCanBeAppliedAndTakenBack() async throws {
        let project = try await project(), module = try await module(project), profile = ProfileAndHintTests.profile()
        try await store.saveInfo(ProfileAndHintTests.info(), module: module.id, for: project.id)
        try await store.saveHints([.init(address: 0x82009000, reason: "mine")], module: module.id, for: project.id)
        try await store.applyProfile(profile, hints: profile.hints(), module: module.id, for: project.id)
        #expect(try await store.hints(module: module.id, for: project.id).count == 2)
        #expect(try await store.appliedProfiles(module: module.id, for: project.id) == [profile])
        let exported = try await GameAnalyzer(store: store, reader: reader(), logger: AppLogger(folder: sandbox.url("logs")))
            .makeProfile(name: "Mine", author: "Me", licence: "CC0", module: try await self.module(project), project: project)
        #expect(exported.functions.map(\.source) == ["s", "own"] && exported.sources.count == 2)
        #expect(try GameProfile.parse(exported.data()) == exported)
        try await store.removeProfile(profile.name, module: module.id, for: project.id)
        #expect(try await store.hints(module: module.id, for: project.id).map(\.reason) == ["mine"])
    }

    private func reader() -> ExecutableReader { ExecutableReader(cache: sandbox.url("cache"), logger: AppLogger(folder: sandbox.url("logs")), tools: { ToolFinder() }) }

    @Test func largeListsAreFast() async throws {
        let project = try await project(), module = try await module(project)
        let addresses = (0..<60_000).map { UInt32(0x82000000 + $0 * 16) }
        try await store.saveFunctions(batch(addresses), module: module.id, for: project.id)
        #expect(try await store.functions(module: module.id, for: project.id).count == 60_000)
    }

    @Test func importsTestedInAnotherProjectAreOnlyAHint() async throws {
        let first = try await project()
        try await build(first)
        var draft = EvidenceDraft()
        draft.method = "Heard sound"
        try await store.addEvidence(draft, on: .import("XamOne"), codeDigest: "0.16.1/", for: first.id)
        let second = try await store.create(sandbox.draft("Second", folder: "projects/second", game: sandbox.url("game")))
        #expect(try await store.importsTestedElsewhere(than: second.id) == ["XamOne": ["Example Game"]])
        #expect(try await store.importsTestedElsewhere(than: first.id).isEmpty)
        #expect(try await store.evidence(for: second.id).isEmpty)
    }
}

@Suite struct CompatibilityTests {
    private let exports = SDKExports.load(version: "0.16.1", commit: SDKCatalog.current.commit)

    private func facts(_ names: [(ordinal: Int, name: String?)]?, evidence: [Subject: [Evidence]] = [:], hooks: HookScanner = HookScanner(), exports: SDKExports?) -> ProjectFacts {
        let info = names.map { names in ProfileAndHintTests.info(imports: [.init(library: "xboxkrnl.exe", version: "2.0.0.0", minimumVersion: "2.0.0.0", isKernel: true, functions: names.map { .init(ordinal: $0.ordinal, name: $0.name, exportedBySDK: $0.name != nil, variable: false, slot: 1, thunk: 2) })]) }
        let module = GameModule(id: 1, releaseID: 1, name: "default", info: info, functions: FunctionSummary(count: 1, reported: 1, importedAt: .now, sdkVersion: "0.16.1", stamp: ""))
        return ProjectFacts(releases: [GameRelease(id: 1, name: "main", isMain: true, modules: [module])], hooks: hooks, exports: exports, sdkVersion: "0.16.1", notes: [:], evidence: evidence, lastBuild: nil, buildProblems: [], lostHooks: [])
    }

    private func evidence(_ passed: Bool, _ digest: String, _ subject: Subject) -> Evidence { Evidence(id: 1, subject: subject, at: .now, passed: passed, method: "m", result: "", sdkVersion: nil, buildRunID: nil, codeDigest: digest) }

    @Test func theExportListIsComplete() throws {
        let exports = try #require(exports)
        #expect(exports.count == 922 + 1735 + 255)
        #expect(exports["DbgPrint"]?.state == .code && exports["DbgPrint"]?.ordinal == 3)
        #expect(exports["XamContentResolve"]?.state == .stub && exports["NtReadFile"]?.category == .filesystem)
        #expect(SDKExports.load(version: "0.14.0", commit: nil) == nil && SDKExports.load(version: "0.16.1", commit: "other") == nil && SDKExports.load(version: "../x", commit: nil) == nil)
    }

    @Test func everyCategoryStartsUnknown() {
        let reports = CompatibilityOverview.make(facts(nil, exports: exports), callers: nil)
        #expect(reports.count == 12 && reports.allSatisfy { $0.status == .unknown })
        #expect(CompatibilityOverview.make(facts([(190, "NtReadFile")], exports: nil), callers: nil).first { $0.category == .kernel }?.status == .unknown)
    }

    @Test func statusComesFromImportsAndTests() throws {
        let names: [(Int, String?)] = [(3, "DbgPrint"), (240, "NtReadFile"), (281, "RtlCaptureContext"), (9999, nil)]
        func status(_ category: CompatibilityCategory, _ facts: ProjectFacts) -> CategoryStatus? { CompatibilityOverview.make(facts, callers: ["NtReadFile": 7]).first { $0.category == category }?.status }
        let plain = facts(names, exports: exports)
        #expect(status(.filesystem, plain) == .untested, "Code in the SDK is not a test")
        #expect(status(.kernel, plain) == .needsWork && status(.audio, plain) == .notUsed)
        #expect(status(.filesystem, facts(names, evidence: [.category(.filesystem): [evidence(true, "0.16.1", .category(.filesystem))]], exports: exports)) == .tested)
        #expect(status(.filesystem, facts(names, evidence: [.category(.filesystem): [evidence(true, "0.14.0", .category(.filesystem))]], exports: exports)) == .untested, "A test with another SDK does not count")
        #expect(status(.filesystem, facts(names, evidence: [.import("NtReadFile"): [evidence(false, "0.16.1/", .import("NtReadFile"))]], exports: exports)) == .failed)
        let kernel = try #require(CompatibilityOverview.make(plain, callers: ["NtReadFile": 7]).first { $0.category == .kernel })
        #expect(kernel.missing.map(\.state).sorted { $0.rawValue < $1.rawValue } == [.missing, .stub])
    }

    @Test func anOwnImplementationCountsAndAStubDoesNot() {
        var hooks = HookScanner()
        hooks.add("REX_EXPORT(__imp__RtlCaptureContext, mine)\nREX_EXPORT_STUB(__imp__RtlUnwind);", file: URL(filePath: "/x.cpp"))
        let facts = facts([(281, "RtlCaptureContext"), (327, "RtlUnwind")], hooks: hooks, exports: exports)
        #expect(!facts.isMissing("RtlCaptureContext") && facts.isMissing("RtlUnwind"))
    }

    @Test func aTestOfEarlierCodeDoesNotCount() {
        let module = facts([], exports: exports).releases[0].modules[0]
        var function = GameFunction(address: 0x82001000, name: "Start")
        function.digest = "new"
        function.imports = ["RtlCaptureContext"]
        let subject = Subject.function(0x82001000, module: 1)
        for (digest, expected) in [("0.16.1/new/", FunctionStatus.tested), ("0.16.1/old/", .needsImplementation)] {
            let entries = facts([], evidence: [subject: [evidence(true, digest, subject)]], exports: exports).entries([function], module: module, folder: URL(filePath: "/none"))
            #expect(entries[0].primary == expected && entries[0].evidence.count == 1)
            #expect(entries[0].problems == ["Calls RtlCaptureContext, which the SDK does not implement"])
        }
    }

    @Test func reports() throws {
        let sandbox = try Sandbox()
        var project = Project(id: UUID(), displayName: "=A | game", rexName: "x", details: "", origin: .created, folder: sandbox.url("secret place"), rexProjectFolder: nil, gameSource: nil, entrypointPath: nil, outputFolder: sandbox.url("o"), sdkVersion: "0.16.1", sdkCommit: nil, createdAt: .now, updatedAt: .now)
        project.sdkVersion = "0.16.1"
        let facts = facts([(3, "DbgPrint"), (281, "RtlCaptureContext")], exports: exports)
        var function = GameFunction(address: 0x82001000, name: "sub_82001000")
        function.instructions = 3
        function.imports = ["RtlCaptureContext"]
        var entries = facts.entries([function], module: facts.releases[0].modules[0], folder: sandbox.url("none"))
        entries[0].note = "=1+1, \"quoted\""
        let content = ReportContent(project: project, facts: facts, categories: CompatibilityOverview.make(facts, callers: ["RtlCaptureContext": 1]), entries: [1: entries])
        for kind in ReportKind.allCases {
            for format in ReportFormat.allCases {
                let text = ReportWriter.write(kind, as: format, content)
                #expect(text.contains("RtlCaptureContext") && text.contains("0x82001000") && !text.contains("secret place"))
            }
        }
        #expect(ReportWriter.write(.missing, as: .markdown, content).hasPrefix("# Missing functions report: =A \\| game\n\nTitle ID "))
        let csv = ReportWriter.write(.missing, as: .csv, content)
        #expect(csv.contains("\"'=1+1, \"\"quoted\"\"\"") && !csv.contains("DbgPrint"))
        #expect(Set(csv.split(separator: "\r\n").dropLast().map { $0.count { $0 == "," } }).count == 1)
    }
}

@Suite struct FunctionFilterTests {
    private func entry(_ address: UInt32, _ name: String? = nil, _ statuses: Set<FunctionStatus> = [.generated], size: Int = 4) -> FunctionEntry {
        var function = GameFunction(address: address, name: name ?? "sub_\(String(format: "%08X", address))")
        function.instructions = size
        return FunctionEntry(function: function, statuses: statuses, primary: FunctionStatusRules.primary(statuses), problems: [], hook: nil, note: nil, evidence: [], codeDigest: "", importStatus: .notUsed)
    }

    @Test func searchesFiltersAndSorts() {
        let rows = [entry(0x82001000, "Start", [.generated, .failed]), entry(0x82002000, size: 9), entry(0x82003000, "restart")]
        func ids(_ filter: FunctionFilter) -> [UInt32] { filter.apply(to: rows).map(\.id) }
        #expect(ids(FunctionFilter(search: " START ")) == [0x82001000, 0x82003000])
        #expect(ids(FunctionFilter(search: "0x82002")) == [0x82002000] && ids(FunctionFilter(search: "82003000")) == [0x82003000])
        #expect(ids(FunctionFilter(status: .failed)) == [0x82001000] && ids(FunctionFilter(search: "nothing at all that is there")).isEmpty)
        #expect(ids(FunctionFilter(sort: .init(.size, ascending: false))).first == 0x82002000)
        #expect(ids(FunctionFilter(sort: .init(.status))).first == 0x82001000)
    }

    /// The table must answer while the person types.
    @Test func isFastForLargeLists() {
        let rows = (0..<60_000).map { entry(UInt32(0x82000000 + $0 * 16)) }
        let start = ContinuousClock.now
        #expect(FunctionFilter(search: "82000fF0", sort: .init(.name)).apply(to: rows).count == 1)
        #expect(ContinuousClock.now - start < .milliseconds(500))
    }
}
