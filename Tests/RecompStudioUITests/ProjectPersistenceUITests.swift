import AppKit
import XCTest

@MainActor
final class ProjectPersistenceUITests: XCTestCase {
    override func setUp() async throws { prepareGraphics() }

    func testProjectSurvivesRestart() throws {
        continueAfterFailure = false
        let root = FileManager.default.temporaryDirectory.appending(path: "RecompStudioUI-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let app = XCUIApplication()
        app.launchEnvironment["RECOMPSTUDIO_DATA_ROOT"] = root.path
        app.launch()

        app.typeKey("n", modifierFlags: .command)
        let name = app.textFields["editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.click()
        name.typeText("Example Game - Second Edition")
        XCTAssertEqual(app.textFields["editor.rexName"].value as? String, "examplegame")
        app.buttons["editor.save"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "Projects/examplegame/recompstudio.sqlite").path))

        app.terminate()
        app.launch()
        let title = app.staticTexts["dashboard.projectName"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.value as? String, "Example Game - Second Edition")
        app.terminate()
    }
}

/// The scheme turns off Xcode's own screen recording, because it records the whole desktop.
/// The test runner then never connects to the window server, and stops at its first click without this.
@MainActor
func prepareGraphics() { _ = NSApplication.shared }
