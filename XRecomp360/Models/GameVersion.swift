import Foundation

/// Which version of XRecomp360 made a game, and the version number of its package, which the PS5 and other programs show.
/// `windows/app/engine/gameversion.py` has the same rule. `Tests/game-versions.json` checks both.
public struct GameVersion: Codable, Sendable, Equatable {
    /// `contentVersion` in the package, always in the form 01.006.100.
    public var number: String
    /// The version of XRecomp360, such as 0.6.1. `nil` when it is not known, because an earlier one kept no record.
    public var app: String?

    public init(number: String, app: String?) {
        self.number = number
        self.app = app
    }

    /// Every package had this number before the app counted.
    static let uncounted = GameVersion(number: "01.000.000", app: nil)
    /// The first version that kept a record for everybody.
    private static let firstCounted = "0.6.2"

    /// The number for the next package of a game. v0.6.1 begins at 01.006.100 and counts up by one each time it makes the same game.
    /// An update for the PS5 must have a higher number than the game it is for, so the number always rises, also when an older app makes the game.
    /// Each patch version has room for 100 packages, and the ones from 9 on share the last hundred. Whoever goes beyond that only gets a higher number.
    static func next(app: String?, after last: String?) -> GameVersion {
        let parts = app.flatMap(parts)
        let first = parts.map { (1 + $0[0]) * 1_000_000 + $0[1] * 1_000 + min($0[2], 9) * 100 } ?? 1_000_001
        let value = max(first, last.flatMap(value).map { $0 + 1 } ?? 0)
        return GameVersion(number: String(format: "%02d.%03d.%03d", value / 1_000_000, value / 1_000 % 1_000, value % 1_000), app: parts == nil ? nil : app)
    }

    static func higher(_ a: String?, _ b: String?) -> String? { [a, b].compactMap { $0 }.max { (value($0) ?? 0) < (value($1) ?? 0) } }

    private static func value(_ number: String) -> Int? {
        number.wholeMatch(of: /([0-9]{2})\.([0-9]{3})\.([0-9]{3})/).flatMap { Int($0.1 + $0.2 + $0.3) }
    }

    private static func parts(_ app: String) -> [Int]? {
        app.wholeMatch(of: /([0-9]{1,2})\.([0-9]{1,3})(?:\.([0-9]{1,6}))?/).map { [Int($0.1) ?? 0, Int($0.2) ?? 0, $0.3.flatMap { Int($0) } ?? 0] }
    }

    public var text: String { "Made \(app.map { "with XRecomp360 v\($0)" } ?? "before XRecomp360 v\(Self.firstCounted)") (\(number))" }

    /// For a list with little room.
    public var shortText: String { "\(app.map { "v\($0)" } ?? "Before v\(Self.firstCounted)") (\(number))" }

    /// Only when the app that runs is surely newer than the one that made the game.
    public func hint(running: String) -> String? {
        guard let now = Self.parts(running) else { return nil }
        let isNewer = app.flatMap(Self.parts).map { $0.lexicographicallyPrecedes(now) } ?? !now.lexicographicallyPrecedes(Self.parts(Self.firstCounted)!)
        return isNewer ? "You can make it again with the newer v\(running)." : nil
    }
}
