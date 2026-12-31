import Foundation

/// The games that are made into packages one after another. All builds share one Linux system, so there is never more than one at work.
public struct PackageQueue: Sendable {
    public enum State: Sendable, Equatable {
        /// Added, and nothing happens with it before the person presses Start.
        case chosen
        /// `held` had its turn coming when the game before it was cancelled. It needs `resume`.
        case waiting, held, running, cancelled
        case done(URL)
        case failed(AppError)
    }

    /// What the person can decide about a game before its package is made.
    public struct Switches: Codable, Sendable, Equatable {
        public var holdsAt30: Bool
        public var showsPS5Buttons: Bool
        public var sharpensPicture: Bool
        public var smoothsEdges: Bool
        /// The game's name in large letters on its picture in the PS5 library. It is part of the package, and a small update cannot change it.
        public var namesPicture: Bool

        public init(holdsAt30: Bool = false, showsPS5Buttons: Bool = true, sharpensPicture: Bool = false, smoothsEdges: Bool = false, namesPicture: Bool = false) {
            self.holdsAt30 = holdsAt30
            self.showsPS5Buttons = showsPS5Buttons
            self.sharpensPicture = sharpensPicture
            self.smoothsEdges = smoothsEdges
            self.namesPicture = namesPicture
        }

        /// A queue that an older version kept has fewer switches, or the triggers of the DualSense, which are only set in the game now.
        public init(from decoder: any Decoder) throws {
            let kept = try decoder.container(keyedBy: CodingKeys.self), usual = Self()
            holdsAt30 = try kept.decodeIfPresent(Bool.self, forKey: .holdsAt30) ?? usual.holdsAt30
            showsPS5Buttons = try kept.decodeIfPresent(Bool.self, forKey: .showsPS5Buttons) ?? usual.showsPS5Buttons
            sharpensPicture = try kept.decodeIfPresent(Bool.self, forKey: .sharpensPicture) ?? usual.sharpensPicture
            smoothsEdges = try kept.decodeIfPresent(Bool.self, forKey: .smoothsEdges) ?? usual.smoothsEdges
            namesPicture = try kept.decodeIfPresent(Bool.self, forKey: .namesPicture) ?? usual.namesPicture
        }
    }

    public struct Item: Sendable, Identifiable {
        public let id: UUID
        /// The discs of the game in their order, at least one. The first is the one the game starts from.
        public internal(set) var discs: [GameDisc]
        public var url: URL { discs[0].url }
        public var missingDiscs: [Int] { GameDisc.missing(from: discs) }
        /// The person said that the package is made without the discs that are missing.
        public internal(set) var goesWithoutDiscs = false
        public var isReady: Bool { goesWithoutDiscs || missingDiscs.isEmpty }
        public internal(set) var switches = Switches()
        /// What the Xbox 360 kept on its hard disk for this game. It goes into the package too.
        public internal(set) var addOns: [GameAddOn] = []
        /// The name of the file until the app has read the game.
        public var name: String
        public var state = State.chosen
        public var warnings: [String] = []
        /// What the last tool wrote, when the game was made as far as that.
        public internal(set) var log: URL?
        /// The project whose small update is made, in place of a package.
        public internal(set) var update: UUID?
        /// The version of the finished package.
        public internal(set) var made: GameVersion?
    }

    public private(set) var items: [Item] = []

    public init() {}

    public var chosen: Int { items.count { $0.state == .chosen } }
    public var canStart: Bool { items.contains { $0.state == .chosen && $0.isReady } }
    public var waiting: Int { items.count { $0.state == .waiting } }
    public var running: Item? { items.first { $0.state == .running } }
    public var held: Int { items.count { $0.state == .held } }
    /// The games that wait for their turn or are held, in their order.
    public var next: [Item] { items.filter { $0.state == .waiting || $0.state == .held } }
    /// Being made or still to be made after a Start.
    public var open: Int { next.count + (running == nil ? 0 : 1) }
    public var hasFinished: Bool { items.contains { Self.isFinished($0) } }

    /// A new game waits for `start`. One that is there already is not added twice. One that has ended goes to the end. Discs of one game become one item.
    public mutating func add(_ discs: [GameDisc]) {
        for disc in discs {
            let path = PathValidator.canonicalPath(disc.url)
            if let old = items.firstIndex(where: { $0.update == nil && $0.discs.contains { PathValidator.canonicalPath($0.url) == path } }) {
                guard Self.isFinished(items[old]) else { continue }
                items.remove(at: old)
            }
            if let game = items.first(where: { $0.update == nil && ($0.state == .chosen || $0.state == .waiting || $0.state == .held) && $0.discs[0].isOfSameGame(as: disc) }) {
                insert(disc, into: game.id)
            } else {
                items.append(Item(id: UUID(), discs: [disc], name: disc.url.lastPathComponent))
            }
        }
    }

    public mutating func add(_ urls: [URL]) { add(urls.map { GameDisc(url: $0) }) }

    /// A small update gets its turn at once, because there is nothing to choose for it. The one before of the same game goes.
    public mutating func addUpdate(of project: UUID, disc: GameDisc, name: String) {
        guard !hasUpdate(of: project) else { return }
        items.removeAll { $0.update == project }
        items.append(Item(id: UUID(), discs: [disc], goesWithoutDiscs: true, name: name, state: .waiting, update: project))
    }

