import CoreGraphics
import Foundation
import ImageIO
import os
import Testing
@testable import XRecomp360Core

/// The steps with small scripts in place of the PS5 tools. `realTools` at the end uses the real ones.
@Suite struct PS5BuilderTests {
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

    /// The stand-in for Linux is off until `start.sh` runs, and each start and stop is written down.
    private func kit(build: String? = nil) throws -> PS5Kit {
        try script("tools/start.sh", "echo \"start $1\" >> \"$(dirname \"$0\")/calls\"")
        try script("tools/vm.sh", "exit 0")
        try script("tools/lima/bin/limactl", "echo Stopped")
        try script("backend/rexglue/build-game.sh", build ?? """
            echo "[1/2] Building CXX object a.o"
            A="$1/ps5/$3"; mkdir -p "$A/sce_sys"; echo program > "$A/eboot.bin"
            printf '{"titleId": "%s", "localizedParameters": {"defaultLanguage": "en-US", "en-US": {"titleName": "x"}}}' "$3" > "$A/sce_sys/param.json"
            """)
        try script("backend/make-pkg.sh", "echo '=== Checks'; mkdir -p \"$2\"; echo pkg > \"$2/UP9000-$(basename \"$1\")_00-A.pkg\"")
        return PS5Kit(backend: sandbox.url("backend"), toolchain: sandbox.url("tools"))
    }

