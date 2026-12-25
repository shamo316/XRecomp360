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
        public let url: URL
        /// The name of the file until the app has read the game.
        public var name: String
        public var state = State.waiting
        public var warnings: [String] = []
    }

    public private(set) var items: [Item] = []

    public init() {}

    public var waiting: Int { items.count { $0.state == .waiting } }
    public var hasFinished: Bool { items.contains { Self.isFinished($0) } }

    /// A game that already waits or runs is not added twice. One that has ended gets a new turn at the end.
    public mutating func add(_ urls: [URL]) {
        for url in urls {
            let path = PathValidator.canonicalPath(url)
            if let old = items.firstIndex(where: { PathValidator.canonicalPath($0.url) == path }) {
                guard Self.isFinished(items[old]) else { continue }
                items.remove(at: old)
            }
            items.append(Item(id: UUID(), url: url, name: url.lastPathComponent))
        }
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
