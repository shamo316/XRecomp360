import Foundation

/// The facts that decide the status of a function. Each comes from generated code, a run, the sources or a recorded test.
public struct FunctionFacts: Sendable, Equatable {
    public var hasBody = false
    /// ReXGlue reported an error for it, or left a call in it unresolved.
    public var hasAnalysisError = false
    public var hasUntranslatedCode = false
    /// It calls a console function that is a stub or is not in the SDK, and that the project does not implement.
    public var usesMissingImport = false
    public var isHooked = false
    /// The hook also runs the generated code.
    public var hookCallsOriginal = false
    /// The last build succeeded after the code of the function was written.
    public var isInLastBuild = false
    public var hasCompileError = false
    /// The latest test of exactly this code. `nil` when there is none.
    public var testPassed: Bool?

    public init() {}
}

public enum FunctionStatusRules {
    /// Compiled never adds Tested. Only a recorded, passed test does.
    public static func statuses(_ facts: FunctionFacts) -> Set<FunctionStatus> {
        var result: Set<FunctionStatus> = [.discovered]
        if !facts.hasAnalysisError { result.insert(.analyzed) }
        if facts.hasBody { result.insert(.generated) }
        let runsGeneratedCode = !facts.isHooked || facts.hookCallsOriginal
        if runsGeneratedCode, facts.hasAnalysisError || facts.hasUntranslatedCode || facts.usesMissingImport { result.insert(.needsImplementation) }
        if facts.isHooked { result.insert(.implemented) }
        if facts.isInLastBuild, !facts.hasCompileError { result.insert(.compiled) }
        if facts.testPassed == true { result.insert(.tested) }
        if facts.hasCompileError || facts.testPassed == false { result.insert(.failed) }
        return result
    }

    /// The status to show first: a failure, then a test, then what is still to do.
    public static func primary(_ statuses: Set<FunctionStatus>) -> FunctionStatus {
        FunctionStatus.allCases.first(where: statuses.contains) ?? .discovered
    }
}

/// One row of the function table.
public struct FunctionEntry: Identifiable, Sendable, Equatable {
    public var function: GameFunction
    public var statuses: Set<FunctionStatus>
    public var primary: FunctionStatus
    /// What is wrong or missing, in words.
    public var problems: [String]
    public var hook: HookSite?
    public var note: String?
    /// All recorded tests, also those of earlier code.
    public var evidence: [Evidence]
    public var codeDigest: String
    /// The state of the console functions that it calls directly.
    public var importStatus: CategoryStatus

    public var id: UInt32 { function.address }
}

/// Everything the project knows at one moment, joined into rows.
public struct ProjectFacts: Sendable {
    public var releases: [GameRelease]
    public var hooks: HookScanner
    public var exports: SDKExports?
    public var sdkVersion: String?
    public var notes: [Subject: String]
    public var evidence: [Subject: [Evidence]]
    public var lastBuild: ToolRun?
    public var buildProblems: [Diagnostic]
    /// Hooks that were created here and are not in the sources any more.
    public var lostHooks: [HookRecord]

    public func state(ofImport name: String) -> ExportState {
        guard let exports else { return .unknown }
        return exports[name]?.state ?? .missing
    }

    /// An own stub does not count, because it does no more than the stub of the SDK.
    public func isMissing(_ name: String) -> Bool {
        let state = state(ofImport: name)
        return (state == .stub || state == .missing) && hooks.exports[name].map(\.isStub) != false
    }

    public func importDigest(_ name: String) -> String { [sdkVersion ?? "", hooks.exports[name]?.digest ?? ""].joined(separator: "/") }

    /// The latest result for exactly this code. Results for other code do not count.
    public static func result(_ evidence: [Evidence], for digest: String) -> Bool? { evidence.last { $0.codeDigest == digest }?.passed }