    /// Waiting, held or running.
    public func hasUpdate(of project: UUID) -> Bool { items.contains { $0.update == project && !Self.isFinished($0) } }

    /// Puts a disc into its game. It does nothing for a disc of another game, or one that is there already.
    @discardableResult
    public mutating func insert(_ disc: GameDisc, into id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }), item.discs[0].isOfSameGame(as: disc), !item.discs.contains(where: { $0.number == disc.number }) else { return false }
        change(id) { $0.discs = ($0.discs + [disc]).sorted { $0.number < $1.number } }
        return true
    }

    public mutating func goWithoutDiscs(_ id: UUID) { change(id) { $0.goesWithoutDiscs = true } }

    public mutating func set(_ switches: Switches, for id: UUID) { change(id) { $0.switches = switches } }
    /// Adds what belongs to the game and gives back the rest. A game that could not be read yet takes everything, and it is checked when the package is made.
    public mutating func add(_ addOns: [GameAddOn], to id: UUID) -> [GameAddOn] {
        guard let item = items.first(where: { $0.id == id }) else { return addOns }
        let titleID = item.discs[0].titleID
        change(id) { $0.addOns = GameAddOn.unique($0.addOns + addOns.filter { titleID == nil || $0.titleID == titleID }) }
        return addOns.filter { titleID != nil && $0.titleID != titleID }
    }

    public mutating func removeAddOn(_ addOn: GameAddOn.ID, from id: UUID) { change(id) { $0.addOns.removeAll { $0.id == addOn } } }

    public mutating func warn(_ id: UUID, _ warnings: [String]) { change(id) { $0.warnings = warnings } }

    /// Gives the chosen games their turn. One with a missing disc stays until somebody has said what to do about it.
    public mutating func start() {
        for index in items.indices where items[index].state == .chosen && items[index].isReady {
            items[index].state = .waiting
            items[index].warnings = []
        }
    }

    /// Takes the turn of all games that wait. They stay in the queue and need a `resume`.
    public mutating func holdBack() {
        for index in items.indices where items[index].state == .waiting { items[index].state = .held }
    }

    public mutating func resume() {
        for index in items.indices where items[index].state == .held { items[index].state = .waiting }
    }

    /// Gives a game that has ended a new turn at the end, with all its discs. It needs no `start`.
    public mutating func retry(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), Self.isFinished(items[index]) else { return }
        let old = items.remove(at: index)
        items.append(Item(id: UUID(), discs: old.discs, goesWithoutDiscs: old.goesWithoutDiscs, switches: old.switches, addOns: old.addOns, name: old.name, state: .waiting, update: old.update))
    }

    /// Marks the first waiting game as running. There is none while another one runs.
    public mutating func startNext() -> Item? {
        guard !items.contains(where: { $0.state == .running }), let index = items.firstIndex(where: { $0.state == .waiting }) else { return nil }
        items[index].state = .running
        return items[index]
    }

    // MARK: Keeping it while the app is closed

    private struct Kept: Codable {
        var discs: [GameDisc]
        var goesWithoutDiscs: Bool
        var switches: Switches
        var name: String
        var isChosen: Bool
        var warnings: [String]
        /// Not there in a queue from version 0.5.9 or earlier.
        var addOns: [GameAddOn]?
        var update: UUID?
    }

    /// The games that are not made yet. The one that is being made comes first, and what is done of it is in its project.
    public func kept() throws -> Data {
        let open = items.filter { !Self.isFinished($0) }
        return try { let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys; return encoder }().encode((open.filter { $0.state == .running } + open.filter { $0.state != .running }).map {
            Kept(discs: $0.discs, goesWithoutDiscs: $0.goesWithoutDiscs, switches: $0.switches, name: $0.name, isChosen: $0.state == .chosen, warnings: $0.warnings, addOns: $0.addOns, update: $0.update)
        })
    }

    /// Nothing starts by itself: a game that had its turn coming needs a `resume`, because one of them may have been the reason why the app ended.
    public init(kept: Data) throws {
        items = try JSONDecoder().decode([Kept].self, from: kept).filter { !$0.discs.isEmpty }.map {
            Item(id: UUID(), discs: $0.discs, goesWithoutDiscs: $0.goesWithoutDiscs, switches: $0.switches, addOns: $0.addOns ?? [], name: $0.name, state: $0.isChosen ? .chosen : .held, warnings: $0.warnings, update: $0.update)
        }
    }

    public mutating func rename(_ id: UUID, _ name: String) { change(id) { $0.name = name } }

    public mutating func finish(_ id: UUID, _ state: State, warnings: [String] = [], log: URL? = nil, made: GameVersion? = nil) {
        change(id) {
            $0.state = state
            $0.warnings = warnings
            $0.log = log
            $0.made = made
        }
    }

    /// The running game stays. It has to be cancelled first.
    public mutating func remove(_ id: UUID) { items.removeAll { $0.id == id && $0.state != .running } }
    public mutating func removeFinished() { items.removeAll(where: Self.isFinished) }

    /// The newest first.
    public var finished: [Item] { items.filter(Self.isFinished).reversed() }

    private static func isFinished(_ item: Item) -> Bool {
        switch item.state {
        case .chosen, .waiting, .held, .running: false
        case .cancelled, .done, .failed: true
        }
    }

    private mutating func change(_ id: UUID, _ edit: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        edit(&items[index])
    }
}
