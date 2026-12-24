import Foundation
import RecompStudioCore

/// Creates the services once. Views reach them through the view models.
@MainActor
final class AppEnvironment {
    let logger: AppLogger
    let store: any ProjectStoring
    let settings: SettingsModel
    let sdks: SDKManager
    let recompiler: Recompiler
    let analyzer: GameAnalyzer
    let tools: @Sendable () -> ToolFinder

    /// `RECOMPSTUDIO_DATA_ROOT` keeps all app data below one folder, for tests.
    init(testRoot: String? = ProcessInfo.processInfo.environment["RECOMPSTUDIO_DATA_ROOT"]) {
        let support: URL, logs: URL, projects: URL, suite: String?
        if let testRoot, !testRoot.isEmpty {
            let root = URL(filePath: testRoot, directoryHint: .isDirectory)
            support = root.appending(path: "Support")
            logs = root.appending(path: "Logs")
            projects = root.appending(path: "Projects", directoryHint: .isDirectory)
            suite = "com.recompstudio.app.test.\(root.lastPathComponent)"
        } else {
            support = URL.applicationSupportDirectory.appending(path: "RecompStudio")
            logs = URL.libraryDirectory.appending(path: "Logs/RecompStudio")
            projects = URL.homeDirectory.appending(path: "RecompStudio Projects", directoryHint: .isDirectory)
            suite = nil
        }
        let defaults = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        let level = defaults.string(forKey: SettingsModel.Key.logLevel).flatMap(LogLevel.init(rawValue:)) ?? .info
        logger = AppLogger(folder: logs, minimumLevel: level)
        settings = SettingsModel(defaults: defaults, standardProjectsFolder: projects, logger: logger)
        store = ProjectStore(libraryURL: support.appending(path: "library.sqlite"), logger: logger) {
            let stored = (suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard).string(forKey: SettingsModel.Key.projectsFolder)
            return stored.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? projects
        }
        tools = {
            let stored = (suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard).string(forKey: SettingsModel.Key.toolsFolder)
            return ToolFinder(extraFolder: stored.map { URL(filePath: $0, directoryHint: .isDirectory) })
        }
        sdks = SDKManager(libraryURL: support.appending(path: "library.sqlite"), sdkFolder: support.appending(path: "SDKs", directoryHint: .isDirectory), logger: logger, tools: tools)
        recompiler = Recompiler(store: store, logger: logger, tools: tools)
        analyzer = GameAnalyzer(store: store, reader: ExecutableReader(cache: support.appending(path: "Helpers", directoryHint: .isDirectory), logger: logger, tools: tools), logger: logger)
    }
}
