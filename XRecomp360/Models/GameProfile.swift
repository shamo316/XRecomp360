import Foundation

/// What people have learned about one exact release of a game. It is a JSON file that the app works without.
/// A profile never holds game code, assets or keys.
public struct GameProfile: Codable, Sendable, Equatable {
    public struct Game: Codable, Sendable, Equatable {
        public var titleID: String?
        public var version: String?
        public var region: String?
        public var executableSHA256: String
        /// Identifies the code. Discs with another executable file can still hold the same code.
        public var sectionDigest: String?

        enum CodingKeys: String, CodingKey {
            case version, region
            case titleID = "title_id"
            case executableSHA256 = "executable_sha256"
            case sectionDigest = "section_digest"
        }
    }

    public struct Function: Codable, Sendable, Equatable {
        /// The keys of `[functions]` in the ReXGlue manifest.
        public var address: String
        public var name: String?
        public var size: Int?
        public var reason: String
        public var source: String
    }

    /// Code of XRecomp360's own that a game needs. The file is next to the profiles that come with the app, and never in a profile from elsewhere.
    public struct Hook: Codable, Sendable, Equatable {
        public var title: String
        public var file: String
        /// The functions the code hooks.
        public var functions: [String]
        public var reason: String
        public var testedWithSDK: [String]
        public var source: String

        enum CodingKeys: String, CodingKey {
            case title, file, functions, reason, source
            case testedWithSDK = "tested_with_sdk"
        }
    }

    public struct Problem: Codable, Sendable, Equatable {
        public var title: String
        public var detail: String
        public var link: String?
        public var source: String
    }

    public struct Source: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var author: String
        public var licence: String
        public var link: String?
    }

    public static let currentFormat = 1

    public var format = currentFormat
    public var name: String
    public var game: Game
    public var testedWithSDK: [String]
    public var functions: [Function]
    public var hooks: [Hook]?
    public var knownProblems: [Problem]
    /// Every function and problem names one of these.
    public var sources: [Source]

    enum CodingKeys: String, CodingKey {
        case format, name, game, functions, hooks, sources
        case testedWithSDK = "tested_with_sdk"
        case knownProblems = "known_problems"
    }

    public static func parse(_ data: Data) throws -> GameProfile {
        let profile: GameProfile
        do {
            profile = try JSONDecoder().decode(GameProfile.self, from: data)
        } catch {
            throw AppError(title: "This is not a game profile", explanation: "The file does not have the fields of an XRecomp360 profile.", suggestion: "Choose a profile that was exported from XRecomp360.", details: String(reflecting: error))
        }
        func fail(_ text: String) -> AppError { AppError(title: "The profile cannot be used", explanation: text, suggestion: "Ask its author for a corrected file. Nothing was changed.") }
        guard profile.format == currentFormat else { throw fail("It uses format \(profile.format). This version of XRecomp360 reads format \(currentFormat).") }
        guard !profile.name.isEmpty, profile.name.count <= 200 else { throw fail("It has no usable name.") }
        guard profile.game.executableSHA256.wholeMatch(of: /[0-9a-fA-F]{64}/) != nil else { throw fail("It does not name an exact executable.") }
        let known = Set(profile.sources.map(\.id))
        for id in profile.functions.map(\.source) + (profile.hooks ?? []).map(\.source) + profile.knownProblems.map(\.source) where !known.contains(id) { throw fail("An entry comes from “\(id)”, which is not in the list of sources.") }
        try HintChecker.check(profile.hints())
        return profile
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// True only for the same executable, or for another file with the same code.
    public func matches(_ info: ExecutableInfo) -> Bool {
        if game.executableSHA256.lowercased() == info.sha256.lowercased() { return true }
        guard let digest = game.sectionDigest?.lowercased(), !digest.isEmpty else { return false }
        return digest == info.sectionDigest?.lowercased()
    }

    public func hints() throws -> [FunctionHint] {
        try functions.map { item in
            guard let address = UInt32(hexAddress: item.address) else {
                throw AppError(title: "The profile cannot be used", explanation: "“\(item.address)” is not an address.", suggestion: "Ask its author for a corrected file. Nothing was changed.")
            }
            return FunctionHint(address: address, name: item.name, size: item.size, reason: item.reason, profile: name)
        }
    }
}