    private func calls() -> [String] { ((try? String(contentsOf: sandbox.url("tools/calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    private func readyProject() async throws -> Project {
        let project = try await store.create(sandbox.draft("It's a “Game” & more", game: sandbox.game()))
        for name in ["generated/default/sources.cmake", "example_manifest.toml"] {
            let file = project.rexFolder.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("[project]\nname = \"example\"\n".utf8).write(to: file)
        }
        try await store.saveRun(ToolRun(kind: .codegen, command: "c", folder: project.rexFolder, endedAt: Timestamp.now(), exitCode: 0, outcome: .succeeded), diagnostics: [], for: project.id)
        return project
    }

    /// The build takes only the changes that carry the version of the app's ReXGlue. A repair that was made for the version before would be left out without a word.
    @Test func everyPatchIsForTheReXGlueOfTheApp() throws {
        let folder = LiveSDK.repository.appending(path: "xrecomp360-ps5-runtime/rexglue"), version = SDKCatalog.current.version
        let patches = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".patch") && !$0.hasPrefix("rexglue-0.15.0") }
        #expect(patches.contains("rexglue-\(version).patch"))
        #expect(patches.filter { !$0.hasPrefix("rexglue-\(version).") } == [])
        let own = try FileManager.default.contentsOfDirectory(atPath: AppData.folder.appending(path: "sdk-patches").path)
        #expect(own == ["\(version)-mac.patch"])
        for script in ["build.sh", "build-game.sh", "build-on-mac.sh"] {
            #expect(try String(contentsOf: folder.appending(path: script), encoding: .utf8).contains("REXGLUE_VERSION:-\(version)}"), "\(script)")
        }
    }

    @Test func goesFromGameToPackage() async throws {
        var project = try await readyProject()
        try sandbox.file("game/$SystemUpdate/update.bin", "x")
        let before = try await sandbox.snapshot(sandbox.url("game")), kit = try kit()
        let unpacked = try await recompiler.unpackForPS5(project, sdk: sdk) { _ in }
        #expect(unpacked.isCleanSuccess, "\(unpacked)")
        let output = PS5Output(project)
        #expect(output.hasGame && !output.hasProgram)
        #expect(FileManager.default.fileExists(atPath: output.game.appending(path: "data/level.bin").path))
        #expect(!FileManager.default.fileExists(atPath: output.game.appending(path: "$SystemUpdate").path))
        #expect(try await sandbox.snapshot(sandbox.url("game")) == before, "The original files must stay as they are")

        await #expect(throws: AppError.self) { try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in } }
        let built = try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(built.isCleanSuccess, "\(built)")
        #expect(calls() == ["start ", "start stop"], "Linux was off before, so it is off again")
        #expect(output.hasGame && output.hasProgram, "A build keeps the game's files")

        // As after a crash in the middle of an earlier step.
        for name in [".game-unfinished", ".disc2-unfinished", ".program-unfinished"] { try sandbox.file(output.app.path.replacingOccurrences(of: sandbox.root.path + "/", with: "") + "/\(name)/half.bin", "x") }
        project.ps5Title = "New / Name"
        project = try await store.save(project)
        #expect(project.ps5Title == "New / Name")
        let packed = try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(try !FileManager.default.contentsOfDirectory(atPath: output.app.path).contains { $0.hasSuffix("-unfinished") }, "Nothing half finished goes into a package")
        #expect(packed.isCleanSuccess && packed.summary?.contains("not on a console") == true, "\(packed)")
        let renamed = PS5Output(project)
        #expect(renamed.package?.lastPathComponent == "[New - Name]-[X360]-[\(output.appID)].pkg")
        #expect(output.package == renamed.package, "A package from before a new name is still found")
        #expect(packed.summary?.hasPrefix(renamed.packageName) == true)
        #expect(try String(contentsOf: output.app.appending(path: "sce_sys/param.json"), encoding: .utf8).contains("\"New / Name\""))
        let settings = output.app.appending(path: "settings.txt")
        #expect(!output.holdsAt30 && !FileManager.default.fileExists(atPath: settings.path))
        #expect(try await store.runs(for: project.id, limit: 3).map(\.kind) == [.ps5Package, .ps5Build, .ps5Files])
        try output.set("runtime.protect_zero", "false")
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(try String(contentsOf: settings, encoding: .utf8) == "runtime.protect_zero=false\n")
        try FileManager.default.removeItem(at: output.settings)
        for on in [true, false] {
            try output.setHoldsAt30(on)
            try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
            #expect(output.holdsAt30 == on && FileManager.default.fileExists(atPath: settings.path) == on)
        }
        #expect(output.showsPS5Buttons, "PS5 buttons are on unless somebody turns them off")
        for on in [false, true] {
            try output.setShowsPS5Buttons(on)
            try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
            #expect(output.showsPS5Buttons == on && !output.holdsAt30)
            #expect(try String(contentsOf: settings, encoding: .utf8).contains("gpu.xenos.ps5_button_icons=\(on)\n"))
        }
        let linesBefore = try String(contentsOf: output.settings, encoding: .utf8)
        // Older versions wrote the picture's switches here. The app does not write them, and leaves what it finds: the game starts from it.
        for name in ["present_sharp", "anisotropic", "swap_post_effect"] { #expect(!linesBefore.contains(name), "They are only set in the game") }
        let picture = ["gpu.anisotropic_override=5", "gpu.xenos.present_sharp=true", "gpu.xenos.swap_post_effect=fxaa"]
        try Data((linesBefore + picture.map { $0 + "\n" }.joined()).utf8).write(to: output.settings)
        try output.apply(.init(holdsAt30: !output.holdsAt30))
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        for file in [settings, output.settings] { #expect(Set(try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")).isSuperset(of: picture)) }
        try Data(linesBefore.utf8).write(to: output.settings)
        // A test version wrote the triggers of the DualSense here. The app never writes them, and leaves what it finds.
        #expect(!linesBefore.contains("triggers"), "They are only set in the game")
        for line in ["triggers=pedals.2.1.3", "triggers=gun.2.4.3", "triggers=off"] {
            try Data((linesBefore + line + "\n").utf8).write(to: output.settings)
            try output.apply(.init(holdsAt30: !output.holdsAt30))
            try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
            #expect(try String(contentsOf: settings, encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("triggers") }.map(String.init) == [line])
        }
    }

    /// The number of the last package, as it stands in the app folder that was packed.
    private func number(_ output: PS5Output) throws -> String? {
        try (JSONSerialization.jsonObject(with: Data(contentsOf: output.app.appending(path: "sce_sys/param.json"))) as? [String: Any])?["contentVersion"] as? String
    }

    @Test func everyPackageHasAHigherNumber() async throws {
        let project = try await readyProject(), output = PS5Output(project)
        var kit = try kit()
        kit.appVersion = "0.6.1"
        #expect(kit.environment(ToolFinder())["APP_VERSION"] == "0.6.1", "game.log gets the same version")
        #expect(output.made == nil, "Nothing was made yet")
        try await recompiler.unpackForPS5(project, sdk: sdk) { _ in }
        try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(output.made == nil, "A program alone is no package")
        for number in ["01.006.100", "01.006.101"] {
            #expect(try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }.isCleanSuccess)
            #expect(try self.number(output) == number)
            #expect(output.made == GameVersion(number: number, app: "0.6.1"))
        }
        #expect(try await store.list().first?.made?.number == "01.006.101")

        // A package that is not finished does not count, and the next one gets its number.
        let script = try String(contentsOf: sandbox.url("backend/make-pkg.sh"), encoding: .utf8)
        try self.script("backend/make-pkg.sh", "exit 1")
        #expect(try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }.outcome == .failed)
        #expect(output.made?.number == "01.006.101")
        try Data(script.utf8).write(to: sandbox.url("backend/make-pkg.sh"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sandbox.url("backend/make-pkg.sh").path)

        // The step alone packs the program of the earlier version, so it is still that version.
        kit.appVersion = "0.6.2"
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(output.made == GameVersion(number: "01.006.102", app: "0.6.1"))
        try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(output.made == GameVersion(number: "01.006.200", app: "0.6.2"))

        // The console may still have the game when its project and everything in it is gone.
        let package = try #require(output.package)
        try FileManager.default.removeItem(at: output.root.appending(path: "versions.json"))
        #expect(output.made == .uncounted, "A package without a record is from an earlier version")
        try FileManager.default.removeItem(at: package)
        #expect(output.made == nil)
        try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(try number(output) == "01.006.201", "The library still knows the number")
    }

    /// The Windows app is checked against the same table.
    @Test func theNumbersAreThoseOfTheSharedTable() throws {
        let file = LiveSDK.repository.appending(path: "Tests/game-versions.json")
        let table = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let numbers = try #require(table["numbers"] as? [[Any]]), texts = try #require(table["texts"] as? [[Any]])
        #expect(numbers.count > 20 && texts.count > 5)
        for row in numbers {
            #expect(GameVersion.next(app: row[0] as? String, after: row[1] as? String).number == row[2] as? String, "\(row)")
        }
        for row in texts {
            let made = GameVersion(number: try #require(row[1] as? String), app: row[0] as? String)
            let running = try #require(row[2] as? String)
            #expect(made.text == row[3] as? String && made.hint(running: running) == row[4] as? String, "\(row)")
        }
        var last: String?
        for app in Array(repeating: "0.6.1", count: 250) + ["0.6.0", "unknown", "0.6.2", "0.6.9"] + Array(repeating: "0.6.10", count: 150) + ["0.7.0", "1.0.0"] {
            let number = GameVersion.next(app: app, after: last).number
            #expect(number.count == 10 && number > last ?? "", "Numbers of one length sort as text")
            last = number
        }
    }

    @Test func theLastStepUnpacksTheGameAgainAndCleansUp() async throws {
        let project = try await readyProject(), kit = try kit(), output = PS5Output(project)
        await #expect(throws: AppError.self, "There is no program yet") { try await recompiler.finishPackage(project, sdk: sdk, kit: kit) { _ in } }
        try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }
        for _ in 1...2 {
            #expect(!output.hasGame)
            #expect(try await recompiler.finishPackage(project, sdk: sdk, kit: kit) { _ in }.isCleanSuccess)
            #expect(!output.hasGame && output.hasProgram && output.package != nil)
        }
        #expect(try await store.runs(for: project.id, limit: 9).map(\.kind) == [.ps5Package, .ps5Files, .ps5Package, .ps5Files, .ps5Build, .codegen])
        try script("backend/make-pkg.sh", "echo 'The disk is full'; exit 1")
        #expect(try await recompiler.finishPackage(project, sdk: sdk, kit: kit) { _ in }.outcome == .failed)
        #expect(output.hasGame, "A failure removes nothing")
    }

    @Test func namesPackagesAfterTheGame() throws {
        #expect(PS5Output.fileName("Tom Clancy's Splinter Cell: Blacklist") == "Tom Clancy's Splinter Cell - Blacklist")
        #expect(PS5Output.fileName("Tom Clancy's Splinter Cell - Blacklist") == "Tom Clancy's Splinter Cell - Blacklist")
        #expect(PS5Output.fileName(" A/B\\C|D:E \n\"F\"* <G>? [H] ") == "A-B-C-D-E F G (H)")
        #expect(PS5Output.fileName("Poke\u{301}mon $HOME `x`") == "Pok\u{e9}mon $HOME `x`")
        #expect(PS5Output.fileName(" ?* ") == "Game")
        let long = PS5Output.fileName(String(repeating: "\u{e9}", count: 300))
        #expect(long.utf8.count == 150 && long.allSatisfy { $0 == "\u{e9}" })
    }

    @Test func aNewPackageReplacesTheOlderOne() async throws {
        var project = try await store.create(sandbox.draft("Game", game: sandbox.game()))
        let id = PS5Output(project).appID, folder = PS5Output(project).packages, made = "UP9000-\(id)_00-RECOMPFORGE00002-A0100-V0100.pkg"
        func put(_ name: String, _ text: String) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appending(path: name))
        }
        func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
        #expect(try PS5Output(project).namePackage() == nil)
        let others = ["UP9000-PPSA99999_00-A.pkg", "[Game]-[X360]-[PPSA99999].pkg", "notes.txt"]
        for name in others { try put(name, "other") }
        #expect(PS5Output(project).package == nil, "Packages of another app id are not this game's")
        try put(made, "one")
        #expect(PS5Output(project).package?.lastPathComponent == made, "Packages of earlier versions are still found")
        // The Mac's disk sees no difference between "Game" and "GAME".
        for (title, text) in [("Game", "two"), ("Game", "three"), ("GAME", "four"), ("It's: a “Game” & more", "five")] {
            project.ps5Title = title
            try put(made, text)
            let named = try #require(try PS5Output(project).namePackage())
            #expect(try String(contentsOf: named, encoding: .utf8) == text)
            #expect(try names() == (others + [PS5Output(project).packageName]).sorted())
            #expect(PS5Output(project).package?.lastPathComponent == named.lastPathComponent)
        }
    }

    @Test func failedBuildSaysWhyAndStopsLinux() async throws {
        let project = try await readyProject()
        let run = try await recompiler.buildForPS5(project, sdk: sdk, kit: kit(build: "echo 'The disk of Linux is full'; exit 1")) { _ in }
        #expect(run.outcome == .failed)
        #expect(try await store.diagnostics(run: run.id, project: project.id).map(\.message) == ["The disk of Linux is full"])
        #expect(calls().last == "start stop")
    }

    @Test func cancelledBuildStopsLinux() async throws {
        let project = try await readyProject(), kit = try kit(build: "echo ready; sleep 60")
        let started = OSAllocatedUnfairLock(initialState: false)
        let task = Task { try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { if case .line(let line) = $0, line.text == "ready" { started.withLock { $0 = true } } } }
        while !started.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(20)) }
        task.cancel()
        #expect(try await task.value.outcome == .cancelled)
        #expect(calls().last == "start stop")
    }

    @Test func refusesWhatThePS5ProgramCannotStart() async throws {
        try sandbox.file("other/main.xex", "XEX2")
        var draft = sandbox.draft(game: sandbox.url("other"))
        draft.entrypointPath = "main.xex"
        let project = try await store.create(draft)
        await #expect(throws: AppError.self) { try await recompiler.unpackForPS5(project, sdk: sdk) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: PS5Output(project).root.path))
    }

    @Test func eachProjectHasItsOwnID() {
        let ids = (0..<200).map { _ in PS5Output.standardAppID(UUID()) }
        #expect(ids.allSatisfy { PS5Output.isAppID($0) && $0 >= "PPSA90000" && $0 < "PPSA99000" })
        #expect(Set(ids).count > 180)
        let id = UUID()
        #expect(PS5Output.standardAppID(id) == PS5Output.standardAppID(id))
        #expect(!PS5Output.isAppID("PPSA1234") && !PS5Output.isAppID("CUSA12345") && !PS5Output.isAppID("PPSA12345\n"))
    }

    @Test func makesASquareIcon() async throws {
        let project = try await store.create(sandbox.draft())
        let output = PS5Output(project)
        let context = try #require(CGContext(data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let writer = try #require(CGImageDestinationCreateWithURL(sandbox.url("wide.png") as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(writer))
        try output.setIcon(from: sandbox.url("wide.png"))
        let source = try #require(CGImageSourceCreateWithURL(output.icon as CFURL, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 512 && image.height == 512)
        #expect(throws: AppError.self) { try output.setIcon(from: sandbox.file("text.png", "no picture")) }
    }

    private func picture(_ width: Int, _ height: Int, red: CGFloat) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: red, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(GameTile.png(context))
    }

