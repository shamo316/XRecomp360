import Foundation

public enum BuildConfiguration: String, CaseIterable, Codable, Sendable, Identifiable {
    case release = "Release", debug = "Debug", relWithDebInfo = "RelWithDebInfo"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .release: "Release"
        case .debug: "Debug"
        case .relWithDebInfo: "Release with debug information"
        }
    }

    /// The end of a build preset name in the files that `rexglue init` writes, such as mac-arm64-release.
    var presetSuffix: String { rawValue.lowercased() }
}

public enum RunKind: String, Codable, Sendable {
    case createProject, codegen, configure, build
    case ps5Files, ps5Build, ps5Package, ps5Update

    public var isPS5: Bool { [.ps5Files, .ps5Build, .ps5Package, .ps5Update].contains(self) }

    public var title: String {
        switch self {
        case .createProject: "Create project files"
        case .codegen: "Generate code"
        case .configure: "Configure build"
        case .build: "Build"
        case .ps5Files: "Unpack game for PS5"
        case .ps5Build: "Build PS5 program"
        case .ps5Package: "Make .pkg"
        case .ps5Update: "Make update"
        }
    }
}

public enum RunOutcome: String, Codable, Sendable {
    case running, succeeded, failed, cancelled
    /// The app ended before the tool did, so the result is not known.
    case interrupted

    public var title: String {
        switch self {
        case .running: "Running"
        case .succeeded: "Succeeded"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .interrupted: "Interrupted"
        }
    }
}

/// What codegen printed about the executable it read.
public struct ImageIdentity: Sendable, Equatable {
    public var name: String
    public var titleID: String?
    public var mediaID: String?
    public var version: String?

    public init(name: String, titleID: String? = nil, mediaID: String? = nil, version: String? = nil) {
        self.name = name
        self.titleID = titleID
        self.mediaID = mediaID
        self.version = version
    }
}

/// One run of an external tool, as kept in the project's history.
public struct ToolRun: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var kind: RunKind
    public var command: String
    public var folder: URL
    public var logFile: URL?
    public var sdkVersion: String?
    public var sdkCommit: String?
    public var configuration: BuildConfiguration?
    /// True when codegen was told to write code although validation failed.
    public var isForced: Bool
    public var startedAt: Date
    public var endedAt: Date?
    public var exitCode: Int?
    public var outcome: RunOutcome
    /// One line about the result, taken from the output.
    public var summary: String?
    public var image: ImageIdentity?
    /// Size of the generated files, for a codegen run that succeeded.
    public var generatedBytes: Int64?
    public var errorCount: Int
    public var warningCount: Int

    public init(
        id: UUID = UUID(), kind: RunKind, command: String, folder: URL, logFile: URL? = nil, sdkVersion: String? = nil,
        sdkCommit: String? = nil, configuration: BuildConfiguration? = nil, isForced: Bool = false, startedAt: Date = Timestamp.now(),
        endedAt: Date? = nil, exitCode: Int? = nil, outcome: RunOutcome = .running, summary: String? = nil, image: ImageIdentity? = nil,
        generatedBytes: Int64? = nil, errorCount: Int = 0, warningCount: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.command = command
        self.folder = folder
        self.logFile = logFile
        self.sdkVersion = sdkVersion
        self.sdkCommit = sdkCommit
        self.configuration = configuration
        self.isForced = isForced
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.exitCode = exitCode
        self.outcome = outcome
        self.summary = summary
        self.image = image
        self.generatedBytes = generatedBytes
        self.errorCount = errorCount
        self.warningCount = warningCount
    }

    public var duration: TimeInterval? { endedAt.map { $0.timeIntervalSince(startedAt) } }

    /// A forced run ends with code 0 even when validation failed, so it is never shown as a plain success.
    public var outcomeTitle: String { isForced && outcome == .succeeded ? "Written despite errors" : outcome.title }
    public var isCleanSuccess: Bool { outcome == .succeeded && !isForced }
}

/// An error or warning found in the output of a tool.
public struct Diagnostic: Sendable, Equatable {
    public enum Severity: String, Codable, Sendable { case error, warning }

    public var severity: Severity
    public var message: String
    /// A source file, or for a codegen error the DLL that it is in.
    public var file: String?
    public var line: Int?
    /// The missing address and the address that refers to it, for a codegen error.
    public var address: String?
    public var callSite: String?
    /// The heading ReXGlue lists the error under, such as UnresolvedCall.
    public var category: String?

    public init(_ severity: Severity, _ message: String, file: String? = nil, line: Int? = nil, address: String? = nil, callSite: String? = nil, category: String? = nil) {
        self.category = category
        self.severity = severity
        self.message = message
        self.file = file
        self.line = line
        self.address = address
        self.callSite = callSite
    }

    public var location: String? {
        let place = address.map { address in callSite.map { "\(address), called from \($0)" } ?? address }
        if let file { return line.map { "\(file):\($0)" } ?? place.map { "\(file), \($0)" } ?? file }
        return place
    }
}

/// What a running tool is doing, as far as it says so itself.
public struct RunActivity: Sendable, Equatable {
    public var operation: String
    /// Set only when the tool prints a count, such as Ninja's [3/9].
    public var step: Int?
    public var totalSteps: Int?

    public init(_ operation: String, step: Int? = nil, totalSteps: Int? = nil) {
        self.operation = operation
        self.step = step
        self.totalSteps = totalSteps
    }
}
