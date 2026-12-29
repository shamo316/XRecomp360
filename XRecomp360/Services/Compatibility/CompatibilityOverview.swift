import Foundation

/// One console function that the game imports.
public struct ImportUse: Identifiable, Sendable, Equatable {
    public var library: String
    public var ordinal: Int
    /// The library and ordinal when the SDK has no name for it.
    public var name: String
    public var state: ExportState
    public var category: CompatibilityCategory
    /// The source file in the SDK.
    public var sdkFile: String?
    public var isVariable: Bool
    /// Release or module names.
    public var modules: [String]
    /// Functions with a direct call. `nil` when the function list is not there yet.
    public var callers: Int?
    public var implementation: HookSite?
    public var isMissing: Bool
    public var evidence: [Evidence]
    /// The latest result for the SDK release and implementation in use.
    public var testPassed: Bool?
    public var note: String?
    /// Projects with a passed test. This is a hint and never counts as a test here.
    public var testedElsewhere: [String]

    public var id: String { "\(library)/\(ordinal)" }
}

public enum CategoryStatus: Sendable, Equatable {
    /// No executable has been read yet.
    case unknown
    case notUsed
    case failed
    case needsWork
    /// The SDK has code for everything the game imports, and nobody tested it.
    case untested
    case tested

    public var title: String {
        switch self {
        case .unknown: "Unknown"
        case .notUsed: "No imports found"
        case .failed: "Failed test"
        case .needsWork: "Functions missing"
        case .untested: "Not tested"
        case .tested: "Test passed"
        }
    }
}

public struct CategoryReport: Identifiable, Sendable, Equatable {
    public var category: CompatibilityCategory
    public var status: CategoryStatus
    public var imports: [ImportUse]
    public var evidence: [Evidence]
    public var limitations: String?
    public var note: String?

    public var id: CompatibilityCategory { category }
    public var missing: [ImportUse] { imports.filter(\.isMissing) }
    /// The SDK or the project has code for these. That does not mean that they were tested.
    public var withCode: [ImportUse] { imports.filter { !$0.isMissing && $0.state != .unknown } }
}

public enum CompatibilityOverview {
    /// `callers` counts the functions that call each import, over all modules.
    public static func make(_ facts: ProjectFacts, callers: [String: Int]?, elsewhere: [String: [String]] = [:]) -> [CategoryReport] {
        let several = facts.releases.count > 1
        var uses: [String: ImportUse] = [:]
        var wasRead = false
        for release in facts.releases {
            for module in release.modules {
                guard let info = module.info else { continue }
                wasRead = true
                let title = several ? release.name : module.name
                for library in info.imports where library.isKernel {
                    for item in library.functions {
                        let name = item.name ?? "\(library.library) #\(item.ordinal)"
                        let id = "\(library.library)/\(item.ordinal)"
                        if uses[id] != nil {
                            if uses[id]?.modules.contains(title) == false { uses[id]?.modules.append(title) }
                            continue
                        }
                        let entry = facts.exports?[name], subject = Subject.import(name), tests = facts.evidence[subject] ?? []
                        uses[id] = ImportUse(
                            library: library.library, ordinal: item.ordinal, name: name, state: facts.exports == nil ? .unknown : entry?.state ?? .missing,
                            category: entry?.category ?? (library.library.lowercased().hasPrefix("xam") ? .xam : .kernel), sdkFile: entry?.file, isVariable: item.variable, modules: [title],
                            callers: callers.map { $0[name] ?? 0 }, implementation: facts.hooks.exports[name], isMissing: facts.isMissing(name), evidence: tests,
                            testPassed: ProjectFacts.result(tests, for: facts.importDigest(name)), note: facts.notes[subject], testedElsewhere: elsewhere[name] ?? []
                        )
                    }
                }
            }
        }
        let grouped = Dictionary(grouping: uses.values, by: \.category)
        return CompatibilityCategory.allCases.map { category in
            let imports = (grouped[category] ?? []).sorted { $0.name < $1.name }
            let tests = facts.evidence[.category(category)] ?? []
            let passed = ProjectFacts.result(tests, for: facts.sdkVersion ?? "")
            let status: CategoryStatus = if !wasRead { .unknown }
                else if passed == false || imports.contains(where: { $0.testPassed == false }) { .failed }
                else if imports.contains(where: \.isMissing) { .needsWork }
                else if passed == true { .tested }
                else if imports.isEmpty { .notUsed }
                else if facts.exports == nil { .unknown }
                else { .untested }
            return CategoryReport(category: category, status: status, imports: imports, evidence: tests, limitations: facts.notes[.limitation(category)], note: facts.notes[.category(category)])
        }
    }
}
