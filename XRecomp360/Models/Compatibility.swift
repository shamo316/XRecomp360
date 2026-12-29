import Foundation

/// Every status that is true for a function is kept. `primary` picks the one to show first.
public enum FunctionStatus: String, CaseIterable, Sendable, Identifiable, Codable {
    case failed, tested, needsImplementation, compiled, implemented, generated, analyzed, discovered

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .discovered: "Discovered"
        case .analyzed: "Analyzed"
        case .generated: "Generated"
        case .needsImplementation: "Needs implementation"
        case .implemented: "Implemented"
        case .compiled: "Compiled"
        case .tested: "Tested"
        case .failed: "Failed"
        }
    }

    public var meaning: String {
        switch self {
        case .discovered: "ReXGlue found the function."
        case .analyzed: "ReXGlue checked it and reported no error for it."
        case .generated: "Its translated code is in a generated file."
        case .needsImplementation: "It has an unresolved call or an instruction ReXGlue cannot translate, or it calls a console function that has no implementation."
        case .implemented: "The project sources have a hook for it."
        case .compiled: "The last build includes it. It builds, but its behaviour is not checked."
        case .tested: "A passed test is recorded for exactly this code."
        case .failed: "A compile error or a failed test points to it."
        }
    }
}

public enum CompatibilityCategory: String, CaseIterable, Sendable, Identifiable, Codable {
    case kernel, xam, filesystem, memory, threads, audio, input, graphics, gpuMemory, network, save, timing

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .kernel: "Xbox kernel"
        case .xam: "XAM"
        case .filesystem: "Filesystem"
        case .memory: "Memory management"
        case .threads: "Threads and synchronization"
        case .audio: "Audio"
        case .input: "Controller input"
        case .graphics: "Graphics"
        case .gpuMemory: "GPU memory"
        case .network: "Networking"
        case .save: "Save data"
        case .timing: "System timing"
        }
    }
}

/// What the source of one SDK release says about an exported console function.
public enum ExportState: String, Sendable, Codable {
    /// The export calls a host function. This does not prove that it is complete or correct.
    case code
    /// The export only logs that it was called.
    case stub
    case variable
    /// The SDK does not export it.
    case missing
    /// XRecomp360 has no list for this SDK release.
    case unknown
}

/// The thing a note or a test result is about.
public struct Subject: Sendable, Hashable {
    public enum Kind: String, Sendable { case function, `import`, category, limitation }
    public var kind: Kind
    public var moduleID: Int64?
    public var key: String

    public static func function(_ address: UInt32, module: Int64) -> Subject { Subject(kind: .function, moduleID: module, key: address.hexAddress) }
    public static func `import`(_ name: String) -> Subject { Subject(kind: .import, moduleID: nil, key: name) }
    public static func category(_ category: CompatibilityCategory) -> Subject { Subject(kind: .category, moduleID: nil, key: category.rawValue) }
    public static func limitation(_ category: CompatibilityCategory) -> Subject { Subject(kind: .limitation, moduleID: nil, key: category.rawValue) }
}

/// A recorded test. Without one, nothing is ever shown as tested.
public struct Evidence: Identifiable, Sendable, Equatable {
    public let id: Int64
    public var subject: Subject
    public var at: Date
    public var passed: Bool
    /// How it was tested, in the person's words.
    public var method: String
    public var result: String
    public var sdkVersion: String?
    /// The build that was tested.
    public var buildRunID: UUID?
    /// The code that was tested. The result does not count for other code.
    public var codeDigest: String?
}

public struct EvidenceDraft: Sendable, Equatable {
    public var passed = true
    public var method = ""
    public var result = ""

    public init() {}
}

public struct HookRecord: Sendable, Equatable {
    public var moduleID: Int64
    public var address: UInt32
    public var name: String
    public var template: String
    public var file: String
    public var createdAt: Date
}
