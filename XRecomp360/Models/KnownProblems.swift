import Foundation

/// Problems that a game is reported to have in an emulator. A report is a lead, so only what does no harm to a listed game is done by itself.
public struct KnownProblems: Decodable, Sendable {
    public enum Problem: String, Decodable, Sendable {
        case firstPage = "first_page"
        case fetchConstants = "fetch_constants"
        case kinect = "needs_kinect"
        case installToDisk = "install_to_disk"
        case speed = "game_speed_follows_frames"

        /// The setting of ReXGlue for it. The PS5 program reads it from `settings.txt`.
        var setting: (key: String, value: String)? {
            switch self {
            case .firstPage: ("runtime.protect_zero", "false")
            case .fetchConstants: ("gpu.xenos.allow_invalid_fetch_constants", "true")
            case .kinect, .installToDisk, .speed: nil
            }
        }

        var note: AutomaticNote? {
            switch self {
            case .firstPage: AutomaticNote(.fixed, "This game is known to touch the first 64 KB of memory, so that is allowed.")
            case .fetchConstants: AutomaticNote(.fixed, "This game is known to send incomplete graphics commands, so they are accepted.")
            case .kinect: AutomaticNote(.warning, "This game is reported to need Kinect. The PS5 version has none, so it may not be playable.")
            case .installToDisk: AutomaticNote(.warning, "This game is reported to want an installation on the hard disk. The PS5 version cannot do that yet, so the game may stop.")
            case .speed: nil
            }
        }
    }

    struct Game: Decodable, Sendable {
        var name: String
        var problems: [Problem]
    }

    var games: [String: Game]

    public static let ofTheApp = try? JSONDecoder().decode(KnownProblems.self, from: Data(contentsOf: AppData.folder.appending(path: "known-problems.json")))

    public func problems(titleID: String?) -> [Problem] { titleID.flatMap { games[$0.uppercased()] }?.problems ?? [] }
}
