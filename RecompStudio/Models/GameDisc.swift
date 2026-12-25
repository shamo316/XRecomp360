import Foundation

/// One disc of a game, or a game that has only one. What the disc says about itself is unknown until its executable was read.
public struct GameDisc: Codable, Sendable, Equatable {
    public var url: URL
    public var number: Int
    public var count: Int
    /// The title ID and version, the same on all discs of one release.
    public var game: String?
    /// Two discs with the same value hold the same program.
    public var program: String?

    public init(url: URL, number: Int = 1, count: Int = 1, game: String? = nil, program: String? = nil) {
        self.url = url
        self.number = number
        self.count = count
        self.game = game
        self.program = program
    }

    public init(url: URL, info: ExecutableInfo) {
        let count = info.discCount ?? 1, number = info.disc ?? 1
        // Some games leave these at zero.
        let isOneOfSeveral = count > 1 && (1...count).contains(number)
        self.init(url: url, number: isOneOfSeveral ? number : 1, count: isOneOfSeveral ? count : 1,
                  game: info.titleID.map { "\($0) \(info.version ?? "")" }, program: info.codeIdentity)
    }

    /// Only discs of the same release belong together. Another edition can have other files under the same names.
    public func isOfSameGame(as other: GameDisc) -> Bool { count > 1 && count == other.count && game != nil && game == other.game }

    /// The numbers of the discs that a game still needs.
    public static func missing(from discs: [GameDisc]) -> [Int] {
        guard let count = discs.first?.count, count > 1 else { return [] }
        return (1...count).filter { number in !discs.contains { $0.number == number } }
    }
}