    /// The colour of one pixel, counted from the top left.
    private func pixel(_ data: Data, _ x: Int, _ y: Int) throws -> [UInt8] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 512 && image.height == 512)
        let context = try #require(GameTile.canvas())
        context.draw(image, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self), start = y * context.bytesPerRow + x * 4
        return (0..<3).map { bytes[start + $0] }
    }

    @Test func drawsTheGameForTheLibrary() throws {
        let wide = GameCard(title: "x", icon: try picture(64, 64, red: 0.5), picture: try picture(420, 320, red: 1))
        let large = try #require(GameTile.draw("Example - Part Two", wide, named: true))
        #expect(try pixel(large, 256, 40)[0] > 240, "The large picture fills the tile")
        let small = try #require(GameTile.draw("Example - Part Two", GameCard(icon: try picture(64, 64, red: 1)), named: true))
        #expect(try pixel(small, 256, 150)[0] > 240 && pixel(small, 20, 150)[0] < 120, "The small picture is in the middle, on a dark ground")
        let name = try #require(GameTile.draw("Example", nil, named: true)), other = try #require(GameTile.draw("Another", GameCard(icon: Data("no picture".utf8)), named: true))
        #expect(name != other, "The name is on the tile")
        #expect(try pixel(large, 5, 505)[0] < 60 && pixel(#require(GameTile.draw("Example", wide, named: false)), 5, 505)[0] > 240, "Without the name nothing darkens the picture")
        let plain = try #require(GameTile.draw("Example", GameCard(icon: try picture(64, 64, red: 1)), named: false))
        #expect(try plain == GameTile.draw("Another", GameCard(icon: picture(64, 64, red: 1)), named: false) && pixel(plain, 256, 256)[0] > 240 && pixel(plain, 5, 5)[0] > 240, "The small picture fills the tile")
        #expect(GameTile.draw("Example", nil, named: false) == name, "A game without a picture keeps its name")
        for title in ["", "I", String(repeating: "Long name of a game ", count: 20), String(repeating: "W", count: 90)] { #expect(GameTile.draw(title, nil, named: true) != nil) }
    }

    @Test func theGameIsOnTheTileUnlessAnIconWasChosen() async throws {
        let project = try await readyProject(), kit = try kit(), output = PS5Output(project)
        try await recompiler.unpackForPS5(project, sdk: sdk) { _ in }
        try await recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in }
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        let shown = output.app.appending(path: "sce_sys/icon0.png")
        #expect(try Data(contentsOf: shown) == GameTile.draw(output.title, nil, named: false))
        // The choice is kept, and is no difference between an update and the page.
        #expect(!output.namesPicture && !output.switches.namesPicture)
        try output.apply(.init(namesPicture: true))
        #expect(PS5Output(project).switches.namesPicture && output.settingValues.isEmpty && output.made != nil)
        try output.setIcon(from: sandbox.file("own.png", picture(100, 100, red: 1)))
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(try Data(contentsOf: shown) == Data(contentsOf: output.icon))
        try output.removeIcon()
        try await recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in }
        #expect(try Data(contentsOf: shown) == GameTile.draw(output.title, nil, named: false))
    }

    /// What the games of the person running the tests have. LIVE_CARDS is a folder with disc images or unpacked games, and LIVE_TILES a folder for the pictures.
    @Test(.enabled(if: LiveSDK.isPresent && ProcessInfo.processInfo.environment["LIVE_CARDS"] != nil)) func readsRealCards() async throws {
        let environment = ProcessInfo.processInfo.environment, folder = URL(filePath: try #require(environment["LIVE_CARDS"])), tiles = URL(filePath: try #require(environment["LIVE_TILES"]))
        let reader = ExecutableReader(cache: LiveSDK.helpers, logger: AppLogger(folder: sandbox.url("logs")), tools: { ToolFinder() })
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
            guard let source = try? GameSourceDetector.detect(folder.appending(path: name)), source.kind != .folder || PS5Output.executable(in: source.url) != nil else { continue }
            let card = try await reader.card("default.xex", in: source, sdk: LiveSDK.sdk), title = ProjectNaming.name(of: source, title: card.title)
            print("CARD \(name): “\(card.title ?? "")”, project “\(title)”, icon \(card.icon?.count ?? 0), picture \(card.picture?.count ?? 0)")
            #expect(card.icon != nil && card.title != nil)
            try #require(GameTile.draw(title, card, named: true)).write(to: tiles.appending(path: "\(name).png"))
        }
    }

    /// The whole way with the real tools and a game of your own. PS5_LIVE_GAME is a disc image, package or folder, PS5_LIVE_OUT an empty or
    /// new folder, and PS5_LIVE_HINTS a list such as 0x82000000,0x82000100:0x40.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PS5_LIVE_GAME"] != nil)) func realTools() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(filePath: try #require(environment["PS5_LIVE_OUT"]), directoryHint: .isDirectory)
        let store = ProjectStore(libraryURL: folder.appending(path: "library.sqlite"), logger: AppLogger(folder: folder.appending(path: "applogs")), projectsFolder: { folder })
        let recompiler = Recompiler(store: store, logger: AppLogger(folder: folder.appending(path: "applogs")), tools: { ToolFinder() })
        var draft = ProjectDraft(folder: folder.appending(path: "project"))
        draft.displayName = environment["PS5_LIVE_NAME"] ?? "Live test"
        draft.rexName = "livetest"
        draft.gameSource = try GameSourceDetector.detect(URL(filePath: try #require(environment["PS5_LIVE_GAME"])))
        draft.entrypointPath = "default.xex"
        let project = try await store.create(draft)
        let kit = PS5Kit(backend: LiveSDK.repository.appending(path: "xrecomp360-ps5-runtime"), toolchain: LiveSDK.repository.appending(path: "ThirdParty/ps5-check"))
        func check(_ run: ToolRun) async throws {
            print("LIVE \(run.kind.rawValue) \(run.outcomeTitle) \(Int(run.duration ?? 0)) s. \(run.summary ?? "")")
            let problems = try await store.diagnostics(run: run.id, project: project.id)
            try #require(run.isCleanSuccess, "\(problems)")
        }
        try await check(recompiler.createProject(project, sdk: sdk) { _ in })
        let module = try #require(try await store.releases(for: project.id).first?.modules.first)
        let hints = try (environment["PS5_LIVE_HINTS"] ?? "").split(separator: ",").map { hint in
            let parts = hint.split(separator: ":").map(String.init)
            return FunctionHint(address: try #require(UInt32(hexAddress: parts[0])), size: parts.count > 1 ? Int(parts[1].dropFirst(2), radix: 16) : nil, reason: "Test")
        }
        try await store.saveHints(hints, module: module.id, for: project.id)
        try await check(recompiler.generate(project, sdk: sdk) { _ in })
        try await check(recompiler.unpackForPS5(project, sdk: sdk) { _ in })
        try await check(recompiler.buildForPS5(project, sdk: sdk, kit: kit) { _ in })
        try await check(recompiler.packageForPS5(project, sdk: sdk, kit: kit) { _ in })
    }
}
