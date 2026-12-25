import Foundation

/// The games that are made into packages one after another. All builds share one Linux system, so there is never more than one at work.
public struct PackageQueue: Sendable {
    public enum State: Sendable, Equatable {
        case waiting, running, cancelled
        case done(URL)
        case failed(AppError)
    }

    public struct Item: Sendable, Identifiable {
        public let id: UUID
        /// The discs of the game in their order, at least one. The first is the one the game starts from.
        public internal(set) var discs: [GameDisc]
        public var url: URL { discs[0].url }
        public var missingDiscs: [Int] { GameDisc.missing(from: discs) }
        /// The person said that the package is made without the discs that are missing.
        public internal(set) var goesWithoutDiscs = false
        /// The name of the file until the app has read the game.
        public var name: String
        public var state = State.waiting
        public var warnings: [String] = []
    }

    public private(set) var items: [Item] = []

    public init() {}

    public var waiting: Int { items.count { $0.state == .waiting } }
    public var hasFinished: Bool { items.contains { Self.isFinished($0) } }

    /// A game that already waits or runs is not added twice. One that has ended gets a new turn at the end. Discs of one game become one item.
    public mutating func add(_ discs: [GameDisc]) {
        for disc in discs {
            let path = PathValidator.canonicalPath(disc.url)
            if let old = items.firstIndex(where: { $0.discs.contains { PathValidator.canonicalPath($0.url) == path } }) {
                guard Self.isFinished(items[old]) else { continue }
                items.remove(at: old)
            }
            if let game = items.first(where: { $0.state == .waiting && $0.discs[0].isOfSameGame(as: disc) }) {
                insert(disc, into: game.id)
            } else {
                items.append(Item(id: UUID(), discs: [disc], name: disc.url.lastPathComponent))
            }
        }
    }

    public mutating func add(_ urls: [URL]) { add(urls.map { GameDisc(url: $0) }) }

    /// Puts a disc into its game. It does nothing for a disc of another game, or one that is there already.
    @discardableResult
    public mutating func insert(_ disc: GameDisc, into id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }), item.discs[0].isOfSameGame(as: disc), !item.discs.contains(where: { $0.number == disc.number }) else { return false }
        change(id) { $0.discs = ($0.discs + [disc]).sorted { $0.number < $1.number } }
        return true
    }

    public mutating func goWithoutDiscs(_ id: UUID) { change(id) { $0.goesWithoutDiscs = true } }

    /// Gives a game that has ended a new turn at the end, with all its discs.
    public mutating func retry(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), Self.isFinished(items[index]) else { return }
        let old = items.remove(at: index)
        items.append(Item(id: UUID(), discs: old.discs, goesWithoutDiscs: old.goesWithoutDiscs, name: old.name))
    }

    /// Marks the first waiting game as running. There is none while another one runs.
    public mutating func startNext() -> Item? {
        guard !items.contains(where: { $0.state == .running }), let index = items.firstIndex(where: { $0.state == .waiting }) else { return nil }
        items[index].state = .running
        return items[index]
    }

    public mutating func rename(_ id: UUID, _ name: String) { change(id) { $0.name = name } }

    public mutating func finish(_ id: UUID, _ state: State, warnings: [String] = []) {
        change(id) {
            $0.state = state
            $0.warnings = warnings
        }
    }

    /// The running game stays. It has to be cancelled first.
    public mutating func remove(_ id: UUID) { items.removeAll { $0.id == id && $0.state != .running } }
    public mutating func removeFinished() { items.removeAll(where: Self.isFinished) }

    private static func isFinished(_ item: Item) -> Bool { item.state != .waiting && item.state != .running }

    private mutating func change(_ id: UUID, _ edit: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        edit(&items[index])
    }
}
