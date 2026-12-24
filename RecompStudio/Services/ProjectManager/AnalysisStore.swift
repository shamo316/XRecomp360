import Foundation

public protocol AnalysisStoring: Sendable {
    func releases(for id: UUID) async throws -> [GameRelease]
    func addRelease(_ name: String, mainName: String?, source: GameSource, entrypoint: String, for id: UUID, progress: HashProgressHandler?) async throws
    func removeRelease(_ release: Int64, for id: UUID) async throws
    func addModule(_ name: String, guestPath: String, filePath: String, for id: UUID) async throws
    func removeModule(_ module: Int64, for id: UUID) async throws
    @discardableResult func saveInfo(_ info: ExecutableInfo, module: Int64, for id: UUID) async throws -> Int64
    @discardableResult func saveFunctions(_ batch: FunctionBatch, module: Int64, for id: UUID) async throws -> Int64

    func functions(module: Int64, for id: UUID) async throws -> [GameFunction]
    func callers(of address: UInt32, module: Int64, for id: UUID) async throws -> [UInt32]
    func callees(of address: UInt32, module: Int64, for id: UUID) async throws -> [UInt32]

    func hints(module: Int64, for id: UUID) async throws -> [FunctionHint]
    func saveHints(_ hints: [FunctionHint], module: Int64, for id: UUID) async throws
    func removeHint(_ address: UInt32, module: Int64, for id: UUID) async throws
    func applyProfile(_ profile: GameProfile, hints: [FunctionHint], module: Int64, for id: UUID) async throws
    func appliedProfiles(module: Int64, for id: UUID) async throws -> [GameProfile]
    func removeProfile(_ name: String, module: Int64, for id: UUID) async throws

    func addHook(_ hook: HookRecord, for id: UUID) async throws
    func removeHook(_ name: String, module: Int64, for id: UUID) async throws
    func hooks(for id: UUID) async throws -> [HookRecord]

    func notes(for id: UUID) async throws -> [Subject: String]
    func setNote(_ text: String, on subject: Subject, for id: UUID) async throws
    func evidence(for id: UUID) async throws -> [Evidence]
    func addEvidence(_ draft: EvidenceDraft, on subject: Subject, codeDigest: String?, for id: UUID) async throws
    func removeEvidence(_ evidence: Int64, for id: UUID) async throws
    func importsTestedElsewhere(than id: UUID) async throws -> [String: [String]]
}

extension ProjectStore {
    public func releases(for id: UUID) throws -> [GameRelease] {
        let database = try database(id)
        return try database.releases(project: database.load().project)
    }

    /// `mainName` names the release that was there first, when the project had only one until now.
    public func addRelease(_ name: String, mainName: String?, source: GameSource, entrypoint: String, for id: UUID, progress: HashProgressHandler?) async throws {
        var project = try load(id)
        guard project.gameSource != nil, project.entrypointPath != nil else {
            throw AppError(title: "The project has no game yet", explanation: "Another release needs a first one to go with.", suggestion: "Choose the game on the Dashboard.")
        }
        let database = try database(id), existing = try database.releases(project: project)
        let main = mainName ?? existing.first { $0.isMain }?.name ?? "main"
        try ReleaseNaming.check([main] + existing.filter { !$0.isMain }.map(\.name) + [name])
        guard !existing.contains(where: { $0.modules.contains(where: \.isDLL) }) else {
            throw AppError(title: "This project has extra modules", explanation: "ReXGlue cannot build several releases and DLL modules in one project.", suggestion: "Create another project for the other release.")
        }
        guard !existing.contains(where: { $0.source?.url.path == source.url.path && $0.entrypointPath == entrypoint }) else {
            throw AppError(title: "This release is already in the project", explanation: "\(source.url.path) is used by one of its releases.", suggestion: "Choose the files of another release.")
        }
        try PathValidator.checkSeparate(project.folder, role: "project folder", from: source.url)
        try PathValidator.checkSeparate(project.rexFolder, role: "output folder", from: source.url)
        project.gameSource = source
        project.entrypointPath = entrypoint
        try validateEntrypoint(project)
        guard let file = try await record(project, progress: progress) else { return }
        if let mainName { try database.renameMainRelease(mainName) }
        try database.addRelease(name: name, source: source, entrypoint: entrypoint, file: file)
        try database.addEvent(projectID: id, level: .info, message: "Added the release “\(name)” from \(source.url.path)")
    }

    public func removeRelease(_ release: Int64, for id: UUID) throws {
        let database = try database(id)
        try database.removeRelease(release)
        try database.addEvent(projectID: id, level: .info, message: "Removed a release from the project. Its game files were not changed.")
    }

