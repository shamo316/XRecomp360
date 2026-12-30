import XRecomp360Core
import SwiftUI

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor @Observable
final class SettingsModel {
    enum Key {
        static let appearance = "appearance"
        static let projectsFolder = "projectsFolder"
        static let logLevel = "logLevel"
        static let toolsFolder = "toolsFolder"
        static let ps5BackendFolder = "ps5BackendFolder"
        static let ps5ToolchainFolder = "ps5ToolchainFolder"
        static let consoleHost = "consoleHost"
        static let consolePort = "consolePort"
        static let consoleAnswered = "consoleAnswered"
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger: AppLogger
    let standardProjectsFolder: URL

    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    /// `nil` uses the standard folder.
    private(set) var chosenProjectsFolder: URL?

    /// Searched before the standard folders. `nil` when there is none.
    private(set) var toolsFolder: URL?

    /// The folder with the status file of the PS5 backend. `nil` when there is none.
    private(set) var ps5BackendFolder: URL?

    /// The folder with the PS5 build tools. `nil` when there is none.
    private(set) var ps5ToolchainFolder: URL?

    /// The FTP program of the PS5, for Send to PS5. Never written to a log.
    var consoleHost: String { didSet { defaults.set(consoleHost, forKey: Key.consoleHost) } }
    var consolePort: Int { didSet { defaults.set(consolePort, forKey: Key.consolePort) } }

    /// This app reached a PS5 before, so macOS has its answer about the local network.
    var consoleAnswered: Bool {
        get { defaults.bool(forKey: Key.consoleAnswered) }
        set { defaults.set(newValue, forKey: Key.consoleAnswered) }
    }

    func setConsole(_ address: ConsoleAddress) {
        if consoleHost != address.host { consoleHost = address.host }
        if consolePort != address.port { consolePort = address.port }
    }

    var logLevel: LogLevel {
        didSet {
            defaults.set(logLevel.rawValue, forKey: Key.logLevel)
            logger.minimumLevel = logLevel
        }
    }

    init(defaults: UserDefaults, standardProjectsFolder: URL, logger: AppLogger) {
        self.defaults = defaults
        consoleHost = defaults.string(forKey: Key.consoleHost) ?? ""
        consolePort = defaults.object(forKey: Key.consolePort) as? Int ?? ConsoleAddress.standardPort
        self.logger = logger
        self.standardProjectsFolder = standardProjectsFolder
        appearance = defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
        chosenProjectsFolder = defaults.string(forKey: Key.projectsFolder).map { URL(filePath: $0, directoryHint: .isDirectory) }
        logLevel = logger.minimumLevel
        toolsFolder = defaults.string(forKey: Key.toolsFolder).map { URL(filePath: $0, directoryHint: .isDirectory) }
        ps5BackendFolder = defaults.string(forKey: Key.ps5BackendFolder).map { URL(filePath: $0, directoryHint: .isDirectory) }
        ps5ToolchainFolder = defaults.string(forKey: Key.ps5ToolchainFolder).map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    var projectsFolder: URL { chosenProjectsFolder ?? standardProjectsFolder }

    func setProjectsFolder(_ url: URL?) {
        chosenProjectsFolder = url
        if let url {
            defaults.set(url.path, forKey: Key.projectsFolder)
        } else {
            defaults.removeObject(forKey: Key.projectsFolder)
        }
        logger.info("Settings", "New projects go to \(projectsFolder.path).")
    }

    func setToolsFolder(_ url: URL?) {
        toolsFolder = url
        if let url { defaults.set(url.path, forKey: Key.toolsFolder) } else { defaults.removeObject(forKey: Key.toolsFolder) }
        logger.info("Settings", "Extra folder for tools: \(url?.path ?? "none").")
    }

    func setPS5BackendFolder(_ url: URL?) {
        ps5BackendFolder = url
        if let url { defaults.set(url.path, forKey: Key.ps5BackendFolder) } else { defaults.removeObject(forKey: Key.ps5BackendFolder) }
        logger.info("Settings", "Folder of the PS5 backend: \(url?.path ?? "none").")
    }

    func setPS5ToolchainFolder(_ url: URL?) {
        ps5ToolchainFolder = url
        if let url { defaults.set(url.path, forKey: Key.ps5ToolchainFolder) } else { defaults.removeObject(forKey: Key.ps5ToolchainFolder) }
        logger.info("Settings", "Folder of the PS5 build tools: \(url?.path ?? "none").")
    }

    func chooseProjectsFolder() {
        Task {
            if let url = await FilePicker.folder(title: "Default Projects Folder", message: "New projects are created in this folder.", canCreate: true) {
                setProjectsFolder(url)
            }
        }
    }
}
