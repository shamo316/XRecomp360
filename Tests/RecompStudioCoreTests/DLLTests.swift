import Foundation
import Testing
@testable import RecompStudioCore

/// Games that keep part of their code in DLL files.
@Suite struct DLLTests {
    private func module(_ id: Int64, _ path: String, at base: UInt32 = 0x88000000, size: UInt32 = 0x10000, code: UInt32 = 0x1000, needs: [String] = []) -> GameModule {
        var info = ProfileAndHintTests.info(path: path, imports: needs.map { .init(library: $0, version: "", minimumVersion: "", isKernel: $0 == "xboxkrnl.exe", functions: []) })
        info.isDLL = id > 1
        info.loadAddress = base
        info.imageSize = size
        info.sections = [.init(name: ".text", address: base + 0x1000, size: code, executable: true, writable: false)]
        return GameModule(id: id, releaseID: 1, name: "m\(id)", guestPath: id > 1 ? "game:\\\(path)" : nil, filePath: path, info: info)
    }

    @Test func movesOnlyTablesThatHaveNoRoom() {
        // A table for 0x1000 bytes of code takes 0x30000.
        let main = module(1, "default.xex", at: 0x82000000), far = module(2, "a.dll")
        #expect(FunctionTables.places(for: [main, far]).isEmpty)
        #expect(FunctionTables.places(for: [main, module(2, "a.dll", at: 0x82020000)]) == [1: 0x8FFD0000], "The DLL lies in the table of the main executable")
        #expect(FunctionTables.places(for: [main, module(2, "a.dll", at: 0x90000000)]) == [2: 0x8FFD0000], "ReXGlue allows no table behind it")
        #expect(FunctionTables.places(for: [main, module(2, "a.dll", at: 0x8FFF0000)]) == [2: 0x8FFC0000], "The new place must not hit the DLL either")
        #expect(FunctionTables.places(for: [main, far, module(3, "b.dll")]) == [3: 0x8FFD0000], "Two DLL files at one address")
        #expect(FunctionTables.places(for: [main, module(2, "a.dll", size: 0x10800)]) == [2: 0x8FFD0000], "A table starts at a multiple of 64 KB")
    }

    @Test func theManifestHoldsThePlaceOfATable() throws {
        let start = "[project]\nname = \"x\"\n\n[entrypoint]\nfile_path = \"default.xex\"\nincludes = []\n"
        let moved = try RexManifestEditor.settingTable(in: start, 0x8FFD0000)
        #expect(moved.contains("function_table_base = 0x8FFD0000"))
        #expect(try RexManifestEditor.settingTable(in: moved, 0x8FFD0000) == moved)
        #expect(try RexManifestEditor.settingTable(in: moved, nil) == start)
        let own = start + "function_table_base = 0x8A000000\n"
        #expect(try RexManifestEditor.settingTable(in: own, 0x8FFD0000) == own && RexManifestEditor.settingTable(in: own, nil) == own, "Somebody chose that place")
        let dll = try RexManifestEditor.settingModule(in: start, name: "a", guestPath: "game:\\a.dll", file: "a.dll", include: nil, table: 0x8FFD0000)
        #expect(dll.contains("function_table_base = 0x8FFD0000"))
        #expect(try RexManifestEditor.settingModule(in: dll, name: "a", guestPath: "game:\\a.dll", file: "a.dll", include: nil, table: 0x8FFD0000) == dll)
        #expect(try !RexManifestEditor.settingModule(in: dll, name: "a", guestPath: "game:\\a.dll", file: "a.dll", include: nil).contains("function_table_base"))
    }

    @Test func knowsWhichDLLFilesAreMissing() {
        let main = module(1, "default.xex", needs: ["DMSDK_xbox360.dll", "xboxkrnl.exe", "other.dll"])
        #expect(AutomaticPackager.missingLibraries(main, among: [main, module(2, "bin/dmsdk_xbox360.dll")]) == ["other.dll"])
        #expect(AutomaticPackager.missingLibraries(main, among: [main]) == ["DMSDK_xbox360.dll", "other.dll"])
    }

    @Test func anErrorBelongsToTheFileItIsIn() {
        let main = module(1, "default.xex"), first = module(2, "bin/first.dll"), second = module(3, "second.dll")
        var parser = ReXGlueOutputParser(sdkVersion: "0.16.1")
        for (file, address) in [("default.xex", "0x82001000"), ("first.dll", "0x88001000")] {
            for line in ["  phase  \(file): Validate", "=== ANALYSIS ERRORS ===", "UnresolvedCall (1):", "  \(address) from 0x88002000: x"] { parser.read(OutputLine(.stderr, line)) }
        }
        #expect(parser.diagnostics.count == 2)
        #expect(AutomaticPackager.problems(parser.diagnostics, in: main).map(\.address) == ["0x82001000"])
        #expect(AutomaticPackager.problems(parser.diagnostics, in: first).map(\.location) == ["first.dll, 0x88001000, called from 0x88002000"])
        #expect(AutomaticPackager.problems(parser.diagnostics, in: second).isEmpty)
    }