    public func addModule(_ name: String, guestPath: String, filePath: String, for id: UUID) throws {
        let database = try database(id), releases = try database.releases(project: database.load().project)
        guard releases.count == 1 else {
            throw AppError(title: "This project has several releases", explanation: "ReXGlue cannot build several releases and DLL modules in one project.", suggestion: "Create a project for one release and add the module there.")
        }
        guard name.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*/) != nil, !releases[0].modules.contains(where: { $0.name.lowercased() == name.lowercased() || $0.filePath == filePath }) else {
            throw AppError(title: "The module cannot be added", explanation: "“\(name)” is not a valid name, or the module is already in the project.", suggestion: "Use a new name with the letters A to Z, digits and _.")
        }
        try database.addModule(name: name, guestPath: guestPath, filePath: filePath)
        try database.addEvent(projectID: id, level: .info, message: "Added the module \(filePath)")
    }

    public func removeModule(_ module: Int64, for id: UUID) throws { try database(id).removeModule(module) }
    @discardableResult public func saveInfo(_ info: ExecutableInfo, module: Int64, for id: UUID) throws -> Int64 { try database(id).save(info, module: module) }
    @discardableResult public func saveFunctions(_ batch: FunctionBatch, module: Int64, for id: UUID) throws -> Int64 { try database(id).save(batch, module: module) }

    public func functions(module: Int64, for id: UUID) throws -> [GameFunction] { try database(id).functions(module: module) }
    public func callers(of address: UInt32, module: Int64, for id: UUID) throws -> [UInt32] { try database(id).callers(of: address, module: module) }
    public func callees(of address: UInt32, module: Int64, for id: UUID) throws -> [UInt32] { try database(id).callees(of: address, module: module) }

    public func hints(module: Int64, for id: UUID) throws -> [FunctionHint] { try database(id).hints(module: module) }

    public func saveHints(_ hints: [FunctionHint], module: Int64, for id: UUID) throws {
        try HintChecker.check(hints)
        try database(id).save(hints, module: module)
    }

    public func removeHint(_ address: UInt32, module: Int64, for id: UUID) throws { try database(id).removeHint(address, module: module) }

    public func applyProfile(_ profile: GameProfile, hints: [FunctionHint], module: Int64, for id: UUID) throws {
        try HintChecker.check(hints)
        let database = try database(id)
        guard let info = try database.releases(project: database.load().project).flatMap(\.modules).first(where: { $0.id == module })?.info, profile.matches(info) else {
            throw AppError(title: "The profile is for another executable", explanation: "“\(profile.name)” does not match this game exactly.", suggestion: "Use it only with the release it was made for.")
        }
        try database.apply(profile, hints: hints, json: String(decoding: profile.data(), as: UTF8.self), module: module)
        try database.addEvent(projectID: id, level: .info, message: "Applied the profile “\(profile.name)” with \(hints.count) function hints")
    }

    public func appliedProfiles(module: Int64, for id: UUID) throws -> [GameProfile] { try database(id).appliedProfiles(module: module) }

    public func removeProfile(_ name: String, module: Int64, for id: UUID) throws {
        let database = try database(id)
        try database.removeProfile(name, module: module)
        try database.addEvent(projectID: id, level: .info, message: "Removed the profile “\(name)”")
    }

    public func addHook(_ hook: HookRecord, for id: UUID) throws {
        let database = try database(id)
        try database.add(hook)
        try database.addEvent(projectID: id, level: .info, message: "Added a hook for \(hook.name) at \(hook.address.hexAddress)")
    }

    public func removeHook(_ name: String, module: Int64, for id: UUID) throws { try database(id).removeHook(name, module: module) }
    public func hooks(for id: UUID) throws -> [HookRecord] { try database(id).hooks() }

    public func notes(for id: UUID) throws -> [Subject: String] { try database(id).notes() }

    public func setNote(_ text: String, on subject: Subject, for id: UUID) throws {
        try database(id).setNote(text.trimmingCharacters(in: .whitespacesAndNewlines), for: subject)
    }

    public func evidence(for id: UUID) throws -> [Evidence] { try database(id).evidence() }

    /// A result is about a program that was built, so there has to be a build.
    public func addEvidence(_ draft: EvidenceDraft, on subject: Subject, codeDigest: String?, for id: UUID) throws {
        let database = try database(id)
        guard !draft.method.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError(title: "Say how it was tested", explanation: "A test result needs a method that somebody else can repeat.", suggestion: "Describe what you ran and what you looked at.")
        }
        guard let build = try database.runs(limit: 500).first(where: { $0.kind == .build && $0.outcome == .succeeded }) else {
            throw AppError(title: "There is no build to test", explanation: "No build of this project has succeeded in XRecomp360.", suggestion: "Build the project first.")
        }
        try database.add(draft, for: subject, sdkVersion: build.sdkVersion, build: build.id, codeDigest: codeDigest)
        try database.addEvent(projectID: id, level: draft.passed ? .info : .warning, message: "Recorded a \(draft.passed ? "passed" : "failed") test for \(subject.key)")
    }

    public func removeEvidence(_ evidence: Int64, for id: UUID) throws { try database(id).removeEvidence(evidence) }

    /// Console functions with a passed test in other projects, with the names of those projects. This is only a hint.
    public func importsTestedElsewhere(than id: UUID) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for entry in try library().entries() where entry.id != id {
            guard let evidence = try? ProjectDatabase(folder: entry.folder, create: false).evidence() else { continue }
            var latest: [String: Bool] = [:]
            for item in evidence where item.subject.kind == .import { latest[item.subject.key] = item.passed }
            for (name, passed) in latest where passed { result[name, default: []].append(entry.displayName) }
        }
        return result
    }
}

