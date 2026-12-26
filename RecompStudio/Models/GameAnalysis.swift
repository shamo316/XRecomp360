import Foundation

/// What the `xexinfo` helper reports about one executable. The names match its JSON.
public struct ExecutableInfo: Codable, Sendable, Equatable {
    public struct Section: Codable, Sendable, Equatable {
        public var name: String
        public var address: UInt32
        public var size: UInt32
        public var executable: Bool
        public var writable: Bool
    }

    public struct Import: Codable, Sendable, Equatable {
        public var ordinal: Int
        /// `nil` when the SDK does not know this ordinal.
        public var name: String?
        public var exportedBySDK: Bool
        public var variable: Bool
        public var slot: UInt32?
        public var thunk: UInt32?

        enum CodingKeys: String, CodingKey {
            case ordinal, name, variable, slot, thunk
            case exportedBySDK = "exported_by_sdk"
        }
    }

    public struct Library: Codable, Sendable, Equatable {
        public var library: String
        public var version: String
        public var minimumVersion: String
        /// False for a library that is another module of the game.
        public var isKernel: Bool
        public var functions: [Import]

        enum CodingKeys: String, CodingKey {
            case library, version, functions
            case minimumVersion = "minimum_version"
            case isKernel = "is_kernel"
        }
    }

    public struct Export: Codable, Sendable, Equatable {
        public var ordinal: Int
        public var name: String?
        public var address: UInt32
    }

    public var format: Int
    public var sdkVersion: String
    public var path: String
    public var byteCount: Int64
    public var sha256: String
    public var titleID: String?
    public var mediaID: String?
    public var version: String?
    public var baseVersion: String?
    /// Which disc of the game this is, from 1. A game can leave both at zero.
    public var disc: Int?
    public var discCount: Int?
    public var originalName: String?
    public var isTitle: Bool
    public var isDLL: Bool
    public var loadAddress: UInt32
    public var imageSize: UInt32
    public var entryPoint: UInt32
    /// Identifies the code. `nil` when the header has none.
    public var sectionDigest: String?
    public var sections: [Section]
    public var imports: [Library]
    public var exports: [Export]
    /// The game's copies of the console's fiber functions, by the names of ReXGlue's replacements.
    public var fiberFunctions: [String: UInt32]?
    /// The game's setjmp and longjmp, when both were recognized.
    public var jumpFunctions: [String: UInt32]?
    /// Places that a pointer leads to and that look like small functions. ReXGlue knows most of them.
    public var pointedCode: [UInt32]?
    public var warnings: [String]

    enum CodingKeys: String, CodingKey {
        case format, path, sha256, version, disc, sections, imports, exports, warnings
        case discCount = "disc_count"
        case fiberFunctions = "fiber_functions"
        case jumpFunctions = "jump_functions"
        case pointedCode = "pointed_code"
        case sdkVersion = "sdk_version"
        case byteCount = "byte_count"
        case titleID = "title_id"
        case mediaID = "media_id"
        case baseVersion = "base_version"
        case originalName = "original_name"
        case isTitle = "is_title"
        case isDLL = "is_dll"
        case loadAddress = "load_address"
        case imageSize = "image_size"
        case entryPoint = "entry_point"
        case sectionDigest = "section_digest"
    }

    /// Two executables with the same value hold the same code.
    public var codeIdentity: String { sectionDigest ?? sha256 }
}

public struct ExecutableFile: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    public var byteCount: Int64
    public var id: String { path }

    enum CodingKeys: String, CodingKey {
        case path
        case byteCount = "byte_count"
    }
}

/// One release of the game. ReXGlue calls it a variant. The main release is the game of the project itself.
public struct GameRelease: Identifiable, Sendable, Equatable {
    public let id: Int64
    public var name: String
    public var isMain: Bool
    public var source: GameSource?
    public var entrypointPath: String?
    /// The main executable first, then the DLL modules.
    public var modules: [GameModule]
}

/// One executable of a release. Addresses, notes and evidence belong to exactly one module.
public struct GameModule: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let releaseID: Int64
    /// The name of its folder below `generated`.
    public var name: String
    /// Set for a DLL: the path the game loads it by, and its file.
    public var guestPath: String?
    public var filePath: String?
    public var info: ExecutableInfo?
    public var analyzedAt: Date?
    public var functions: FunctionSummary?

    public var isDLL: Bool { guestPath != nil }
}

/// Where the function list of a module came from.
public struct FunctionSummary: Sendable, Equatable {
    public var count: Int
    /// The number that codegen itself recorded.
    public var reported: Int
    public var importedAt: Date
    public var sdkVersion: String?
    /// Changes when ReXGlue writes the function map again.
    public var stamp: String
}

/// A function as it is in the generated code.
public struct GameFunction: Sendable, Equatable {
    public var address: UInt32
    public var name: String
    /// `nil` when no body was found.
    public var instructions: Int?
    public var file: String?
    public var firstLine: Int?
    public var lastLine: Int?
    /// Imported console functions that it calls directly.
    public var imports: [String] = []
    /// Addresses that ReXGlue could not resolve.
    public var unresolved: [String] = []
    /// Instructions that this ReXGlue release cannot translate.
    public var untranslated: [String] = []
    /// Identifies the generated body.
    public var digest: String?

    public init(address: UInt32, name: String) {
        self.address = address
        self.name = name
    }

    public var byteCount: Int? { instructions.map { $0 * 4 } }
    public var hasOwnName: Bool { !name.hasPrefix("sub_") }
}

public struct FunctionCall: Sendable, Hashable {
    public var caller: UInt32
    public var callee: UInt32
}

/// Something a person or a profile knows about a function. ReXGlue reads it from the project's config folder.
public struct FunctionHint: Sendable, Equatable, Identifiable, Codable {
    public var address: UInt32
    public var name: String?
    public var size: Int?
    public var reason: String
    /// The profile it came from. `nil` when it was added by hand.
    public var profile: String?
    public var id: UInt32 { address }

    public init(address: UInt32, name: String? = nil, size: Int? = nil, reason: String = "", profile: String? = nil) {
        self.address = address
        self.name = name
        self.size = size
        self.reason = reason
        self.profile = profile
    }
}

public extension UInt32 {
    /// The form ReXGlue prints: 0x and eight digits.
    var hexAddress: String { String(format: "0x%08X", self) }

    init?(hexAddress text: String) {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        self.init(text.hasPrefix("0x") ? String(text.dropFirst(2)) : text, radix: 16)
    }
}
