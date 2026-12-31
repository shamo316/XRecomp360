import Foundation
import os
import Testing
@testable import XRecomp360Core

@Suite struct RepairTests {
    private let info = ProfileAndHintTests.info()

    private func code(_ start: UInt32, _ size: UInt32) -> ExecutableInfo {
        var info = info
        info.sections = [.init(name: ".text", address: start, size: size, executable: true, writable: false), .init(name: ".data", address: start + size, size: 0x1000, executable: false, writable: true)]
        return info
    }

    @Test func pointersIntoASectionWithoutFunctionsAreNoSignOfOne() {
        var shaders = code(0x82001000, 0x1000)
        shaders.sections.append(.init(name: ".shad", address: 0x82010000, size: 0x1000, executable: true, writable: false))
        shaders.pointedCode = [0x82001200, 0x82010000]
        #expect(AutomaticPackager.pointedStarts(shaders, starts: [0x82001000], without: []).map(\.address) == [0x82001200])
        #expect(AutomaticPackager.pointedStarts(shaders, starts: [0x82001000, 0x82010800], without: []).map(\.address) == [0x82001200, 0x82010000])
    }

    @Test func addsOnlyMissingStartsThatCanBeCode() {
        func call(_ address: String, category: String = "UnresolvedCall") -> Diagnostic { Diagnostic(.error, "x", address: address, callSite: "0x82001000", category: category) }
        let problems = [call("0x82001600"), call("0x82001600"), call("0x82001602"), call("0x82002000"), call("0x82001100"), call("0x82001200", category: "Millicode"), Diagnostic(.error, "no address")]
        let hints = AutomaticPackager.missingStarts(problems, known: [0x82001100], info: code(0x82001000, 0x1000))
        #expect(hints.map(\.address) == [0x82001600])
        #expect(hints.first?.reason == "Found by XRecomp360: a branch at 0x82001000 leads to it")
    }

    @Test func findsJumpsOutOfAFunction() throws {
        let text = "DEFINE_REX_FUNC(sub_82001014) {\n\t// beq 0x82001040\n\tif (ctx.cr0.eq) goto loc_82001040;\n\tgoto loc_82001008;\nloc_82001008:\n\t// blr\n\treturn;\n}\n\nDEFINE_REX_FUNC(sub_82001100) {\nloc_82001040:\n\tgoto loc_82001040;\n}\n"
        let found = try FunctionImporter.scan(Data(text.utf8), file: "a.cpp")
        #expect(found.map(\.missingLabels) == [[0x82001040], []])
    }

    @Test func aFunctionGoesOnToTheStartOfTheNextOne() throws {
        let check = FunctionImporter.CodeCheck(broken: [(0x82B66588, [0x82B69DC0])], starts: [0x82B66588, 0x82B68038, 0x82B69DD0, 0x82B69E20])
        let hint = FunctionHint(address: 0x82B66588, name: "Mine", reason: "x")
        let longer = try AutomaticPackager.longerFunctions(check, hints: [hint.address: hint])
        #expect(longer.map(\.size) == [0x3848] && longer.first?.name == "Mine")
        #expect(throws: AppError.self, "The same repair is not tried twice") { try AutomaticPackager.longerFunctions(check, hints: [hint.address: longer[0]]) }
        #expect(throws: AppError.self, "A jump backwards out of the function") { try AutomaticPackager.longerFunctions(.init(broken: [(0x82B66588, [0x82B60000])], starts: check.starts), hints: [:]) }
        #expect(throws: AppError.self, "No function follows") { try AutomaticPackager.longerFunctions(.init(broken: [(0x82B69E20, [0x82B69F00])], starts: check.starts), hints: [:]) }
    }

