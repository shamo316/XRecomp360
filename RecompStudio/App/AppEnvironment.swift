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
    let ps5Installer: PS5Installer
    let macTools: MacBuildTools
    /// The output of the last setup of the PS5 tools.
    let setupLog: URL
    /// The games that are not made yet, for the next time the app is open.
    let queueFile: URL

    /// `RECOMPSTUDIO_DATA_ROOT` keeps all app data below one folder, for tests.
    init(testRoot: String? = ProcessInfo.processInfo.environment["RECOMPSTUDIO_DATA_ROOT"]) {
        let support: URL, logs: URL, projects: URL, ps5Tools: URL, suite: String?
        if let testRoot, !testRoot.isEmpty {
            let root = URL(filePath: testRoot, directoryHint: .isDirectory)
            support = root.appending(path: "Support")
            logs = root.appending(path: "Logs")
            projects = root.appending(path: "Projects", directoryHint: .isDirectory)
            ps5Tools = root.appending(path: "Tools", directoryHint: .isDirectory)
            suite = "com.recompstudio.app.test.\(root.lastPathComponent)"
        } else {
            support = URL.applicationSupportDirectory.appending(path: "RecompStudio")
            logs = URL.libraryDirectory.appending(path: "Logs/RecompStudio")
            // Up to v0.5.9 this was "RecompStudio Projects". Projects there stay: the list has the full path of each.
            projects = URL.homeDirectory.appending(path: "XRecomp360 Projects", directoryHint: .isDirectory)
            ps5Tools = URL.libraryDirectory.appending(path: "XRecomp360", directoryHint: .isDirectory)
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
        let ownTools = MacBuildTools(folder: support.appending(path: "Tools", directoryHint: .isDirectory))
        macTools = ownTools
        queueFile = support.appending(path: "queue.json")
        setupLog = logs.appending(path: "ps5-setup.log")
        ps5Installer = PS5Installer(root: ps5Tools, backend: Bundle.main.url(forResource: "PS5Runtime", withExtension: nil), logger: logger)
        tools = {
            let stored = (suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard).string(forKey: SettingsModel.Key.toolsFolder)
            return ToolFinder(extraFolder: stored.map { URL(filePath: $0, directoryHint: .isDirectory) }, ownFolders: ownTools.programFolders)
        }
        sdks = SDKManager(libraryURL: support.appending(path: "library.sqlite"), sdkFolder: support.appending(path: "SDKs", directoryHint: .isDirectory), packages: Bundle.main.resourceURL, logger: logger, tools: tools)
        let reader = ExecutableReader(cache: support.appending(path: "Helpers", directoryHint: .isDirectory), ready: Bundle.main.bundleURL.appending(path: "Contents/Helpers/xexinfo-\(SDKCatalog.current.version)"), logger: logger, tools: tools)
        recompiler = Recompiler(store: store, logger: logger, reader: reader, tools: tools)
        analyzer = GameAnalyzer(store: store, reader: reader, logger: logger)
    }
}