/// The rules of `[variant.<name>]` in the ReXGlue manifest.
public enum ReleaseNaming {
    static let refused: Set<String> = ["linux", "unix", "i386", "sun", "sparc", "mips", "vax", "near", "far", "small", "interface"]

    public static func check(_ names: [String]) throws {
        func fail(_ explanation: String) -> AppError {
            AppError(title: "The release name cannot be used", explanation: explanation, suggestion: "Use a short name such as europe or japan, with the letters a to z and digits.")
        }
        guard names.count <= 8 else { throw fail("ReXGlue builds at most eight releases in one project.") }
        for (index, name) in names.enumerated() {
            guard name.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*/) != nil, !refused.contains(name.lowercased()) else { throw fail("ReXGlue does not accept “\(name)”.") }
            for other in names[..<index] {
                let (a, b) = (name.lowercased(), other.lowercased())
                guard a != b, !a.hasPrefix(b + "_"), !b.hasPrefix(a + "_") else { throw fail("“\(name)” and “\(other)” are too similar for ReXGlue.") }
            }
        }
    }
}

public enum HintChecker {
    private static let keywords: Set<String> = [
        "main", "original", "ctx", "base", "xstart", "auto", "bool", "break", "case", "catch", "char", "class", "const", "continue", "default", "delete", "do", "double", "else", "enum", "explicit",
        "export", "extern", "false", "float", "for", "friend", "goto", "if", "inline", "int", "long", "mutable", "namespace", "new", "operator", "private", "protected", "public", "register", "requires",
        "return", "short", "signed", "sizeof", "static", "struct", "switch", "template", "this", "throw", "true", "try", "typedef", "typename", "union", "unsigned", "using", "virtual", "void", "volatile", "while",
        "u8", "u16", "u32", "u64", "f32", "f64",
    ]

    public static func check(_ hints: [FunctionHint]) throws {
        for hint in hints {
            guard hint.address != 0, hint.address % 4 == 0 else {
                throw AppError(title: "The address is not valid", explanation: "\(hint.address.hexAddress) is not the start of an instruction. Addresses are multiples of 4.", suggestion: "Check the address.")
            }
            if let name = hint.name, name.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) == nil || name.hasPrefix("__") || name.hasPrefix("sub_") {
                throw AppError(title: "The function name is not valid", explanation: "“\(name)” cannot be the name of a function in C++, or it has a form that ReXGlue uses itself.", suggestion: "Use letters, digits and _, and do not start with sub_ or two underscores.")
            }
            // Generated functions have C names, so a name of the system's own library would clash when the program is linked.
            if let name = hint.name, keywords.contains(name) || dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) != nil {
                throw AppError(title: "The function name is taken", explanation: "“\(name)” is already a word of C++ or a function of macOS.", suggestion: "Add something to it, such as game_\(name).")
            }
            if let size = hint.size, size <= 0 || size % 4 != 0 {
                throw AppError(title: "The size is not valid", explanation: "\(size) bytes is not a whole number of instructions.", suggestion: "Enter a multiple of 4, or leave it empty.")
            }
        }
        let names = hints.compactMap(\.name)
        if Set(names).count != names.count {
            throw AppError(title: "A function name is used twice", explanation: "Every name belongs to one function.", suggestion: "Choose another name.")
        }
    }
}
