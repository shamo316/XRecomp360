import XCTest

/// Walks through the app with made up files and keeps a screenshot of each step.
@MainActor
final class AcceptanceUITests: XCTestCase {
    private var root: URL!
    private var app: XCUIApplication!

    override func setUp() async throws {
        prepareGraphics()
        continueAfterFailure = false
        root = FileManager.default.temporaryDirectory.appending(path: "RecompStudioUI-\(UUID().uuidString.prefix(8))")
        try write("game/default.xex", Data("XEX2 made up".utf8))
        try write("ext/ext_manifest.toml", Data("""
            [project]
            name = "ext"
            sdk_version = "0.15.0"
            game_root = "../game"
            [entrypoint]
            file_path = "../game/default.xex"
            """.utf8))
        try write("wrong.xex", Data("MZ not an Xbox file".utf8))
        app = XCUIApplication()
        app.launchEnvironment["RECOMPSTUDIO_DATA_ROOT"] = root.path
    }

    override func tearDown() async throws {
        app.terminate()
        try? FileManager.default.removeItem(at: root)
    }

    func testImportWrongFileAndAppearance() throws {
        app.launch()
        XCTAssertTrue(app.buttons["ps5.auto.choose"].waitForExistence(timeout: 10), "The app opens on the one button")
        snap("01-first-page")
        XCTAssertFalse(app.descendants(matching: .any)["sidebar.dashboard"].firstMatch.exists, "Step by Step is closed at first")
        app.buttons["ps5.showSteps"].click()
        XCTAssertTrue(app.buttons["ps5.showAuto"].waitForExistence(timeout: 5))
        app.buttons["ps5.showAuto"].click()
        XCTAssertTrue(app.buttons["ps5.auto.choose"].waitForExistence(timeout: 5))

        app.typeKey("i", modifierFlags: [.command, .shift])
        choose("ext")
        XCTAssertTrue(app.buttons["editor.save"].waitForExistence(timeout: 10))
        snap("02-import")
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["editor.save"].waitForNonExistence(timeout: 10))
        section("dashboard")
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.unchanged"].firstMatch.waitForExistence(timeout: 10))
        snap("03-dashboard-imported")