    /// `folder` is the generated folder of the module.
    public func entries(_ functions: [GameFunction], module: GameModule, folder: URL) -> [FunctionEntry] {
        var written: [String: Date] = [:]
        func isInBuild(_ url: URL) -> Bool {
            guard let build = lastBuild, build.outcome == .succeeded, let end = build.endedAt else { return false }
            let date = written[url.path] ?? ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantFuture
            written[url.path] = date
            return date <= end
        }
        // Compile errors by the folder and name of their file.
        var errors: [String: [Diagnostic]] = [:]
        if lastBuild?.outcome == .failed {
            for problem in buildProblems where problem.severity == .error && problem.line != nil {
                if let file = problem.file { errors[Self.key(file), default: []].append(problem) }
            }
        }
        var middle: [UInt32: HookSite] = [:]
        if !module.isDLL {
            for site in hooks.middle {
                guard let address = site.address, let index = functions.lastIndex(where: { $0.address <= address }), let size = functions[index].byteCount, address < functions[index].address + UInt32(size) else { continue }
                middle[functions[index].address] = site
            }
        }
        var missing: [String: Bool] = [:]
        func isMissingImport(_ name: String) -> Bool {
            if let known = missing[name] { return known }
            missing[name] = isMissing(name)
            return missing[name]!
        }
        var results: [String: Bool?] = [:]
        func importResult(_ name: String) -> Bool? {
            if let known = results[name] { return known }
            let result = Self.result(evidence[.import(name)] ?? [], for: importDigest(name))
            results[name] = .some(result)
            return result
        }

        return functions.map { function in
            var facts = FunctionFacts(), problems: [String] = []
            // The SDK documents hooks for the main executable only.
            let hook = module.isDLL ? nil : hooks.hooks[function.name] ?? middle[function.address]
            facts.hasBody = function.file != nil
            facts.hasAnalysisError = !function.unresolved.isEmpty
            facts.hasUntranslatedCode = !function.untranslated.isEmpty
            let absent = function.imports.filter(isMissingImport)
            facts.usesMissingImport = !absent.isEmpty
            facts.isHooked = hook != nil
            facts.hookCallsOriginal = hook?.callsOriginal ?? false
            if !function.unresolved.isEmpty { problems.append("Unresolved call to \(function.unresolved.joined(separator: ", "))") }
            if !function.untranslated.isEmpty { problems.append("Instructions without a translation: \(Set(function.untranslated).sorted().joined(separator: ", "))") }
            if !absent.isEmpty { problems.append("Calls \(absent.joined(separator: ", ")), which the SDK does not implement") }
            if let file = function.file {
                let url = folder.appending(path: file)
                facts.isInLastBuild = isInBuild(url) && hook.map { isInBuild($0.file) } != false
                if let first = function.firstLine, let last = function.lastLine {
                    for error in errors[Self.key(url.path)] ?? [] where (first...last).contains(error.line ?? 0) {
                        facts.hasCompileError = true
                        problems.append("Compile error: \(error.message)")
                    }
                }
            }
            if let hook {
                // An error after the last hook of a file belongs to that hook.
                let next = hooks.all.filter { $0.file == hook.file && $0.line > hook.line }.map(\.line).min() ?? .max
                for error in errors[Self.key(hook.file.path)] ?? [] where (hook.line..<next).contains(error.line ?? 0) {
                    facts.hasCompileError = true
                    problems.append("Compile error in the hook: \(error.message)")
                }
            }
            let digest = [sdkVersion ?? "", function.digest ?? "", hook?.digest ?? ""].joined(separator: "/")
            let subject = Subject.function(function.address, module: module.id), tests = evidence[subject] ?? []
            facts.testPassed = Self.result(tests, for: digest)
            if facts.testPassed == false, let test = tests.last(where: { $0.codeDigest == digest }) { problems.append("Failed test: \(test.method)") }
            let results = function.imports.map(importResult)
            let importStatus: CategoryStatus = if function.imports.isEmpty { .notUsed }
                else if results.contains(false) { .failed }
                else if exports == nil { .unknown }
                else if !absent.isEmpty { .needsWork }
                else if results.allSatisfy({ $0 == true }) { .tested }
                else { .untested }
            let statuses = FunctionStatusRules.statuses(facts)
            return FunctionEntry(function: function, statuses: statuses, primary: FunctionStatusRules.primary(statuses), problems: problems, hook: hook, note: notes[subject], evidence: tests, codeDigest: digest, importStatus: importStatus)
        }
    }

    private static func key(_ path: String) -> String { (path as NSString).pathComponents.suffix(2).joined(separator: "/") }
}

extension HookScanner {
    var all: [HookSite] { Array(hooks.values) + Array(exports.values) + middle }
}
