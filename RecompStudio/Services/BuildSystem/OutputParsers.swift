import Foundation

/// Reads the output of one kind of tool, line by line. Lines it does not know are ignored, never guessed at.
public protocol OutputParser: Sendable {
    mutating func read(_ line: OutputLine)
    var activity: RunActivity? { get }
    var diagnostics: [Diagnostic] { get }
    var summary: String? { get }
    var image: ImageIdentity? { get }
}

public extension OutputParser {
    var image: ImageIdentity? { nil }
}

/// The output of `rexglue`. The text differs between releases, so each known release is listed.
/// Source for 0.15 and 0.16, which write the same: `src/rexglue/ui/progress.cpp`, `src/codegen/analyze.cpp` and `codegen_command.cpp`.
public struct ReXGlueOutputParser: OutputParser {
    public static func knows(version: String) -> Bool { ["0.15.", "0.16."].contains { version.hasPrefix($0) } }

    public private(set) var activity: RunActivity?
    public private(set) var diagnostics: [Diagnostic] = []
    public private(set) var summary: String?
    public private(set) var image: ImageIdentity?

    private let isKnown: Bool
    private var inErrorReport = false
    private var category: String?
    private var previousLine = ""
    /// The executable that ReXGlue works on. Errors name it only when it is not the main one. That one can be missing here when it is up to date.
    private var binary: String?
    private var firstBinary: String?

    public init(sdkVersion: String) {
        isKnown = Self.knows(version: sdkVersion)
        if !isKnown { activity = RunActivity("Running") }
    }

    public mutating func read(_ line: OutputLine) {
        guard isKnown else {
            summary = "XRecomp360 cannot read the output of this ReXGlue version. See the log."
            return
        }
        let text = line.text
        defer { if !text.trimmingCharacters(in: .whitespaces).isEmpty { previousLine = text } }

        if let match = text.wholeMatch(of: /\ \ phase  (.+): (.+)/) {
            activity = RunActivity("\(match.1): \(match.2)")
            binary = String(match.1)
            firstBinary = firstBinary ?? binary
        } else if let match = text.wholeMatch(of: /\ \ start  (.+)/) {
            activity = RunActivity(String(match.1))
        } else if text.hasPrefix("Codegen summary: ") {
            summary = String(text.dropFirst("Codegen summary: ".count))
        } else if text.hasPrefix("Failed: ") {
            summary = String(text.dropFirst("Failed: ".count))
            // An analysis error is already listed on its own, so the closing line would repeat it.
            if diagnostics.allSatisfy({ $0.severity != .error }) { diagnostics.append(Diagnostic(.error, summary ?? text)) }
        } else if text == "=== ANALYSIS ERRORS ===" {
            inErrorReport = true
        } else if inErrorReport, text.wholeMatch(of: /Total: \d+ errors/) != nil {
            inErrorReport = false
        } else if inErrorReport, let match = text.wholeMatch(of: /(\w+) \(\d+\):/) {
            category = String(match.1)
        } else if inErrorReport, let match = text.wholeMatch(of: /\ \ (0x[0-9A-F]{8})(?: from (0x[0-9A-F]{8}))?: (.+)/) {
            diagnostics.append(Diagnostic(.error, String(match.3), file: binary == image?.name ?? firstBinary ? nil : binary, address: String(match.1), callSite: match.2.map(String.init), category: category))
        } else if let match = text.wholeMatch(of: /\ \ (Title ID|Media ID|Version): +(\S+)/) {
            readIdentity(String(match.1), String(match.2))
        }
    }

    /// The name of the binary is the line above its title ID. The first binary is the main executable.
    private mutating func readIdentity(_ key: String, _ value: String) {
        if key == "Title ID" {
            guard image == nil else { return }
            image = ImageIdentity(name: previousLine.trimmingCharacters(in: .whitespaces), titleID: value)
        } else if key == "Media ID", image?.mediaID == nil {
            image?.mediaID = value
        } else if key == "Version", image?.version == nil {
            image?.version = value
        }
    }
}

/// The output of CMake while it configures, and of Ninja and the compilers while they build.
public struct BuildOutputParser: OutputParser {
    public static let diagnosticLimit = 500

    public private(set) var activity: RunActivity?
    public private(set) var diagnostics: [Diagnostic] = []
    public private(set) var summary: String?
    /// The folder CMake took ReXGlue from.
    public private(set) var sdkFolder: String?