        try FileManager.default.createDirectory(at: root.appending(path: "Empty Game (USA) (En,Fr)"), withIntermediateDirectories: true)
        app.typeKey("n", modifierFlags: .command)
        choose("Empty Game (USA) (En,Fr)")
        let name = app.textFields["editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(name.value as? String, "Empty Game")
        rename(name, "Second game")
        app.buttons["Choose Executable"].click()
        choose("wrong.xex")
        let message = app.staticTexts.containing(NSPredicate(format: "value CONTAINS 'This is not an Xbox 360 executable'")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertTrue(message.isHittable, "The message must be visible without scrolling")
        snap("04-wrong-file")
        app.buttons["editor.save"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        snap("05-projects")

        section("dashboard")
        XCTAssertTrue(app.buttons["Choose Executable…"].waitForExistence(timeout: 10))
        snap("06-dashboard-warnings")
        section("gameAnalyzer")
        XCTAssertTrue(app.buttons["analyzer.analyze"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["analyzer.analyze"].isEnabled)
        snap("07-gameAnalyzer")
        section("compatibility")
        XCTAssertTrue(app.staticTexts["Unknown"].firstMatch.waitForExistence(timeout: 10))
        snap("08-compatibility")
        section("runtime")
        XCTAssertTrue(app.staticTexts["Not built yet"].waitForExistence(timeout: 5))
        snap("09-runtime")
        section("ps5Builder")
        XCTAssertTrue(app.staticTexts["ps5.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["ps5.title"].value as? String, "No PS5 runtime is chosen")
        XCTAssertFalse(app.buttons["ps5.build"].exists && app.buttons["ps5.build"].isEnabled, "Nothing can be built without the tools")
        XCTAssertEqual(app.staticTexts["ps5.counts"].value as? String, "0 of 18 areas are tested on a console, and 18 are missing.")
        snap("10-ps5Builder")
        section("recompiler")
        XCTAssertTrue(app.staticTexts["No game executable is chosen."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["recompiler.create"].isEnabled)
        snap("11-recompiler")
        section("logs")
        snap("12-logs")
        section("settings")
        app.radioButtons["Dark"].click()
        snap("13-settings-dark")
        section("projects")
        snap("14-projects-dark")
        section("dashboard")
        snap("15-dashboard-dark")
        section("settings")
        app.radioButtons["Light"].click()
        section("dashboard")
        snap("16-dashboard-light")
        section("logs")
        snap("17-logs-light")
        section("projects")
        snap("18-projects-light")
        app.typeKey("n", modifierFlags: .command)
        choose("game")
        XCTAssertTrue(app.buttons["editor.save"].waitForExistence(timeout: 10))
        snap("19-form-light")
    }

    func testSmallestWindow() throws {
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-NSWindow Frame main", "200 200 900 612 0 0 3440 1410 "]
        app.launch()
        XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.windows["main"].frame.width, 900)
        create("Folder game", game: "game")
        snap("40-projects")
        app.typeKey("n", modifierFlags: .command)
        choose("game")
        XCTAssertTrue(app.buttons["editor.save"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["editor.save"].isHittable)
        snap("41-form")
        app.buttons["Cancel"].firstMatch.click()
        for (index, id) in ["dashboard", "logs", "settings", "recompiler", "gameAnalyzer", "compatibility"].enumerated() {
            section(id)
            snap("4\(2 + index)-\(id)")
        }
    }

    /// Uses the buttons that the other tests do not. Copy and Show in Finder are left out,
    /// because they would change the clipboard and open Finder windows of the person running the tests.
    func testButtons() throws {
        try write("pack", Data("LIVE made up package".utf8))
        app.launch()

        create("Package game", game: "pack")
        section("dashboard")
        XCTAssertTrue(app.staticTexts["Package (STFS or SVOD)"].waitForExistence(timeout: 10))
        snap("30-package")
        app.buttons["Edit…"].firstMatch.click()
        let details = app.descendants(matching: .any)["editor.details"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 10), app.debugDescription)
        details.click()
        details.typeText("Edited text")
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.staticTexts["Edited text"].waitForExistence(timeout: 10))

        create("Folder game", game: "game")
        section("dashboard")
        let unchanged = app.descendants(matching: .any)["dashboard.unchanged"].firstMatch
        XCTAssertTrue(unchanged.waitForExistence(timeout: 10))
        try write("game/default.xex", Data("XEX2 a different file".utf8))
        app.buttons["Check Again"].click()
        XCTAssertTrue(app.buttons["Use This File"].waitForExistence(timeout: 10))
        snap("31-changed-file")
        app.buttons["Use This File"].click()
        XCTAssertTrue(unchanged.waitForExistence(timeout: 10))

        section("projects")
        let search = app.searchFields.firstMatch
        search.click()
        search.typeText("Package")
        XCTAssertTrue(app.staticTexts["Folder game"].firstMatch.exists, "The detail pane keeps the selection")
        XCTAssertEqual(app.tables.firstMatch.tableRows.count + app.outlines.element(boundBy: 1).outlineRows.count, 1)
        app.staticTexts["Package game"].firstMatch.click()
        app.buttons["Make Active"].click()
        section("dashboard")
        XCTAssertTrue(app.staticTexts["Edited text"].waitForExistence(timeout: 10))
        section("projects")
        app.buttons["Remove…"].click()
        XCTAssertTrue(app.buttons["Remove from List"].waitForExistence(timeout: 10))
        snap("32-remove")
        app.buttons["Remove from List"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Package game"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "Projects/packagegame/recompstudio.sqlite").path))
        app.buttons["Open Existing Project"].firstMatch.click()
        choose("Projects/packagegame")
        section("dashboard")
        XCTAssertTrue(app.staticTexts["Edited text"].waitForExistence(timeout: 10))

        section("logs")
        let logSearch = app.searchFields.firstMatch
        logSearch.click()
        logSearch.typeText("no such entry")
        XCTAssertTrue(app.staticTexts["No Matching Entries"].waitForExistence(timeout: 10))

        section("settings")
        try FileManager.default.createDirectory(at: root.appending(path: "Other"), withIntermediateDirectories: true)
        app.buttons["Choose Default folder"].click()
        choose("Other")
        XCTAssertTrue(app.staticTexts[root.appending(path: "Other").path].waitForExistence(timeout: 10))
        app.buttons["Use the standard folder: Default folder"].click()
        XCTAssertTrue(app.staticTexts[root.appending(path: "Projects").path].waitForExistence(timeout: 10))
    }

    /// A 12 GB sparse file. The window must answer while the checksum runs, and Cancel must stop it.
    func testLargeFileKeepsTheWindowResponsive() throws {
        let big = root.appending(path: "big/default.xex")
        try write("big/default.xex", Data("XEX2".utf8))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: 12_000_000_000)
        try handle.close()

        app.launch()
        app.typeKey("n", modifierFlags: .command)
        choose("big")
        let name = app.textFields["editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        rename(name, "Large")
        XCTAssertTrue(app.staticTexts[big.path].waitForExistence(timeout: 10))
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.staticTexts["Calculating checksum"].waitForExistence(timeout: 5))
        snap("20-large-file")
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Calculating checksum"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(name.exists, "The form stays open after cancelling")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "Projects/large").path))
    }

    // MARK: Recompiler

    private static let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../..").standardizedFileURL
    private static let sdk = repository.appending(path: "ThirdParty/rexglue-prebuilt-0.15.0/mac-arm64")
    /// Made by tools/uitest.sh, because the test runner itself is sandboxed.
    private static let executables = repository.appending(path: "DerivedData/synthetic")

    /// Downloads the SDK in the app, then takes a made up executable from project files to a Mac program.
    func testDownloadGenerateAndBuild() throws {
        app.launch()
        create("Good game", game: Self.executables.appending(path: "good").path)
        section("recompiler")
        snap("50-no-sdk")
        app.buttons["recompiler.setup"].click()
        XCTAssertTrue(app.buttons["sdk.download"].waitForExistence(timeout: 10))
        snap("51-sdk-setup")
        app.buttons["sdk.download"].click()
        XCTAssertTrue(app.buttons["recompiler.cancel"].waitForExistence(timeout: 10))
        snap("52-sdk-download")
        XCTAssertTrue(element("recompiler.sdk").waitForExistence(timeout: 180), app.debugDescription)
        let tool = root.appending(path: "Support/SDKs/0.15.0-0a5135fa/bin/rexglue")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tool.path))
        XCTAssertLessThan(getxattr(tool.path, "com.apple.quarantine", nil, 0, 0, 0), 0, "The download has a quarantine mark")

        app.buttons["recompiler.create"].click()
        waitForResult("Create project files: Succeeded")
        element("recompiler.generate").click()
        waitForResult("Generate code: Succeeded")
        snap("53-generated")
        element("recompiler.build").click()
        waitForResult("Build: Succeeded", seconds: 120)
        snap("54-built")
        section("dashboard")
        snap("55-dashboard")
    }

    /// The PS5 page from its folders to a checked package, with the real tools and a made up game. Skipped without them.
    func testPS5Package() throws {
        let runtime = Self.repository.appending(path: "recompstudio-ps5-runtime").path, tools = Self.repository.appending(path: "ThirdParty/ps5-check").path
        try XCTSkipUnless(FileManager.default.fileExists(atPath: tools + "/lima/bin/limactl") && FileManager.default.fileExists(atPath: Self.repository.path + "/ThirdParty/pkg-tools"), "The PS5 build tools are not in ThirdParty")
        app.launch()
        create("Made up game", game: Self.executables.appending(path: "good").path)
        section("recompiler")
        addSDK()
        app.buttons["recompiler.create"].click()
        waitForResult("Create project files: Succeeded")
        element("recompiler.generate").click()
        waitForResult("Generate code: Succeeded")

        section("ps5Builder")
        XCTAssertFalse(app.buttons["ps5.build"].isEnabled)
        app.buttons["ps5.chooseTools"].click()
        choose(tools)
        app.buttons["ps5.choose"].click()
        choose(runtime)
        XCTAssertTrue(app.buttons["ps5.build"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertFalse(app.buttons["ps5.package"].isEnabled, "There is nothing to pack yet")
        let id = app.textFields["ps5.appID"]
        id.click()
        id.typeKey("a", modifierFlags: .command)
        id.typeText("PPSA99001")
        app.buttons["Save"].click()
        snap("70-ps5-ready")
        app.buttons["ps5.unpack"].click()
        waitForResult("Unpack game for PS5: Succeeded", id: "ps5.result")
        app.buttons["ps5.build"].click()
        Thread.sleep(forTimeInterval: 20)
        snap("71-ps5-building")
        waitForResult("Build PS5 program: Succeeded", id: "ps5.result", seconds: 900)
        snap("72-ps5-built")
        app.buttons["ps5.package"].click()
        waitForResult("Make .pkg: Succeeded", id: "ps5.result", seconds: 300)
        XCTAssertTrue(app.staticTexts["[Made up game]-[X360]-[PPSA99001].pkg"].waitForExistence(timeout: 10), app.debugDescription)
        snap("73-ps5-package")
        section("recompiler")
        app.radioButtons["History"].firstMatch.click()
        snap("74-ps5-history")
    }

    /// One button, and the tools are found next to the app. The call into nothing in this file cannot be repaired.
    func testAutomaticPackageSaysWhyItStops() throws {
        app.launch()
        create("Made up game", game: Self.executables.appending(path: "good").path)
        section("recompiler")
        addSDK()
        section("makePackage")
        app.buttons["ps5.auto.choose"].click()
        choose(Self.executables.appending(path: "bad").path)
        let start = app.buttons["queue.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertTrue(app.buttons["ps5.auto.choose"].wait(for: \.isEnabled, toEqual: true, timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(start.isEnabled, "The game waits for Start")
        snap("74-chosen")
        start.click()
        let reason = app.staticTexts.containing(NSPredicate(format: "value CONTAINS 'The code calls places that hold no code'")).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 120), app.debugDescription)
        snap("75-ps5-automatic-stopped")
    }

    /// A project of one disc has the same question as a new choice of games, and nothing is made before the answer.
    func testAsksForAMissingDisc() throws {
        app.launch()
        create("Two discs", game: Self.executables.appending(path: "disc1").path)
        section("recompiler")
        addSDK()
        section("makePackage")
        let question = app.staticTexts["This game has 2 discs, and disc 2 is missing"]
        app.buttons["ps5.auto.active"].click()
        XCTAssertTrue(question.waitForExistence(timeout: 60), app.debugDescription)
        snap("76-missing-disc")
        app.buttons["Leave This Game Out"].click()
        XCTAssertTrue(app.staticTexts["Cancelled. The next run goes on with what is there."].waitForExistence(timeout: 10), app.debugDescription)

        app.buttons["ps5.auto.choose"].click()
        choose(Self.executables.appending(path: "disc1").path)
        XCTAssertTrue(question.waitForExistence(timeout: 60), app.debugDescription)
        app.buttons["Choose Disc 2…"].click()
        choose(Self.executables.appending(path: "disc2").path)
        let start = app.buttons["queue.start"]
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 20), app.debugDescription)
        XCTAssertFalse(question.exists)
        start.click()
        XCTAssertTrue(app.buttons["ps5.auto.active"].wait(for: \.isEnabled, toEqual: false, timeout: 20), "The game starts")
        snap("77-both-discs")
    }

    func testBadExecutableShowsItsProblem() throws {
        app.launch()
        create("Bad game", game: Self.executables.appending(path: "bad").path)
        section("recompiler")
        addSDK()
        app.buttons["recompiler.create"].click()
        waitForResult("Create project files: Succeeded")
        element("recompiler.generate").click()
        waitForResult("Generate code: Failed")
        XCTAssertTrue(app.staticTexts["0x82001600, called from 0x82001000"].waitForExistence(timeout: 5), app.debugDescription)
        snap("56-problem")
        section("dashboard")
        snap("57-dashboard-failed")
    }

    /// From a made up executable to a named hook, a recorded test, and the pages that show them.
    func testAnalyzerAndCompatibility() throws {
        app.launch()
        create("Analyzed game", game: Self.executables.appending(path: "good").path)
        section("recompiler")
        addSDK()
        app.buttons["recompiler.create"].click()
        waitForResult("Create project files: Succeeded")
        section("gameAnalyzer")
        XCTAssertTrue(app.staticTexts["4D5307E6"].waitForExistence(timeout: 90), app.debugDescription)
        snap("70-overview")
        section("recompiler")
        element("recompiler.generate").click()
        waitForResult("Generate code: Succeeded")
        element("recompiler.build").click()
        waitForResult("Build: Succeeded", seconds: 120)

        section("gameAnalyzer")
        pane("Functions")
        let shown = app.staticTexts["analyzer.shown"]
        wait(for: shown, "3 of 3 functions")
        app.textFields["analyzer.search"].click()
        app.textFields["analyzer.search"].typeText("82001014")
        wait(for: shown, "1 of 3 functions")
        app.tables["analyzer.functions"].staticTexts["sub_82001014"].click()
        XCTAssertTrue(app.staticTexts["function.name"].waitForExistence(timeout: 5))
        snap("71-functions")

        app.buttons["Record Test…"].firstMatch.click()
        let method = element("test.method")
        XCTAssertTrue(method.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sheet.action"].isEnabled, "A test needs a method")
        method.click()
        method.typeText("Looked at the output")
        snap("72-test")
        app.buttons["sheet.action"].click()
        XCTAssertTrue(app.staticTexts["Looked at the output"].waitForExistence(timeout: 10))

        app.buttons["function.hook"].click()
        let name = element("hook.name")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Helper")
        snap("73-hook")
        app.buttons["sheet.action"].click()
        XCTAssertTrue(app.buttons["sheet.action"].waitForNonExistence(timeout: 10), app.debugDescription)
        section("recompiler")
        element("recompiler.generate").click()
        waitForResult("Generate code: Succeeded")
        element("recompiler.build").click()
        waitForResult("Build: Succeeded", seconds: 120)
        section("gameAnalyzer")
        pane("Functions")
        XCTAssertTrue(app.tables["analyzer.functions"].staticTexts["Helper"].waitForExistence(timeout: 10), app.debugDescription)
        snap("74-hooked")
        for (index, title) in ["Imports", "Hints", "Releases"].enumerated() {
            pane(title)
            snap("7\(5 + index)-pane")
        }
        section("compatibility")
        element("compatibility.kernel").click()
        XCTAssertTrue(app.staticTexts["DbgPrint"].firstMatch.waitForExistence(timeout: 10))
        app.staticTexts["DbgPrint"].firstMatch.click()
        snap("78-compatibility")
        section("dashboard")
        app.scrollViews.element(boundBy: app.scrollViews.count - 1).scroll(byDeltaX: 0, deltaY: -400)
        snap("79-dashboard-scrolled")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "(label CONTAINS 'Functions discovered' AND label CONTAINS '3') OR (value CONTAINS 'Functions discovered' AND value CONTAINS '3')")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        snap("79-dashboard")
    }

    private func pane(_ title: String) { app.radioButtons[title].firstMatch.click() }

    private func wait(for element: XCUIElement, _ value: String, seconds: TimeInterval = 15) {
        let done = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: seconds), .completed, "Expected “\(value)”, found “\(element.exists ? element.value ?? "" : "nothing")”")
    }

    /// Needs a disc image or package of the person running the tests: set `TEST_RUNNER_REAL_IMAGE` to its path.
    /// The project goes to a temporary folder. The game is not started.
    func testRealImage() throws {
        let image = ProcessInfo.processInfo.environment["REAL_IMAGE"] ?? ""
        try XCTSkipIf(image.isEmpty, "REAL_IMAGE is not set")
        app.launch()
        create("Real image", game: image)
        section("recompiler")
        addSDK()
        app.buttons["recompiler.create"].click()
        waitForResult("Create project files: Succeeded")
        element("recompiler.generate").click()
        waitForResult("Generate code: Succeeded", seconds: 300)
        snap("60-real-generated")
        section("gameAnalyzer")
        XCTAssertTrue(app.staticTexts["analyzer.functionCount"].waitForExistence(timeout: 60), app.debugDescription)
        snap("80-real-overview")
        pane("Functions")
        XCTAssertTrue(app.textFields["analyzer.search"].waitForExistence(timeout: 10))
        snap("81-real-functions")
        app.tables["analyzer.functions"].scroll(byDeltaX: 0, deltaY: -40_000)
        app.textFields["analyzer.search"].click()
        app.textFields["analyzer.search"].typeText("8200")
        snap("82-real-search")
        for (index, title) in ["Imports", "Hints"].enumerated() {
            pane(title)
            snap("8\(3 + index)-real-pane")
        }
        section("compatibility")
        snap("85-real-compatibility")
        section("recompiler")

        element("recompiler.build").click()
        let cancel = app.buttons["recompiler.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 20))
        // The build runs codegen again first. After this time it compiles.
        Thread.sleep(forTimeInterval: 18)
        snap("61-real-building")
        cancel.click()
        waitForResult("Build: Cancelled", seconds: 30)
        snap("62-real-cancelled")

        element("recompiler.build").click()
        waitForResult("Build: Succeeded", seconds: 900)
        snap("63-real-built")
        section("dashboard")
        snap("64-real-dashboard")

        section("recompiler")
        app.popUpButtons["More ways to build"].firstMatch.exists ? app.popUpButtons["More ways to build"].firstMatch.click() : app.menuButtons["More ways to build"].firstMatch.click()
        app.menuItems["Clean and Build"].click()
        XCTAssertTrue(cancel.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 18)
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Stop and Quit"]
        XCTAssertTrue(quit.waitForExistence(timeout: 10))
        snap("65-real-quit")
        quit.click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 30))
        app.launch()
        section("recompiler")
        waitForResult("Build: Cancelled")
        snap("66-real-after-quit")
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func addSDK() {
        app.buttons["recompiler.setup"].click()
        XCTAssertTrue(app.buttons["sdk.choose"].waitForExistence(timeout: 10))
        app.buttons["sdk.choose"].click()
        choose(Self.sdk.path)
        XCTAssertTrue(element("recompiler.sdk").waitForExistence(timeout: 30), app.debugDescription)
    }

    private func waitForResult(_ text: String, id: String = "recompiler.result", seconds: TimeInterval = 60) {
        let result = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND (label == %@ OR value == %@)", id, text, text)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: seconds), "Expected “\(text)”.\n\(app.debugDescription)")
    }

    private func write(_ path: String, _ data: Data) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func create(_ title: String, game: String) {
        app.typeKey("n", modifierFlags: .command)
        choose(game)
        let name = app.textFields["editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        rename(name, title)
        app.buttons["editor.save"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
    }

    /// Writes over the name that came from the game.
    private func rename(_ field: XCUIElement, _ name: String) {
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(name)
    }

    /// Step by Step is closed until one of its pages is wanted.
    private func section(_ id: String) {
        let row = app.descendants(matching: .any)["sidebar.\(id)"].firstMatch
        if !row.exists { app.descendants(matching: .any)["sidebar.steps"].firstMatch.click() }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.descendants(matching: .any)["sidebar.\(id)"].firstMatch.click()
    }

    /// Enters a path in the open panel with Go to Folder.
    private func choose(_ path: String) {
        let panel = app.windows["open-panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        app.typeKey("g", modifierFlags: [.command, .shift])
        let field = app.textFields["PathTextField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        field.typeKey("a", modifierFlags: .command)
        field.typeText((path.hasPrefix("/") ? path : root.appending(path: path).path) + "\r")
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        panel.buttons["OKButton"].click()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 10))
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 0.5)
        let attachment = XCTAttachment(screenshot: app.windows["main"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
