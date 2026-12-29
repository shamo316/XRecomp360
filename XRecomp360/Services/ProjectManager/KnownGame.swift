import Foundation

/// The app id that a game had on the console. The library keeps it when the project is removed or its disk is not connected,
/// so that the game takes its own place on the console again, with its saves, and no second one.
struct KnownGame: Codable, Equatable {
    var appID: String
    /// Title id, version and program, as the disc tells them. `nil` until the app has read the game.
    var identity: String?
    var path: String?
    var byteCount: Int64?
    var modifiedAt: Date?
    var sha256: String?

    init(appID: String, identity: String?, source: SourceFile?) {
        self.appID = appID
        self.identity = identity
        path = source.map { PathValidator.canonicalPath($0.url) }
        byteCount = source?.byteCount
        modifiedAt = source?.modifiedAt
        sha256 = source?.sha256
    }

    static func identity(_ disc: GameDisc?) -> String? {
        guard let game = disc?.game, let program = disc?.program else { return nil }
        return "\(game) \(program)"
    }

    /// Two games never count as one because of a file name. What the games say about themselves decides, when both are known.
    func isSameGame(as other: KnownGame) -> Bool {
        if let identity, let otherIdentity = other.identity { return identity == otherIdentity }
        guard let byteCount, byteCount == other.byteCount else { return false }
        if let sha256, let otherHash = other.sha256 { return sha256 == otherHash }
        guard let path, path == other.path, let modifiedAt, let otherDate = other.modifiedAt else { return false }
        return abs(modifiedAt.timeIntervalSince(otherDate)) < 1
    }
}
