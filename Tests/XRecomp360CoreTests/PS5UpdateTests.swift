import CryptoKit
import Foundation
import Testing
@testable import XRecomp360Core

/// Small updates, with small scripts in place of the PS5 tools.
struct PS5UpdateTests {
    let sandbox: Sandbox
    let store: ProjectStore
    let recompiler: Recompiler
    let sdk = SDKInstallation(folder: LiveSDK.folder, version: "0.16.1", commit: SDKCatalog.current.commit, kind: .chosenFolder)

    init() throws {
        sandbox = try Sandbox()
        store = sandbox.store()
        recompiler = Recompiler(store: store, logger: AppLogger(folder: sandbox.url("logs")), tools: { ToolFinder() })
    }

    private func script(_ path: String, _ text: String) throws {
        let file = try sandbox.file(path, "#!/bin/sh\n" + text + "\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func kit(finish: String = "") throws -> PS5Kit {
        try script("tools/start.sh", "exit 0")
        try script("tools/vm.sh", "exit 0")
        try script("tools/lima/bin/limactl", "echo Stopped")
        try script("backend/rexglue/build-game.sh", """
            echo "$BUILD_NUMBER $TITLE_ID $GAME_CHECK $MAKER ${UPDATE_OUT:+update}" >> "$(dirname "$0")/builds"
            if [ "$UPDATE_OUT" ]; then mkdir "$UPDATE_OUT"; echo "program $BUILD_NUMBER" > "$UPDATE_OUT/update.prx"; echo names > "$UPDATE_OUT/names.bin"; exit; fi
            A="$1/ps5/$3"; mkdir -p "$A/sce_sys"; echo program > "$A/eboot.bin"
            printf '{"titleId": "%s", "localizedParameters": {"defaultLanguage": "en-US", "en-US": {"titleName": "x"}}}' "$3" > "$A/sce_sys/param.json"
            """)
        try script("backend/make-pkg.sh", "mkdir -p \"$2\"; echo pkg > \"$2/UP9000-$(basename \"$1\")_00-A.pkg\"")
        try script("backend/make-update.sh", finish.isEmpty ? "{ cat \"$1\"; echo finished; } > \"$2\"" : finish)
        return PS5Kit(backend: sandbox.url("backend"), toolchain: sandbox.url("tools"))
    }

    private var builds: [String] { ((try? String(contentsOf: sandbox.url("backend/rexglue/builds"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    private func readyProject() async throws -> Project {
        let project = try await store.create(sandbox.draft("It's: a “Game” & more", game: sandbox.game()))
        for name in ["generated/default/sources.cmake", "example_manifest.toml"] {
            let file = project.rexFolder.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("[project]\nname = \"example\"\n".utf8).write(to: file)
        }
        try await store.saveRun(ToolRun(kind: .codegen, command: "c", folder: project.rexFolder, endedAt: Timestamp.now(), exitCode: 0, outcome: .succeeded), diagnostics: [], for: project.id)
        return project
    }

    private func makePackage(_ project: Project, _ kit: PS5Kit) async throws {
        try await recompiler.unpackForPS5(project, sdk: sdk) { _ in }
        #expect(try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }.isCleanSuccess)
        #expect(try await recompiler.finishPackage(project, sdk: sdk, kit: kit) { _ in }.isCleanSuccess)
    }

    private func makeUpdate(_ project: Project, _ kit: PS5Kit) async throws -> ToolRun {
        let built = try await recompiler.buildForPS5(project, sdk: sdk, kit: kit, isUpdate: true) { _ in }
        #expect(built.isCleanSuccess && built.kind == .ps5Update, "\(built)")
        return try await recompiler.finishUpdate(project, sdk: sdk, kit: kit) { _ in }
    }

    private func number(_ data: Data, at place: Int) -> UInt32 { data.dropFirst(place).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) } }

    /// The order of the Game Updates page.
    @Test func theLastFinishedPackageIsFirst() async throws {
        let project = try await readyProject(), output = PS5Output(project), kit = try kit(), files = FileManager.default
        #expect(await store.packageFinished(project) == nil)
        try await makePackage(project, kit)
        let made = try #require(await store.packageFinished(project))
        #expect(abs(made.timeIntervalSinceNow) < 60)
        // What else happens to a game later.
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 5)], ofItemAtPath: #require(output.package).path)
        #expect(try await makeUpdate(project, kit).isCleanSuccess)
        for (kind, outcome) in [(.ps5Package, .failed), (.ps5Package, .cancelled), (.ps5Package, .running), (.ps5Build, .succeeded)] as [(RunKind, RunOutcome)] {
            try await store.saveRun(ToolRun(kind: kind, command: "c", folder: project.rexFolder, startedAt: Date.now + 100, endedAt: Date.now + 200, outcome: outcome), diagnostics: [], for: project.id)
        }
        #expect(await store.packageFinished(project) == made)
        try files.removeItem(at: output.packages)
        #expect(await store.packageFinished(project) == made, "The .pkg was moved or cleaned up")
        let moved = sandbox.url("somewhere else")
        try files.moveItem(at: project.folder, to: moved)
        #expect(try await store.packageFinished(store.openExisting(at: moved)) == made)

        // A project without a history has only the file.
        let old = try await store.create(sandbox.draft("Old", game: sandbox.game("old game"))), package = PS5Output(old).packages.appending(path: PS5Output(old).packageName), day = Date(timeIntervalSince1970: 1_700_000_000)
        try files.createDirectory(at: package.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pkg".utf8).write(to: package)
        try files.setAttributes([.modificationDate: day], ofItemAtPath: package.path)
        #expect(await store.packageFinished(old) == day)

        let games = [("B", nil), ("Newest", 300), ("a", nil), ("Same 10", 200), ("Same 9", 200), ("Oldest", 100)].compactMap { name, time -> UpdatableGame? in
            var one = old
            one.ps5Title = name
            return UpdatableGame(one, finished: time.map { Date(timeIntervalSince1970: $0) })
        }
        for list in [games, games.reversed()] { #expect(list.sorted(by: UpdatableGame.isBefore).map(\.name) == ["Newest", "Same 9", "Same 10", "Oldest", "a", "B"]) }
    }

    @Test func makesAnUpdateForTheLastPackage() async throws {
        let project = try await readyProject(), output = PS5Output(project), kit = try kit()
        try await makePackage(project, kit)
        #expect(output.updateRefusal(project.gameSource) == nil && output.lastUpdate == nil && output.update == nil)
        #expect(!output.hasGame, "The unpacked game is gone, and an update does not need it")
        try output.apply(.init(showsPS5Buttons: false, sharpensPicture: true))
        try output.set("triggers", "pedals.5.0.3")  // from a test version, the app only carries it along
        let before = try await sandbox.snapshot(output.app), package = try Data(contentsOf: #require(output.package))
        let run = try await makeUpdate(project, kit)
        #expect(run.isCleanSuccess && run.summary?.hasPrefix("Update 2,") == true, "\(run)")
        #expect(try await sandbox.snapshot(output.app) == before, "The app folder stays as it is")
        #expect(try Data(contentsOf: #require(output.package)) == package)
        #expect(output.lastUpdate == 2)
        let update = try #require(output.update), folder = update.appending(path: output.appID), own = folder.appending(path: "update-2")
        #expect(update.lastPathComponent == "Update for \(PS5Output.fileName(output.title))")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["info.bin", "update-2"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: own.path).sorted() == ["names.bin", "settings.txt", "update.prx"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.updates.path) == [update.lastPathComponent], "Nothing half finished stays")
        for name in ["", "info.bin", "update-2", "update-2/names.bin", "update-2/settings.txt", "update-2/update.prx"] {
            #expect(try FileManager.default.attributesOfItem(atPath: folder.appending(path: name).path)[.posixPermissions] as? Int == 0o777, "\(name)")
        }
        let program = try Data(contentsOf: own.appending(path: "update.prx")), info = try Data(contentsOf: folder.appending(path: "info.bin"))
        #expect(String(decoding: program, as: UTF8.self) == "program 2\nfinished\n")
        let settings = try String(contentsOf: own.appending(path: "settings.txt"), encoding: .utf8)
        #expect(settings == "# Settings of update 2\ngpu.anisotropic_override=5\ngpu.xenos.present_sharp=true\ngpu.xenos.ps5_button_icons=false\ntriggers=pedals.5.0.3\n")
        // The page says when the finished update has other switches than it shows, and no longer when they are switched back.
        var shown = try #require(UpdatableGame(project))
        #expect(!shown.updateIsBehind)
        let sent = shown.switches
        shown.switches.smoothsEdges = true
        #expect(shown.updateIsBehind, "At once, before anything is written")
        try output.apply(shown.switches)
        #expect(UpdatableGame(project)?.updateIsBehind == true)
        try output.apply(sent)
        #expect(UpdatableGame(project)?.updateIsBehind == false)
        try output.setSmoothsEdges(true)
        #expect(UpdatableGame(project)?.updateIsBehind == true)
        #expect(info.count == 184 && number(info, at: 44) == 1 && number(info, at: 48) == 2 && Int(number(info, at: 56)) == program.count)
        #expect(info[64..<96] == Data(SHA256.hash(data: program)) && info[104..<136] == Data(SHA256.hash(data: Data(settings.utf8))))
        let maker = number(info, at: 40)
        #expect(maker > 0 && builds.allSatisfy { $0.contains(" 0x\(String(maker, radix: 16)) ") }, "\(builds)")
        let game = Data(SHA256.hash(data: try Data(contentsOf: sandbox.url("game/default.xex")))).prefix(8).map { String(format: "%02X", $0) }.joined()
        #expect(builds.map { $0.split(separator: " ").prefix(3).joined(separator: " ") } == ["1 0x00000000 0x\(game)", "2 0x00000000 0x\(game)"] && builds[1].hasSuffix("update"))
        let text = try String(contentsOf: update.appending(path: "How to use this update.txt"), encoding: .utf8)
        #expect(text.contains("/data/xrecomp360/updates/") && text.contains(output.appID) && !text.contains(NSUserName()))

        #expect(try await makeUpdate(project, kit).isCleanSuccess)
        #expect(try output.lastUpdate == 3 && FileManager.default.contentsOfDirectory(atPath: output.updates.path).count == 1, "The new update takes the place of the old one")
        #expect(UpdatableGame(project)?.updateIsBehind == false, "It has the new switches")
        try output.setSmoothsEdges(false)
        // A new .pkg must win over the update that is still on the console.
        try await makePackage(project, kit)
        #expect(builds.last?.hasPrefix("4 ") == true && output.lastUpdate == nil && output.update == nil)
        #expect(try await makeUpdate(project, kit).isCleanSuccess)
        let after = try Data(contentsOf: folder.appending(path: "info.bin"))
        #expect(number(after, at: 44) == 4 && number(after, at: 48) == 5 && number(after, at: 40) == maker)

        // Turned off again, the switch is off in the next update too.
        try output.apply(.init())
        #expect(try await makeUpdate(project, kit).isCleanSuccess)
        let last = try String(contentsOf: folder.appending(path: "update-6/settings.txt"), encoding: .utf8)
        #expect(last == "# Settings of update 6\ngpu.xenos.ps5_button_icons=true\ntriggers=pedals.5.0.3\n", "Only the switches are off again: \(last)")
    }

    @Test func numbersRiseAlsoInANewProject() async throws {
        let project = try await readyProject(), kit = try kit(), id = PS5Output(project).appID
        try await store.keepNumber(StartProgram.text(1_041), of: StartProgram.key(id))
        #expect(try await store.lastNumber(of: id) == nil, "The number of the package is another one")
        try await makePackage(project, kit)
        #expect(builds.last?.hasPrefix("1042 ") == true)
    }

    @Test func refusesWhatDoesNotFit() async throws {
        var project = try await readyProject()
        let kit = try kit()
        func refused(_ title: String) async {
            await #expect { try await recompiler.requireUpdate(project, sdk: sdk, kit: kit) } throws: { ($0 as? AppError)?.title == title }
        }
        await refused("Needs one full .pkg first")
        try await recompiler.unpackForPS5(project, sdk: sdk) { _ in }
        try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }
        await refused("Needs one full .pkg first")
        try await recompiler.finishPackage(project, sdk: sdk, kit: kit) { _ in }
        try await recompiler.requireUpdate(project, sdk: sdk, kit: kit)
        let own = project.ps5AppID
        project.ps5AppID = "PPSA99777"
        project = try await store.save(project)
        await refused("Needs one full .pkg first")
        project.ps5AppID = own
        project = try await store.save(project)
        // Another release of the game in the same place.
        try sandbox.file("game/default.xex", "XEX2 another release")
        await #expect(throws: AppError.self) { try await recompiler.requireUpdate(project, sdk: sdk, kit: kit) }
        _ = try await store.acceptCurrentSource(project.id)
        await refused("This change needs a new .pkg")
        let count = builds.count
        await #expect(throws: AppError.self) { try await recompiler.buildForPS5(project, sdk: sdk, kit: kit, isUpdate: true) { _ in } }
        #expect(builds.count == count)
    }

    @Test func aFailedUpdateLeavesTheLastOne() async throws {
        let project = try await readyProject(), output = PS5Output(project)
        try await makePackage(project, try kit())
        #expect(try await makeUpdate(project, try kit()).isCleanSuccess)
        let before = try await sandbox.snapshot(output.updates)
        #expect(try await makeUpdate(project, try kit(finish: "echo 'No room'; exit 1")).outcome == .failed)
        #expect(try await sandbox.snapshot(output.updates) == before && output.lastUpdate == 2)
    }

    /// Each of these is a part of the package, so the page says so before anything is built.
    @Test func namesTheChangeThatNeedsAPackage() async throws {
        var project = try await readyProject()
        let kit = try kit(), id = project.id, old = project
        func refusal() -> UpdateRefusal? { UpdatableGame(project)?.refusal }
        #expect(UpdatableGame(project) == nil, "Only finished games are listed")
        try await makePackage(project, kit)
        let listed = try #require(UpdatableGame(project))
        #expect(listed.refusal == nil && listed.id == id && listed.update == nil && listed.switches == .init())

        project.ps5Title = "Another name"
        #expect(refusal() == .name)
        project = old
        let output = PS5Output(project)
        try Data("a picture".utf8).write(to: output.icon)
        #expect(refusal() == .picture)
        try FileManager.default.removeItem(at: output.icon)
        let addOn = GameAddOn(url: try sandbox.file("dlc/one", "add-on"), titleID: "4D5307E7", name: "One", byteCount: 6)
        try output.setAddOns([addOn])
        #expect(refusal() == .addOns)
        await #expect { try await recompiler.requireUpdate(project, sdk: sdk, kit: kit) } throws: { ($0 as? AppError)?.explanation.contains("add-ons") == true }
        try output.setAddOns([])
        #expect(refusal() == nil)

        // The record of v0.6.0 has a version number and nothing for updates.
        try Data(#"{"made": {"number": "01.006.000", "app": "0.6.0"}, "programs": {}}"#.utf8).write(to: output.root.appending(path: "versions.json"))
        #expect(refusal() == .noPackage && UpdatableGame(project)?.made.text == "Made with XRecomp360 v0.6.0 (01.006.000)")
        #expect(UpdateRefusal.noPackage.text.contains("v0.6.1"))
    }

    @Test func anotherImageOrACountOfDiscsNeedsAPackage() async throws {
        let output = PS5Output(try await readyProject()), image = try sandbox.file("a.iso", "12345"), source = GameSource(kind: .discImage, url: image)
        try FileManager.default.createDirectory(at: output.root, withIntermediateDirectories: true)
        try output.setBuilt(StartProgram(number: 3, titleID: "00000000", game: "0000000000000000", maker: 9))
        try output.setPacked(output.contents(source, addOns: []))
        #expect(output.updateRefusal(source) == nil)
        try sandbox.file("a.iso", "123456")
        #expect(output.updateRefusal(source) == .otherDiscs)
        try FileManager.default.removeItem(at: image)
        #expect(output.updateRefusal(source) == nil, "The disk with the game is only not connected")
        try output.setDiscs([GameDisc(url: image, number: 1, count: 2), GameDisc(url: try sandbox.file("b.iso", "1"), number: 2, count: 2)])
        try sandbox.file("a.iso", "12345")
        #expect(output.updateRefusal(source) == .otherDiscs)
    }

    /// The setup writes down whether it got the converter. A package does not ask for it.
    @Test func aMissingConverterOnlyStopsUpdates() async throws {
        let project = try await readyProject(), kit = try kit()
        try sandbox.file("setup.json", "{\"compiler\": \"1\"}")
        #expect(!kit.makesUpdates && kit.isComplete)
        try await makePackage(project, kit)
        await #expect { try await recompiler.requireUpdate(project, sdk: sdk, kit: kit) } throws: { ($0 as? AppError)?.title == "Small updates are not set up" }
        await #expect(throws: AppError.self) { try await recompiler.buildForPS5(project, sdk: sdk, kit: kit, isUpdate: true) { _ in } }
        try sandbox.file("setup.json", "{\"converter\": \"\(PS5SetupCatalog.converterStamp)\"}")
        #expect(kit.makesUpdates)
        #expect(try await makeUpdate(project, kit).isCleanSuccess)
    }

    /// The same bytes as `tools/make_update_info.py`, which the tests of the PS5 side use.
    @Test func writesTheInfoFileOfTheConsole() throws {
        for (name, text) in zip(StartProgram.files, ["a program", "# settings", "names"]) { try sandbox.file("PPSA99423/update-1000/\(name)", text) }
        let folder = sandbox.url("PPSA99423"), tool = LiveSDK.repository.appending(path: "xrecomp360-ps5-runtime/rexglue/tools/make_update_info.py")
        let python = Process()
        python.executableURL = URL(filePath: "/usr/bin/python3")
        python.arguments = [tool.path, folder.path, "PPSA99423", "4D5307E6", "1122334455667788", "BC614E", "5", "1000"]
        try python.run()
        python.waitUntilExit()
        let start = StartProgram(number: 1_000, titleID: "4D5307E6", game: "1122334455667788", maker: 0xBC614E)
        let files = try StartProgram.files.map { name in
            let file = folder.appending(path: "update-1000/\(name)")
            return (size: Int(Recompiler.size(file)), checksum: try Recompiler.checksum(file))
        }
        #expect(try start.info(appID: "PPSA99423", base: 5, files: files) == Data(contentsOf: folder.appending(path: "info.bin")))
        #expect(StartProgram.number(StartProgram.text(1_234_567)) == 1_234_567 && StartProgram.number(StartProgram.text(99_999_999)) == 99_999_999 && StartProgram.number(nil) == 0)
    }

    @Test func theQueueKeepsUpdatesApartFromPackages() throws {
        var queue = PackageQueue()
        let id = UUID(), disc = GameDisc(url: sandbox.url("game.iso"))
        queue.addUpdate(of: id, disc: disc, name: "Game")
        queue.addUpdate(of: id, disc: disc, name: "Game")
        #expect(queue.items.count == 1 && queue.waiting == 1 && queue.hasUpdate(of: id) && queue.chosen == 0)
        queue.add([disc])
        #expect(queue.items.count == 2 && queue.chosen == 1, "The same game can be chosen for a new package")
        let kept = try PackageQueue(kept: queue.kept())
        #expect(kept.items.map(\.update) == [id, nil] && kept.items.map(\.state) == [.held, .chosen])
        let next = queue.startNext(), first = try #require(next)
        queue.finish(first.id, .cancelled)
        #expect(!queue.hasUpdate(of: id))
        queue.retry(first.id)
        #expect(queue.items.last?.update == id && queue.hasUpdate(of: id))
        let old = try PackageQueue(kept: Data(String(decoding: queue.kept(), as: UTF8.self).replacing(#""update":"\#(id.uuidString)""#, with: #""x":1"#).utf8))
        #expect(old.items.allSatisfy { $0.update == nil }, "A queue of an older version")
    }
}