    @Test func dllFilesOfOneNameAreToldApartByTheirFolders() {
        let first = module(2, "hl2/bin/Client.dll"), second = module(3, "tf/bin/Client.dll")
        var parser = ReXGlueOutputParser(sdkVersion: "0.16.1")
        for line in ["  phase  default.xex: Validate", "  phase  tf/bin/Client.dll: Validate", "=== ANALYSIS ERRORS ===", "UnresolvedCall (1):", "  0x88001000 from 0x88002000: x"] { parser.read(OutputLine(.stderr, line)) }
        #expect(AutomaticPackager.problems(parser.diagnostics, in: first).isEmpty)
        #expect(AutomaticPackager.problems(parser.diagnostics, in: second).map(\.location) == ["tf/bin/Client.dll, 0x88001000, called from 0x88002000"])
    }
}

/// The whole way with the real ReXGlue. The game is the one of `rexglue/tools/make_dll_test.py`, which `rexglue/tests/run-dlls.sh` also builds and runs.
@Suite(.enabled(if: LiveSDK.isPresent, "The ReXGlue SDK is not in ThirdParty")) struct AutomaticDLLTests {
    let way: AutomaticPackagerTests

    init() throws { way = try AutomaticPackagerTests() }

    private func game() async throws -> [String: Data] {
        let folder = way.sandbox.url("made")
        let script = LiveSDK.repository.appending(path: "recompstudio-ps5-runtime/rexglue/tools/make_dll_test.py")
        #expect(try await ProcessRunner.run(ToolCommand(URL(filePath: "/usr/bin/python3"), ["-I", script.path, folder.path], folder: way.sandbox.root, environment: ToolFinder().environment)) { _ in }.succeeded)
        return try Dictionary(uniqueKeysWithValues: ["default.xex", "adder.dll", "first.dll", "second.dll", "one/plug.dll", "two/plug.dll"].map { ($0, try Data(contentsOf: folder.appending(path: $0))) })
    }

    private func project(_ files: [String: Data]) async throws -> Project {
        try way.sandbox.file("image/a disc.iso", TestImages.disc(files))
        var draft = way.sandbox.draft()
        draft.gameSource = GameSource(kind: .discImage, url: way.sandbox.url("image/a disc.iso"))
        draft.entrypointPath = "default.xex"
        return try await way.store.create(draft)
    }

    @Test func addsTheDLLFilesOfTheDisc() async throws {
        let project = try await project(try await game()), events = AutomaticPackagerTests.Events(), kit = try way.kit()
        let package = try await way.packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, onEvent: events.handler)
        #expect(FileManager.default.fileExists(atPath: package.path))
        #expect(events.notes.filter { $0.kind != .info } == [AutomaticNote(.fixed, "Added 5 DLL files of the game: adder.dll, first.dll, one/plug.dll, two/plug.dll and 1 more.")])
        for name in ["default", "adder", "first", "second", "plug", "plug_2"] { #expect(FileManager.default.fileExists(atPath: project.rexFolder.appending(path: "generated/\(name)/sources.cmake").path)) }
        let manifest = try String(contentsOf: #require(try Recompiler.manifest(of: project)), encoding: .utf8)
        #expect(manifest.components(separatedBy: "function_table_base").count == 3, "first.dll and second.dll have the same address, and so have the two plug.dll")
        let targets = try String(contentsOf: project.rexFolder.appending(path: "generated/default/dll_targets.cmake"), encoding: .utf8)
        for name in ["one_plug", "two_plug"] { #expect(targets.contains("_\(name) SHARED"), "Both plug.dll need a library of their own") }
        try await way.packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, onEvent: events.handler)
        #expect(events.notes.count { $0.kind != .info } == 1, "They are added once")
    }

    @Test func stopsBeforeTheBuildWithoutADLLThatTheGameNeeds() async throws {
        var files = try await game()
        files["adder.dll"] = nil
        let project = try await project(files), kit = try way.kit(), events = AutomaticPackagerTests.Events()
        await #expect { try await way.packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, onEvent: events.handler) } throws: {
            let error = $0 as? AppError
            return error?.title == "A part of the game is missing" && error?.explanation.contains("adder.dll") == true
        }
        #expect(!events.steps.contains(.generate))
    }

    @Test func aWrongCallInADLLIsReportedThere() async throws {
        let project = try await project(["default.xex": try await LiveSDK.executable("good", in: way.sandbox), "plug.dll": try await LiveSDK.executable("dllbad", in: way.sandbox)]), kit = try way.kit()
        await #expect { try await way.packager.run(project.id, sdk: LiveSDK.sdk, kit: kit) { _ in } } throws: {
            let error = $0 as? AppError
            return error?.title == "The code calls places that hold no code" && error?.explanation.contains("in plug.dll") == true
        }
        for module in try await way.store.releases(for: project.id)[0].modules { #expect(try await way.store.hints(module: module.id, for: project.id).isEmpty) }
    }

    @Test func warnsAboutASecondProgram() async throws {
        let program = try await LiveSDK.executable("good", in: way.sandbox), events = AutomaticPackagerTests.Events()
        let project = try await project(["default.xex": program, "multi.xex": try await LiveSDK.executable("moved", in: way.sandbox)]), kit = try way.kit()
        try await way.packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, onEvent: events.handler)
        #expect(events.notes.map(\.kind) == [.warning, .info] && events.notes[0].text.contains("multi.xex"))
    }
}
