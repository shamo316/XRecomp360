import Foundation

/// An add-on of a game, a package that the Xbox 360 kept on its hard disk. It goes into the `.pkg` as it is, and the game reads it from there.
public struct GameAddOn: Codable, Sendable, Equatable, Identifiable {
    public var url: URL
    /// The game asks for an add-on under the name of its file, so that name stays.
    public var fileName: String { url.lastPathComponent }
    public var id: String { fileName }
    /// Eight digits, as in the program of the game.
    public var titleID: String
    public var name: String
    public var byteCount: Int64

    public init(url: URL, titleID: String, name: String, byteCount: Int64) {
        self.url = url
        self.titleID = titleID
        self.name = name
        self.byteCount = byteCount
    }

    /// The first one of each file name, because all of them go into one folder. The console's disk sees no difference between "a" and "A" everywhere.
    static func unique(_ all: [GameAddOn]) -> [GameAddOn] {
        var seen: Set<String> = []
        return all.filter { seen.insert($0.fileName.lowercased()).inserted }
    }
}

extension GameDisc {
    /// The title ID of the game, when it could be read.
    public var titleID: String? { game.map { String($0.prefix(8)) } }
}