    @Test func aFunctionKeepsItsLastPartBehindTheCodeForErrors() throws {
        let text = "DEFINE_REX_FUNC(sub_82B5ECC8) {\n\t// b 0x82b5f124\n\tREXCPU_FATAL(\"Unresolved call from 0x82B5F05C to 0x82B5F124\");\n\treturn;\n}\nDEFINE_REX_FUNC(far) {\n\t// b 0x82b7f124\n\tREXCPU_FATAL(\"Unresolved call from 0x82B5F05C to 0x82B7F124\");\n}\nDEFINE_REX_FUNC(back) {\n\t// beq 0x82b5f000\n\tif (ctx.cr0.eq) REXCPU_FATAL(\"Unresolved branch from 0x82B5F05C to 0x82B5F000\");\n}\n"
        let found = try FunctionImporter.scan(Data(text.utf8), file: "a.cpp")
        #expect(found.map(\.partsAhead) == [[0x82B5F124], [], []] && found.allSatisfy(\.losesItsWay))
        let check = FunctionImporter.CodeCheck(cutShort: [(0x82B5ECC8, [0x82B5F124])], starts: [0x82B5ECC8, 0x82B5F068, 0x82B5F0C4, 0x82B5F144])
        let whole = AutomaticPackager.wholeFunctions(check, known: [])
        #expect(whole.map(\.size) == [0x47C] && whole.first?.reason == "Found by XRecomp360: its last part begins at 0x82B5F124")
        #expect(AutomaticPackager.wholeFunctions(check, known: [0x82B5ECC8]).isEmpty, "The same repair is not tried twice")
        #expect(AutomaticPackager.wholeFunctions(.init(cutShort: check.cutShort, starts: [0x82B5ECC8]), known: []).isEmpty, "No function follows")
    }

    @Test func readsMissedFunctionsFromALog() {
        let log = "  1.00 4 cpu: Call to invalid or unregistered function at guest address 0x82588FF8\n  1.00 4 cpu: Call to invalid or unregistered function at guest address 0x82588FF8\nother 0x82000000"
        #expect(AutomaticPackager.functionsMissing(in: log) == [0x82588FF8])
    }

    /// The numbers follow a measured game that keeps 30 in its menus and ran at 40 in its battles, and one that stays at 30.
    @Test func pointsOutAGameThatMayRunTooFast() {
        func lines(_ all: Int, near30: Int, _ count: Int) -> String {
            String(repeating: "Pictures: \(all) (to 20 ms: 0, 28: \(all - near30), 38: \(near30), 55: 0, 100: 0, longer: 0), longest 34 ms, held back 0, waited 0.0 s for the graphics processor\n", count: count)
        }
        let menus = lines(300, near30: 299, 5), battles = lines(400, near30: 200, 5)
        #expect(AutomaticPackager.mayRunTooFast(menus + battles))
        #expect(!AutomaticPackager.mayRunTooFast(menus), "A game at 30")
        #expect(!AutomaticPackager.mayRunTooFast(lines(600, near30: 0, 20)), "A game at 60")
        #expect(!AutomaticPackager.mayRunTooFast(menus + lines(400, near30: 200, 2)), "Two short parts are not enough")
        #expect(!AutomaticPackager.mayRunTooFast("Held at 30 pictures a second\n" + menus + battles))
    }

    @Test func findsSettingsThatHelp() throws {
        func found(_ log: String) -> [KnownProblems.Problem] { AutomaticPackager.problems(in: log).map(\.0) }
        #expect(found("Vertex fetch constant 95 (00000000 00000000) has \"invalid\" type! This is") == [.fetchConstants])
        #expect(found("SIGSEGV reading 0x10000A014, guest address 0x0000A014, guest thread 6 main") == [.firstPage])
        #expect(found("guest address 0x0000A014 is in no heap\nguest address 0x7000A014, guest thread 6").isEmpty)
        #expect(found("Call to invalid or unregistered function at guest address 0x00000000").isEmpty)
        let list = try #require(KnownProblems.ofTheApp)
        #expect(!list.games.isEmpty && list.games.keys.allSatisfy { $0.wholeMatch(of: /[0-9A-F]{8}/) != nil })
        #expect(list.problems(titleID: "41560893").compactMap(\.setting?.key) == ["gpu.xenos.allow_invalid_fetch_constants"])
        #expect(list.problems(titleID: "555307d6").compactMap(\.setting?.key) == ["runtime.protect_zero"])
        #expect(list.problems(titleID: nil).isEmpty)
    }

    @Test func fixesOfTheAppHookWhatTheySay() throws {
        let folder = AppData.folder.appending(path: "profiles")
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".json") {
            for hook in try GameProfile.parse(Data(contentsOf: folder.appending(path: file))).hooks ?? [] {
                var scanner = HookScanner()
                scanner.add(try String(contentsOf: folder.appending(path: hook.file), encoding: .utf8), file: folder)
                #expect(Set(scanner.hooks.keys) == Set(hook.functions) && !hook.functions.isEmpty, "\(file)")
            }
        }
    }
}