    private var cmakeMessage: Diagnostic?
    private var messageSource = OutputLine.Source.stderr
    private var isInUndefinedSymbols = false

    public init() {}

    public mutating func read(_ line: OutputLine) {
        let text = line.text
        // The two streams mix, so only lines of the same stream can continue a message.
        if cmakeMessage != nil, line.source == messageSource, readCMakeMessage(text) { return }

        if let match = text.wholeMatch(of: /\[(\d+)\/(\d+)\] (.+)/) {
            isInUndefinedSymbols = false
            activity = RunActivity(Self.shortened(String(match.3)), step: Int(match.1), totalSteps: Int(match.2))
        } else if let match = text.wholeMatch(of: /-- Found ReXGlue SDK \S+ at \((.+)\)/) {
            sdkFolder = String(match.1)
        } else if let match = text.wholeMatch(of: /(.+?):(\d+):(?:\d+:)? (fatal error|error|warning): (.+)/) {
            add(Diagnostic(match.3 == "warning" ? .warning : .error, String(match.4), file: String(match.1), line: Int(match.2)))
        } else if let match = text.wholeMatch(of: /CMake (Error|Warning)(?: \(.+?\))?(?: at (.+?):(\d+) \(.*\))?(?: in (.+?))?:(.*)/) {
            finishCMakeMessage()
            messageSource = line.source
            cmakeMessage = Diagnostic(match.1 == "Error" ? .error : .warning, match.5.trimmingCharacters(in: .whitespaces),
                                      file: (match.2 ?? match.4).map(String.init), line: match.3.flatMap { Int($0) })
        } else if text.hasPrefix("Undefined symbols for architecture") {
            isInUndefinedSymbols = true
        } else if isInUndefinedSymbols, let match = text.wholeMatch(of: /\ \ "(.+)", referenced from:/) {
            add(Diagnostic(.error, "Undefined symbol: \(match.1)"))
        } else if let match = text.wholeMatch(of: /ld: (warning: )?(.+)/) {
            isInUndefinedSymbols = false
            if !match.2.hasPrefix("symbol(s) not found") { add(Diagnostic(match.1 == nil ? .error : .warning, String(match.2))) }
        } else if let match = text.wholeMatch(of: /ninja: error: (.+)/) {
            // Ninja says this after a cancel, which is not a problem of the project.
            if !match.1.hasSuffix("interrupted by user") { add(Diagnostic(.error, String(match.1))) }
        } else if let match = text.wholeMatch(of: /\ \ (0x[0-9A-F]{8}) from (0x[0-9A-F]{8}): (.+)/) {
            // The build runs codegen as its first step.
            add(Diagnostic(.error, String(match.3), address: String(match.1), callSite: String(match.2)))
        } else if text.hasPrefix("Failed: ") {
            add(Diagnostic(.error, "Code generation inside the build failed. " + text.dropFirst("Failed: ".count)))
        } else if text.hasPrefix("ninja: no work to do") {
            summary = "Everything was up to date"
        } else if text.hasPrefix("ninja: build stopped") {
            summary = String(text.dropFirst("ninja: ".count))
        }
    }

    /// Call this after the last line.
    public mutating func finish() { finishCMakeMessage() }

    /// The text of a CMake message is indented and can have empty lines between its paragraphs.
    private mutating func readCMakeMessage(_ text: String) -> Bool {
        if text.hasPrefix("  ") {
            let part = text.trimmingCharacters(in: .whitespaces)
            if cmakeMessage?.message.isEmpty == true { cmakeMessage?.message = part } else { cmakeMessage?.message += " " + part }
            return true
        }
        if text.isEmpty { return true }
        finishCMakeMessage()
        return false
    }

    private mutating func finishCMakeMessage() {
        guard let message = cmakeMessage else { return }
        cmakeMessage = nil
        // CMake prints an unused variable warning when a preset sets a C option in a C++ project.
        if message.severity == .error || !message.message.hasPrefix("Manually-specified variables were not used") { add(message) }
    }

    private mutating func add(_ diagnostic: Diagnostic) {
        if diagnostics.count < Self.diagnosticLimit, !diagnostics.contains(diagnostic) { diagnostics.append(diagnostic) }
    }

    /// "Building CXX object a/b/c.cpp.o" becomes "Building CXX object c.cpp.o".
    private static func shortened(_ step: String) -> String {
        guard let match = step.wholeMatch(of: /(Building \S+ object )(.+)/) else { return step }
        return match.1 + (String(match.2) as NSString).lastPathComponent
    }
}