/// The whole way with the real ReXGlue and small scripts in place of the PS5 tools. The last test uses the real ones.
@Suite(.enabled(if: LiveSDK.isPresent, "The ReXGlue SDK is not in ThirdParty")) struct AutomaticPackagerTests {
    let sandbox: Sandbox
    let store: ProjectStore
    let recompiler: Recompiler
    let analyzer: GameAnalyzer
    let packager: AutomaticPackager

    init() throws {
        sandbox = try Sandbox()
        store = sandbox.store()
        let logger = AppLogger(folder: sandbox.url("logs"))
        recompiler = Recompiler(store: store, logger: logger, tools: { ToolFinder() })
        analyzer = GameAnalyzer(store: store, reader: ExecutableReader(cache: LiveSDK.helpers, logger: logger, tools: { ToolFinder() }), logger: logger)
        packager = AutomaticPackager(store: store, recompiler: recompiler, analyzer: analyzer)
    }

    final class Events: Sendable {
        let all = OSAllocatedUnfairLock<[AutomaticEvent]>(initialState: [])
        var handler: AutomaticPackager.Handler { { event in self.all.withLock { $0.append(event) } } }
        var steps: [AutomaticStep] { all.withLock { $0.compactMap { if case .step(let step) = $0 { step } else { nil } } } }
        var notes: [AutomaticNote] { all.withLock { $0.compactMap { if case .note(let note) = $0 { note } else { nil } } } }
        var lines: [String] { all.withLock { $0.compactMap { if case .run(.line(let line)) = $0 { line.text } else { nil } } } }
    }

    private func script(_ path: String, _ text: String) throws {
        let file = try sandbox.file(path, "#!/bin/sh\n" + text + "\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    /// `build` runs before the program is written.
    func kit(build: String = "", busy: Bool = false) throws -> PS5Kit {
        try script("tools/start.sh", "echo \"start $1\" >> \"$(dirname \"$0\")/calls\"")
        try script("tools/vm.sh", "f=\"$(dirname \"$0\")/busy\"; [ ! -f \"$f\" ] || { echo 123; rm \"$f\"; }")
        try script("tools/lima/bin/limactl", busy ? "echo Running" : "echo Stopped")
        if busy { try sandbox.file("tools/busy", "x") }
        try script("backend/rexglue/build-game.sh", """
            H=$(dirname "$0"); echo x >> "$H/builds"
            \(build)
            A="$1/ps5/$3"; mkdir -p "$A/sce_sys"; echo program > "$A/eboot.bin"
            printf '{"titleId": "%s", "localizedParameters": {"defaultLanguage": "en-US", "en-US": {"titleName": "x"}}}' "$3" > "$A/sce_sys/param.json"
            """)
        try script("backend/make-pkg.sh", "mkdir -p \"$2\"; (cd \"$1\" && find game disc* addons -type f 2>/dev/null | sort) > \"$2/UP9000-$(basename \"$1\")_00-A.pkg\"")
        return PS5Kit(backend: sandbox.url("backend"), toolchain: sandbox.url("tools"))
    }

    private var builds: Int { ((try? String(contentsOf: sandbox.url("backend/rexglue/builds"), encoding: .utf8)) ?? "").count { $0 == "x" } }

    private func project(_ mode: String) async throws -> Project {
        try sandbox.file("image/a disc.iso", TestImages.disc(["default.xex": try await LiveSDK.executable(mode, in: sandbox)]))
        var draft = sandbox.draft()
        draft.gameSource = GameSource(kind: .discImage, url: sandbox.url("image/a disc.iso"))
        draft.entrypointPath = "default.xex"
        return try await store.create(draft)
    }

    @Test func goesFromAnImageToAPackage() async throws {
        let project = try await project("good"), events = Events(), kit = try kit()
        let before = try await sandbox.snapshot(sandbox.url("image"))
        let package = try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, onEvent: events.handler)
        #expect(FileManager.default.fileExists(atPath: package.path))
        #expect(events.steps == AutomaticStep.forPackage && events.notes.map(\.kind) == [.info], "\(events.notes)")
        #expect(!PS5Output(project).hasGame && PS5Output(project).hasProgram, "The .pkg holds the game now")
        #expect(try await store.runs(for: project.id, limit: 9).map(\.kind) == [.ps5Package, .ps5Build, .ps5Files, .codegen, .createProject])
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, onEvent: events.handler)
        #expect(try await store.runs(for: project.id, limit: 20).count { $0.kind == .ps5Files } == 2, "The game is unpacked again")
        #expect(FileManager.default.fileExists(atPath: package.path) && !PS5Output(project).hasGame)
        #expect(try await sandbox.snapshot(sandbox.url("image")) == before, "The original files must stay as they are")
    }

    /// It would otherwise stop only after the code was made, which takes minutes with a real game.
    @Test func stopsAtOnceForAnImageThatIsNotComplete() async throws {
        let project = try await project("good"), events = Events(), image = sandbox.url("image/a disc.iso")
        let whole = try Data(contentsOf: image)
        try whole.prefix(whole.count - 4_096).write(to: image)
        _ = try await store.acceptCurrentSource(project.id)
        await #expect { try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit(), onEvent: events.handler) } throws: { ($0 as? AppError)?.title == "The disc image is not complete" }
        #expect(try await store.runs(for: project.id, limit: 9).isEmpty && events.steps == [.read])
        try whole.write(to: image)
        _ = try await store.acceptCurrentSource(project.id)
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit(), onEvent: events.handler)
    }

    @Test func putsEveryDiscIntoItsOwnFolder() async throws {
        let sdk = LiveSDK.sdk, files = FileManager.default
        var discs: [GameDisc] = []
        for number in 1...2 {
            try sandbox.file("discs/\(number).iso", TestImages.disc(["default.xex": try await LiveSDK.executable("good", disc: "\(number)/2", in: sandbox), "part\(number).bin": Data("\(number)".utf8)]))
            discs.append(try await analyzer.disc(GameSource(kind: .discImage, url: sandbox.url("discs/\(number).iso")), entrypoint: "default.xex", sdk: sdk))
        }
        #expect(discs.map(\.number) == [1, 2] && discs.map(\.count) == [2, 2] && discs[0].isOfSameGame(as: discs[1]) && discs[0].program == discs[1].program)
        var draft = sandbox.draft()
        draft.gameSource = GameSource(kind: .discImage, url: discs[0].url)
        draft.entrypointPath = "default.xex"
        let project = try await store.create(draft), output = PS5Output(project), events = Events(), kit = try kit()
        func has(_ path: String) -> Bool { files.fileExists(atPath: output.app.appending(path: path).path) }
        // The stand-in for the packer writes the names of the game's files into the package.
        func packed() -> [String] { ((try? String(contentsOf: output.package ?? output.packages, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

        try output.setDiscs(discs)
        try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: events.handler)
        #expect(packed() == ["disc2/default.xex", "disc2/part2.bin", "game/default.xex", "game/part1.bin"] && !has("game") && !has("disc2"))
        #expect(events.notes.filter { $0.kind == .warning }.map(\.text) == ["The game has no call that changes the disc, so it may never use the others."])
        try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: events.handler)
        #expect(try await store.runs(for: project.id, limit: 30).count { $0.kind == .ps5Files } == 4, "Both discs are unpacked again")

        // Another disc in the place of the second one.
        let second = try Data(contentsOf: discs[1].url)
        try Data(contentsOf: discs[0].url).write(to: discs[1].url)
        await #expect { try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: events.handler) } throws: { ($0 as? AppError)?.title == "Disc 2 is another disc now" }
        try second.write(to: discs[1].url)

        try output.setDiscs([discs[0]])
        let alone = Events()
        try await packager.run(project.id, sdk: sdk, kit: kit, askForDiscs: { $0 }, onEvent: alone.handler)
        #expect(packed() == ["game/default.xex", "game/part1.bin"])
        #expect(alone.notes.filter { $0.kind == .warning }.map(\.text) == ["The game has 2 discs, and this .pkg is made without disc 2. The game stops when it asks for a disc that is missing."])
    }

    @Test func putsAddOnsNextToTheGame() async throws {
        let project = try await project("good"), output = PS5Output(project), kit = try kit(), sdk = LiveSDK.sdk
        let titleID = try #require(try await analyzer.disc(GameSource(kind: .discImage, url: sandbox.url("image/a disc.iso")), entrypoint: "default.xex", sdk: sdk).titleID)
        let title = try #require(UInt32(titleID, radix: 16))
        let one = try sandbox.file("dlc/ONE", TestAddOn.package("One", title: title)), two = try sandbox.file("dlc/TWO", TestAddOn.package("Two", title: title, files: ["code.xex"]))
        func packed() -> [String] { ((try? String(contentsOf: output.package ?? output.packages, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

        let events = Events(), before = try await sandbox.snapshot(sandbox.url("dlc"))
        try output.setAddOns(AddOnReader.find(in: [one, two]).addOns)
        try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: events.handler)
        #expect(packed() == ["addons/ONE", "addons/TWO", "game/default.xex"])
        #expect(!FileManager.default.fileExists(atPath: output.addOnFolder.path), "The package holds them now")
        #expect(events.notes.contains { $0.text == "With 2 add-ons: One, Two." })
        #expect(events.notes.filter { $0.kind == .warning }.map { $0.text.hasPrefix("The add-on “Two” holds program code (code.xex)") } == [true])
        #expect(try await sandbox.snapshot(sandbox.url("dlc")) == before, "The original files must stay as they are")

        // As after a crash in the middle of the last step. The clean-up takes only what the list names.
        try output.placeAddOns(output.addOns)
        #expect(try await recompiler.leftovers(of: project).items.contains { $0.lastPathComponent == "addons" })
        try Data("mine".utf8).write(to: output.addOnFolder.appending(path: "mine"))
        #expect(try await !recompiler.leftovers(of: project).items.contains { $0.lastPathComponent == "addons" })
        try output.removeAddOnCopies()

        func stops(_ title: String) async {
            await #expect { try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: Events().handler) } throws: { ($0 as? AppError)?.title == title }
        }
        try TestAddOn.package("Other", title: title ^ 1).write(to: two)
        await stops("“Other” belongs to another game")
        try FileManager.default.removeItem(at: two)
        await stops("The add-on “Two” is missing")
        #expect(packed().count == 3, "The last good package stays")

        try output.setAddOns([])
        #expect(!FileManager.default.fileExists(atPath: output.addOnList.path))
        try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: Events().handler)
        #expect(packed() == ["game/default.xex"])
    }

    @Test func makesNothingBeforeTheMissingDiscIsAnswered() async throws {
        let sdk = LiveSDK.sdk, kit = try kit()
        var discs: [GameDisc] = []
        for number in 1...2 {
            try sandbox.file("discs/\(number).iso", TestImages.disc(["default.xex": try await LiveSDK.executable("good", disc: "\(number)/2", in: sandbox)]))
            discs.append(try await analyzer.disc(GameSource(kind: .discImage, url: sandbox.url("discs/\(number).iso")), entrypoint: "default.xex", sdk: sdk))
        }
        var draft = sandbox.draft()
        draft.gameSource = GameSource(kind: .discImage, url: discs[0].url)
        draft.entrypointPath = "default.xex"
        let project = try await store.create(draft), output = PS5Output(project), both = discs, asked = OSAllocatedUnfairLock<[[Int]]>(initialState: [])
        func kinds() async throws -> [RunKind] { try await store.runs(for: project.id, limit: 30).map(\.kind) }

        let unanswered = Events()
        await #expect { try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: unanswered.handler) } throws: { ($0 as? AppError)?.title == "A disc of the game is missing" }
        await #expect(throws: CancellationError.self) {
            try await packager.run(project.id, sdk: sdk, kit: kit, askForDiscs: { _ in throw CancellationError() }, onEvent: unanswered.handler)
        }
        #expect(try await kinds() == [.createProject] && builds == 0 && Set(unanswered.steps) == [.read], "No code, no unpacked game, no program")

        let events = Events()
        try await packager.run(project.id, sdk: sdk, kit: kit, askForDiscs: { have in
            asked.withLock { $0.append(have.map(\.number)) }
            return both
        }, onEvent: events.handler)
        #expect(asked.withLock { $0 } == [[1]])
        #expect(try String(contentsOf: #require(output.package), encoding: .utf8) == "disc2/default.xex\ngame/default.xex\n")
        #expect(!events.notes.contains { $0.text.contains("made without disc") })
        try await packager.run(project.id, sdk: sdk, kit: kit, onEvent: events.handler)
        #expect(output.discs == both, "The added disc is remembered, so nobody is asked again")
    }

    /// ReXGlue takes the small function for a part of the one in front of it, and the game would stop when it calls it.
    @Test func findsAFunctionThatOnlyAPointerLeadsTo() async throws {
        let project = try await project("pointer"), events = Events()
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        let folder = project.rexFolder.appending(path: "generated/default", directoryHint: .isDirectory)
        #expect(try await !FunctionImporter.check(folder).starts.contains(0x82001070), "ReXGlue misses it without help")
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit(), onEvent: events.handler)
        #expect(try await FunctionImporter.check(folder).starts.contains(0x82001070))
        #expect(events.notes.contains { $0.kind == .fixed && $0.text == "ReXGlue had missed 1 function that only a pointer leads to: 0x82001070." }, "\(events.notes)")
        let module = try #require(try await store.releases(for: project.id).first?.modules.first)
        #expect(module.info?.pointedCode == [0x82001020, 0x82001070], "The first is the jump to DbgPrint")
        #expect(try await store.hints(module: module.id, for: project.id).map(\.address) == [0x82001070])
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
        let again = Events()
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit(), onEvent: again.handler)
        #expect(!again.notes.contains { $0.kind == .fixed }, "The hint stays, so there is nothing new to tell")
    }

    /// V0.5.0 took a jump to a console function for a function of the game, and the program could not be linked. Its projects still have that hint.
    @Test func removesAHintForAJumpToTheConsole() async throws {
        let project = try await project("pointer")
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit()) { _ in }
        let module = try #require(try await store.releases(for: project.id).first?.modules.first)
        try await store.saveHints([FunctionHint(address: 0x82001020, reason: AutomaticPackager.pointerReason)], module: module.id, for: project.id)
        try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        let folder = project.rexFolder.appending(path: "generated/default", directoryHint: .isDirectory)
        #expect(try await FunctionImporter.check(folder).absent == [0x82001020])
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit()) { _ in }
        #expect(try await store.hints(module: module.id, for: project.id).map(\.address) == [0x82001070])
        #expect(try await FunctionImporter.check(folder).absent.isEmpty)
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
    }

    /// Without the two names a longjmp only changes registers, and the game goes on in the wrong function.
    @Test func namesSetjmpAndLongjmp() async throws {
        let project = try await project("jump"), events = Events()
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit(), onEvent: events.handler)
        let info = try #require(try await store.releases(for: project.id).first?.modules.first?.info)
        let places = try #require(info.jumpFunctions)
        #expect(Set(places.keys) == ["setjmp", "longjmp"] && info.warnings.isEmpty)
        let folder = project.rexFolder.appending(path: "generated/default", directoryHint: .isDirectory)
        let code = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("_recomp") }.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        #expect(code.contains("ppc_setjmp("))
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
    }

    @Test func doesNotInventCodeForACallIntoNothing() async throws {
        let project = try await project("bad"), events = Events(), kit = try kit()
        await #expect { try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, onEvent: events.handler) } throws: { ($0 as? AppError)?.title == "The code calls places that hold no code" }
        let module = try #require(try await store.releases(for: project.id).first?.modules.first)
        #expect(try await store.hints(module: module.id, for: project.id).isEmpty, "The wrong hint is taken back")
        #expect(!FileManager.default.fileExists(atPath: project.rexFolder.appending(path: "generated/default").path))
        #expect(events.steps.last == .generate && builds == 0 && events.notes.isEmpty)
    }

    @Test func triesABuildAgainOnlyWithoutAnErrorInTheCode() async throws {
        let project = try await project("good"), events = Events()
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit(build: "[ $(wc -l < \"$H/builds\") -gt 1 ] || { echo Killed; exit 1; }"), onEvent: events.handler)
        #expect(builds == 2 && events.notes.map(\.kind) == [.warning, .info])
        try FileManager.default.removeItem(at: sandbox.url("backend"))
        let broken = try kit(build: "echo 'a.cpp:3:1: error: no'; exit 1")
        await #expect { try await packager.run(project.id, sdk: LiveSDK.sdk, kit: broken, onEvent: events.handler) } throws: { ($0 as? AppError)?.explanation == "a.cpp:3: no" }
        #expect(builds == 1)
    }

    @Test func seesABuildThatIsStillCopyingItsFiles() async throws {
        let kit = try kit()
        try sandbox.folder("tools/shared/ps5-game-99999999")
        try sandbox.folder("tools/shared/ps5-rexglue")
        #expect(await !kit.isUsedByAnotherBuild, "That build has ended without removing its folder")
        try sandbox.folder("tools/shared/ps5-game-\(getpid())")
        #expect(await kit.isUsedByAnotherBuild)
    }

    @Test(.timeLimit(.minutes(1))) func waitsForAnotherBuild() async throws {
        let project = try await project("good"), events = Events()
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit(busy: true), onEvent: events.handler)
        #expect(events.lines.contains { $0.hasPrefix("Another build uses") })
    }

    @Test func addsAFixOnce() async throws {
        let project = try await project("good")
        try await recompiler.createProject(project, sdk: LiveSDK.sdk) { _ in }
        try sandbox.file("fixes/a.cpp", "#include <rex/ppc/hook.h>\nREX_EXTERN(__imp__sub_82001014);\nREX_HOOK_RAW(sub_82001014) { __imp__sub_82001014(ctx, base); }\n")
        let hook = GameProfile.Hook(title: "A", file: "a.cpp", functions: ["sub_82001014"], reason: "", testedWithSDK: ["0.16.1"], source: "s")
        #expect(try await analyzer.addHook(hook, to: project, from: sandbox.url("fixes")))
        #expect(try await !analyzer.addHook(hook, to: project, from: sandbox.url("fixes")))
        var outside = hook
        outside.file = "../a.cpp"
        outside.functions = ["sub_8200102C"]
        await #expect(throws: AppError.self) { try await analyzer.addHook(outside, to: project, from: sandbox.url("fixes")) }
        try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in }
        #expect(try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in }.isCleanSuccess)
    }

    @Test func learnsFromTheLogOfItsOwnGameOnly() async throws {
        let project = try await project("good")
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit()) { _ in }
        let line = "  2.00 4 cpu: Call to invalid or unregistered function at guest address 0x82001030\n"
        let other = try sandbox.file("other.log", "XRecomp360, other, build 1234, ReXGlue 0.16.1\n" + line)
        await #expect { try await packager.learn(from: other, project: project) } throws: { ($0 as? AppError)?.title == "The log is from another game" }
        let own = try sandbox.file("game.log", "XRecomp360, example, build 1234, ReXGlue 0.16.1\n" + line)
        #expect(try await packager.learn(from: own, project: project).map(\.kind) == [.fixed])
        #expect(try await store.hints(module: #require(store.releases(for: project.id).first?.modules.first).id, for: project.id).map(\.address).contains(0x82001030))
        await #expect(throws: AppError.self, "Nothing new") { try await packager.learn(from: own, project: project) }
    }

    /// Clean Up in Settings leaves the settings and hints, so everything else can be made from the game again.
    @Test func makesAGameAgainAfterACleanUp() async throws {
        let project = try await project("good"), kit = try kit(), output = PS5Output(project)
        let before = try await sandbox.snapshot(sandbox.url("image"))
        func cleanUp() async throws {
            let found = try await recompiler.removeLeftovers(of: project, includingCode: true)
            #expect(found.kept == nil && !found.items.isEmpty, "\(found)")
            #expect(!output.hasProgram && output.package != nil)
            #expect(try await !recompiler.hasGeneratedCode(project))
        }
        func names() async throws -> [String] { try await store.runs(for: project.id, limit: 4).map(\.kind.rawValue).reversed() }
        let first = try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit) { _ in }
        // ReXGlue finds this function itself, so the hint is right.
        let missed = try #require(try await FunctionImporter.check(project.rexFolder.appending(path: "generated/default")).starts.last), address = missed.hexAddress
        try await cleanUp()
        // Alone, the steps that need the code say what is missing.
        await #expect { try await recompiler.buildForPS5(project, sdk: LiveSDK.sdk, kit: kit) { _ in } } throws: { ($0 as? AppError)?.title == "The generated code is not there" }
        await #expect(throws: AppError.self) { try await recompiler.finishPackage(project, sdk: LiveSDK.sdk, kit: kit) { _ in } }

        #expect(try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit) { _ in } == first)
        #expect(try await names() == ["codegen", "ps5Files", "ps5Build", "ps5Package"])
        #expect(try await recompiler.hasGeneratedCode(project))
        #expect(output.hasProgram && FunctionImporter.stamp(of: project.rexFolder.appending(path: "generated/default")) != nil)
        try await cleanUp()

        let log = try sandbox.file("game.log.1", "XRecomp360, example, build 1234, ReXGlue 0.16.1\n  2.00 4 cpu: Call to invalid or unregistered function at guest address \(address)\n")
        #expect(try await packager.learn(from: log, project: project).map(\.kind) == [.fixed])
        try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit) { _ in }
        #expect(try String(contentsOf: project.rexFolder.appending(path: "config/default.toml"), encoding: .utf8).contains(address))
        #expect(try await FunctionImporter.check(project.rexFolder.appending(path: "generated/default")).starts.contains(missed))
        try await cleanUp()

        var changed = try await store.load(project.id)
        changed.ps5Title = "Another Name"
        changed = try await store.save(changed)
        let picture = try #require(GameTile.draw("x", nil, named: true))
        try PS5Output(changed).setIcon(from: sandbox.file("picture.png", picture))
        try output.setHoldsAt30(true)
        let renamed = try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit) { _ in }
        #expect(renamed.lastPathComponent.hasPrefix("[Another Name]") && !FileManager.default.fileExists(atPath: first.path))
        #expect(try String(contentsOf: output.app.appending(path: "sce_sys/param.json"), encoding: .utf8).contains("Another Name"))
        #expect(try Data(contentsOf: output.app.appending(path: "sce_sys/icon0.png")) == Data(contentsOf: output.icon))
        #expect(try String(contentsOf: output.app.appending(path: "settings.txt"), encoding: .utf8).contains("hold_at_30=1"))
        try await cleanUp()
        #expect(output.holdsAt30 && output.hasIcon)
        #expect(try await sandbox.snapshot(sandbox.url("image")) == before, "The original files must stay as they are")
    }

    /// With the real PS5 tools and a game of your own. AUTO_GAME is its image, or one line for each disc, and AUTO_OUT a new folder, or the one of an earlier run. AUTO_PLAIN=1 leaves out the known fixes, and
    /// AUTO_BACKEND is another copy of the PS5 runtime. AUTO_UPDATE=1 makes a small update for the package of an earlier run.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AUTO_GAME"] != nil)) func realGame() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(filePath: try #require(environment["AUTO_OUT"]), directoryHint: .isDirectory)
        let logger = AppLogger(folder: folder.appending(path: "applogs"))
        let store = ProjectStore(libraryURL: folder.appending(path: "library.sqlite"), logger: logger, projectsFolder: { folder })
        let reader = ExecutableReader(cache: LiveSDK.helpers, logger: logger, tools: { ToolFinder() })
        let recompiler = Recompiler(store: store, logger: logger, reader: reader, tools: { ToolFinder() }), analyzer = GameAnalyzer(store: store, reader: reader, logger: logger)
        var draft = ProjectDraft(folder: folder.appending(path: "project"))
        var discs: [GameDisc] = []
        for path in try #require(environment["AUTO_GAME"]).split(separator: "\n") {
            discs.append(try await analyzer.disc(GameSourceDetector.detect(URL(filePath: String(path))), entrypoint: "default.xex", sdk: LiveSDK.sdk))
        }
        discs.sort { $0.number < $1.number }
        let first = try #require(discs.first)
        #expect(discs.allSatisfy { $0 == first || $0.isOfSameGame(as: first) })
        draft.displayName = environment["AUTO_NAME"] ?? "Automatic test"
        draft.rexName = "autotest"
        draft.gameSource = try GameSourceDetector.detect(first.url)
        draft.entrypointPath = "default.xex"
        let project: Project, start = Date.now
        if let known = try await store.list().first { project = try await store.load(known.id) } else { project = try await store.create(draft) }
        try PS5Output(project).setDiscs(discs)
        let packager = AutomaticPackager(store: store, recompiler: recompiler, analyzer: analyzer, usesKnownFixes: environment["AUTO_PLAIN"] == nil)
        let near = try #require(PS5Kit.near(URL(filePath: #filePath)))
        let kit = PS5Kit(backend: environment["AUTO_BACKEND"].map { URL(filePath: $0, directoryHint: .isDirectory) } ?? near.backend, toolchain: near.toolchain)
        let package = try await packager.run(project.id, sdk: LiveSDK.sdk, kit: kit, isUpdate: environment["AUTO_UPDATE"] != nil) { event in
            let time = Int(Date.now.timeIntervalSince(start))
            switch event {
            case .step(let step): print("LIVE \(time) s: \(step.title)")
            case .note(let note): print("LIVE \(time) s: \(note.kind) \(note.text)")
            case .run(.finished(let run, _)): print("LIVE \(time) s: \(run.kind.title) \(run.outcomeTitle). \(run.summary ?? "")")
            case .run(.line(let line)) where line.source == .app && !line.text.hasPrefix("$"): print("LIVE \(line.text)")
            default: break
            }
        }
        print("LIVE \(package.path)")
    }
}
