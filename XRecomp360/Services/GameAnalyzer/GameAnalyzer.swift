import Foundation

/// Reads the game's executables and the generated code of a project, and joins them with what people recorded.
public actor GameAnalyzer {
    private let store: any ProjectStoring
    private let reader: ExecutableReader
    private let logger: AppLogger

    public init(store: any ProjectStoring, reader: ExecutableReader, logger: AppLogger) {
        self.store = store
        self.reader = reader
        self.logger = logger
    }

    // MARK: Executables

    /// Reads every executable of the project. The original files are opened for reading only.
    public func analyze(_ project: Project, sdk: SDKInstallation) async throws {
        try await requireUnchanged(project)
        for release in try await store.releases(for: project.id) {
            guard let source = release.source, let entrypoint = release.entrypointPath else {
                throw AppError(title: "No game is chosen", explanation: "There is no executable to read.", suggestion: "Choose the game and its executable on the Dashboard.")
            }
            for module in release.modules {
                try Task.checkCancellation()
                let info = try await reader.read(module.filePath ?? entrypoint, in: source, sdk: sdk)
                guard info.isDLL == module.isDLL || !module.isDLL else {
                    throw AppError(title: "The module is not a DLL", explanation: "\(info.path) is a program of its own.", suggestion: "Remove the module from the project.")
                }
                try await store.saveInfo(info, module: module.id, for: project.id)
                logger.info("Analyzer", "Read \(info.path) of “\(project.displayName)”: \(info.sections.count) sections, \(info.imports.reduce(0) { $0 + $1.functions.count }) imports, \(info.exports.count) exports.")
            }
        }
        try await requireUnchanged(project)
        try await store.addEvent("Read the game's executables with \(sdk.label)", level: .info, for: project.id)
    }

    private func requireUnchanged(_ project: Project) async throws {
        switch try await store.checkSource(project.id) {
        case .unchanged: return
        case .notChosen: throw AppError(title: "No game is chosen", explanation: "There is no executable to read.", suggestion: "Choose the game and its executable on the Dashboard.")
        default: throw AppError(title: "The game file needs your attention", explanation: "It is missing, or it is not the file that was recorded.", suggestion: "See the Dashboard, where you can choose the file again or accept the change.")
        }
    }

    /// The name and pictures that the game carries, or `nil` when they cannot be read. No step depends on them.
    public func card(_ source: GameSource, entrypoint: String, sdk: SDKInstallation) async -> GameCard? {
        try? await reader.card(entrypoint, in: source, sdk: sdk)
    }

    /// Which disc of which game a source is.
    public func disc(_ source: GameSource, entrypoint: String, sdk: SDKInstallation) async throws -> GameDisc {
        GameDisc(url: source.url, info: try await reader.read(entrypoint, in: source, sdk: sdk))
    }

    /// Other executables in the game, which can be DLL modules.
    public func otherExecutables(_ project: Project, sdk: SDKInstallation) async throws -> [ExecutableFile] {
        guard let source = project.gameSource else { return [] }
        let known = Set(try await store.releases(for: project.id).flatMap { [$0.entrypointPath].compactMap(\.self) + $0.modules.compactMap(\.filePath) }.map { $0.lowercased() })
        return try await reader.list(source, sdk: sdk).filter { !known.contains($0.path.lowercased()) }
    }

    /// Adds a DLL of the game. It checks that the file is one, and that the game would load it by this path.
    public func addModule(_ file: ExecutableFile, to project: Project, sdk: SDKInstallation) async throws {
        try requireOwnFiles(project)
        guard let source = project.gameSource else { return }
        let info = try await reader.read(file.path, in: source, sdk: sdk)
        guard info.isDLL else {
            throw AppError(title: "This is not a DLL module", explanation: "\(file.path) is a program of its own.", suggestion: "Create another project for it.")
        }
        try await add(file, info, to: project)
    }

    /// The program files of the game besides its main executable.
    public struct OtherPrograms: Sendable, Equatable {
        /// Programs of their own, such as one for multiplayer.
        public var programs: [String] = []
        public var unreadable: [String] = []
    }

    /// Adds every DLL of the game, because a game can load one by a name that nothing else shows. It says which other program files there are.
    public func addAllModules(to project: Project, sdk: SDKInstallation) async throws -> OtherPrograms {
        try requireOwnFiles(project)
        var result = OtherPrograms()
        guard let source = project.gameSource else { return result }
        // The folder $SystemUpdate belongs to the console, not to the game.
        for file in try await otherExecutables(project, sdk: sdk).filter({ !$0.path.hasPrefix("$") }).sorted(by: { $0.path < $1.path }) {
            try Task.checkCancellation()
            let info: ExecutableInfo
            do { info = try await reader.read(file.path, in: source, sdk: sdk) } catch is CancellationError { throw CancellationError() } catch {
                result.unreadable.append(file.path)
                continue
            }
            if info.isDLL { try await add(file, info, to: project) } else { result.programs.append(file.path) }
        }
        return result
    }

    private func add(_ file: ExecutableFile, _ info: ExecutableInfo, to project: Project) async throws {
        let base = ((file.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        var name = String(base.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        if name.first?.isLetter != true { name = "module_" + name }
        if name == "default" { name = "default_dll" }
        // Two folders of the game can hold files of the same name.
        let taken = Set(try await store.releases(for: project.id).flatMap(\.modules).map { $0.name.lowercased() })
        if taken.contains(name) { name = (2...).lazy.map { "\(name)_\($0)" }.first { !taken.contains($0) } ?? name }
        try await store.addModule(name, guestPath: "game:\\" + file.path.replacingOccurrences(of: "/", with: "\\"), filePath: file.path, for: project.id)
        if let module = try await store.releases(for: project.id).first?.modules.first(where: { $0.filePath == file.path }) { try await store.saveInfo(info, module: module.id, for: project.id) }
    }

    /// Adds another release of the same game. Releases with the same code are refused, because one is enough for them.
    public func addRelease(_ name: String, mainName: String?, source: GameSource, entrypoint: String, to project: Project, sdk: SDKInstallation, progress: HashProgressHandler? = nil) async throws {
        try requireOwnFiles(project)
        let info = try await reader.read(entrypoint, in: source, sdk: sdk)
        guard info.sectionDigest != nil else {
            throw AppError(title: "The release cannot be told apart", explanation: "\(info.path) has no section digest, and ReXGlue recognises a release by it.", suggestion: "Create another project for this executable.")
        }
        let releases = try await store.releases(for: project.id)
        guard let main = releases.first?.modules.first?.info else {
            throw AppError(title: "Analyze the game first", explanation: "The first release has not been read yet, so the two cannot be compared.", suggestion: "Choose Analyze on the Game Analyzer page.")
        }
        guard main.sectionDigest != nil else {
            throw AppError(title: "The first release cannot be told apart", explanation: "\(main.path) has no section digest, and ReXGlue recognises a release by it.", suggestion: "Create another project for the other release.")
        }
        for release in releases where release.modules.first?.info?.codeIdentity == info.codeIdentity {
            throw AppError(title: "Both releases have the same code", explanation: "This executable holds the same code as “\(release.name)”.", suggestion: "One of them is enough. The program that ReXGlue builds runs with the files of both.")
        }
        if let first = main.titleID, let other = info.titleID, first != other {
            throw AppError(title: "This is another game", explanation: "Its title ID is \(other), and this project is for \(first).", suggestion: "Create a new project for it.")
        }
        try await store.addRelease(name, mainName: mainName, source: source, entrypoint: entrypoint, for: project.id, progress: progress)
        if let module = try await store.releases(for: project.id).first(where: { $0.name == name })?.modules.first { try await store.saveInfo(info, module: module.id, for: project.id) }
    }

    /// XRecomp360 manages the manifest of projects it created. It does not edit an imported one.
    public nonisolated func requireOwnFiles(_ project: Project) throws {
        guard project.origin == .created else {
            throw AppError(title: "This changes the ReXGlue manifest", explanation: "XRecomp360 does not edit the manifest of an imported project.", suggestion: "Change the manifest in \(project.rexFolder.path) yourself, or create a project from the game.")
        }
    }

    // MARK: Functions

    public nonisolated static func generatedFolder(_ project: Project, release: GameRelease, module: GameModule, releases: [GameRelease]) -> URL {
        let several = (try? Recompiler.manifest(of: project)).flatMap { $0 }.map { (try? ProjectFiles.isForReleases($0, releases)) == true } ?? (releases.count > 1)
        return project.rexFolder.appending(path: ProjectFiles.generatedPath(release, module, several: several), directoryHint: .isDirectory)
    }

    /// Reads what is missing: executables that were not read yet, and function lists of code that ReXGlue wrote since the last time.
    public func update(_ project: Project, sdk: SDKInstallation?) async throws {
        if let sdk, project.gameSource != nil, project.entrypointPath != nil, try await store.releases(for: project.id).contains(where: { $0.modules.contains { $0.info == nil } }) {
            try await analyze(project, sdk: sdk)
        }
        try await importFunctions(project)
    }

    /// Reads the function lists again where the generated code changed. A module has to be read first, so that the two can be compared. It returns the modules that were read.
    @discardableResult
    public func importFunctions(_ project: Project) async throws -> [String] {
        let releases = try await store.releases(for: project.id)
        guard let manifest = try Recompiler.manifest(of: project) else { return [] }
        let several = try ProjectFiles.isForReleases(manifest, releases), version = try RexManifestReader.read(manifest).sdkVersion ?? project.sdkVersion
        var done: [String] = []
        for release in releases {
            for module in release.modules {
                let folder = project.rexFolder.appending(path: ProjectFiles.generatedPath(release, module, several: several), directoryHint: .isDirectory)
                guard let stamp = FunctionImporter.stamp(of: folder), stamp != module.functions?.stamp else { continue }
                let batch = try await FunctionImporter.read(folder, prefix: several ? release.name + "_" : "", sdkVersion: version)
                // The code can be from before the game file was changed. Its addresses would be wrong for the file in use now.
                guard let info = module.info else { continue }
                if let known = info.sectionDigest, let written = batch.codeIdentity, known != written {
                    logger.warning("Analyzer", "The generated code in \(folder.path) is from another executable, so its functions were not read. Generate the code again.")
                    continue
                }
                try await store.saveFunctions(batch, module: module.id, for: project.id)
                logger.info("Analyzer", "Read \(batch.functions.count) functions from \(folder.path). Codegen counted \(batch.reported).")
                done.append(several ? release.name : module.name)
            }
        }
        return done
    }

    public func facts(_ project: Project) async throws -> ProjectFacts {
        let id = project.id
        let hooks = HookScanner(sources: project.rexFolder.appending(path: "src", directoryHint: .isDirectory))
        let build = try await store.runs(for: id, limit: 500).first { $0.kind == .build && ($0.outcome == .succeeded || $0.outcome == .failed) }
        let problems = if let build, build.outcome == .failed { try await store.diagnostics(run: build.id, project: id) } else { [Diagnostic]() }
        let names = Set(hooks.hooks.keys).union(hooks.middle.map(\.name))
        return ProjectFacts(
            releases: try await store.releases(for: id), hooks: hooks, exports: SDKExports.load(version: project.sdkVersion, commit: project.sdkCommit), sdkVersion: project.sdkVersion,
            notes: try await store.notes(for: id), evidence: Dictionary(grouping: try await store.evidence(for: id), by: \.subject), lastBuild: build, buildProblems: problems,
            lostHooks: try await store.hooks(for: id).filter { !names.contains($0.name) }
        )
    }

    public func entries(_ project: Project, module: GameModule, facts: ProjectFacts) async throws -> [FunctionEntry] {
        guard module.functions != nil, let release = facts.releases.first(where: { $0.id == module.releaseID }) else { return [] }
        return facts.entries(try await store.functions(module: module.id, for: project.id), module: module, folder: Self.generatedFolder(project, release: release, module: module, releases: facts.releases))
    }

    /// Everything the pages show, from one moment.
    public func snapshot(_ project: Project) async throws -> AnalysisSnapshot {
        let facts = try await facts(project)
        var entries: [Int64: [FunctionEntry]] = [:], callers: [String: Int]?, hints: [Int64: [FunctionHint]] = [:], profiles: [Int64: [GameProfile]] = [:]
        for module in facts.releases.flatMap(\.modules) {
            try Task.checkCancellation()
            hints[module.id] = try await store.hints(module: module.id, for: project.id)
            profiles[module.id] = try await store.appliedProfiles(module: module.id, for: project.id)
            guard module.functions != nil else { continue }
            let rows = try await self.entries(project, module: module, facts: facts)
            entries[module.id] = rows
            callers = callers ?? [:]
            for row in rows { for name in row.function.imports { callers![name, default: 0] += 1 } }
        }
        let categories = CompatibilityOverview.make(facts, callers: callers, elsewhere: try await store.importsTestedElsewhere(than: project.id))
        return AnalysisSnapshot(project: project, facts: facts, entries: entries, categories: categories, hints: hints, profiles: profiles)
    }

    // MARK: Hooks

    /// Writes a hook into the project's hook file and links it to the function. ReXGlue never writes to that file.
    ///
    /// `name` gives the function a name of its own first. The name reaches the generated code with the next codegen.
    @discardableResult
    public func createHook(_ template: HookTemplate, for function: GameFunction, name: String?, value: UInt32 = 0, at address: UInt32? = nil, module: GameModule, project: Project) async throws -> URL {
        guard project.origin == .created || project.allowsImportWrites else {
            throw AppError(title: "The imported project is read only", explanation: "A hook is written into \(project.rexFolder.path).", suggestion: "Allow this on the Recompiler page.")
        }
        guard !module.isDLL else {
            throw AppError(title: "Hooks work in the main executable only", explanation: "The ReXGlue documentation describes no way to hook a function of a DLL module.", suggestion: "Hook a function of the main executable that calls it.")
        }
        let releases = try await store.releases(for: project.id)
        guard let manifest = try Recompiler.manifest(of: project) else {
            throw AppError(title: "The project has no ReXGlue files yet", explanation: "There is no source folder for the hook.", suggestion: "Create the project files on the Recompiler page.")
        }
        let scanner = HookScanner(sources: project.rexFolder.appending(path: "src", directoryHint: .isDirectory))
        var hint: FunctionHint?
        let final: String
        if template == .middle {
            guard try !ProjectFiles.isForReleases(manifest, releases) else {
                throw AppError(title: "This hook needs a named address", explanation: "The project has several releases, and the instruction has another address in each of them.", suggestion: "Hook the whole function, or add the hook yourself with an [addresses] table.")
            }
            guard let address, let size = function.byteCount, address % 4 == 0, address >= function.address, address < function.address + UInt32(size) else {
                throw AppError(title: "The address is not in this function", explanation: "\(function.name) starts at \(function.address.hexAddress)" + (function.byteCount.map { " and has \($0) bytes." } ?? "."), suggestion: "Enter the address of an instruction inside the function.")
            }
            final = name ?? "At_" + String(address.hexAddress.dropFirst(2))
            try HintChecker.check([FunctionHint(address: address, name: final)])
            guard !scanner.middle.contains(where: { $0.address == address }) else {
                throw AppError(title: "There is a hook at this address already", explanation: "ReXGlue accepts one for each address.", suggestion: "Change the hook that is there.")
            }
        } else if let name, name != function.name {
            try requireOwnFiles(project)
            var changed = try await store.hints(module: module.id, for: project.id).first { $0.address == function.address } ?? FunctionHint(address: function.address, reason: "Named for a hook")
            changed.name = name
            try HintChecker.check([changed])
            hint = changed
            final = name
        } else {
            final = function.name
        }
        guard scanner.hooks[final] == nil, !scanner.middle.contains(where: { $0.name == final }) else {
            throw AppError(title: "There is a hook with this name already", explanation: "\(final) is hooked in the project sources.", suggestion: "Change the hook that is there, or choose another name.")
        }
        let modules = releases.flatMap(\.modules).filter { $0.id != module.id && !$0.isDLL }
        for other in modules where template != .middle {
            let known = try await store.functions(module: other.id, for: project.id).contains { $0.name == final && $0.hasOwnName }
            let hinted = try await store.hints(module: other.id, for: project.id).contains { $0.name == final }
            guard known || hinted else {
                let release = releases.first { $0.id == other.releaseID }?.name ?? "the other release"
                throw AppError(title: "The function has no name in every release", explanation: "ReXGlue puts a hook into all releases by its name, and “\(release)” has no function named \(final).", suggestion: "Give the matching function in “\(release)” this name first, on its Hints page.")
            }
        }

        let file = try hookFile(project, manifest: manifest)
        if let hint { try await store.saveHints([hint], module: module.id, for: project.id) }
        var text = try String(contentsOf: file, encoding: .utf8)
        let include = "#include <\(template.header)>"
        if !text.contains(include) {
            let lines = text.components(separatedBy: "\n"), last = lines.lastIndex { $0.hasPrefix("#include") }
            text = last.map { (lines[...$0] + [include] + lines[($0 + 1)...]).joined(separator: "\n") } ?? "\(include)\n\n\(text)"
        }
        let comment = "// \(template.title). \(function.address.hexAddress)" + (final == function.name || template == .middle ? "" : ", \(function.name) until now") + "."
        text = text.trimmingCharacters(in: .newlines) + "\n\n\(comment)\n\(template.code(name: final, value: value, address: address ?? function.address))\n"
        try text.write(to: file, atomically: true, encoding: .utf8)
        try await store.addHook(HookRecord(moduleID: module.id, address: function.address, name: final, template: template.rawValue, file: "src/\(file.lastPathComponent)", createdAt: Timestamp.now()), for: project.id)
        logger.info("Analyzer", "Added a hook for \(final) to \(file.path).")
        return file
    }

    private func hookFile(_ project: Project, manifest: URL) throws -> URL {
        let file = project.rexFolder.appending(path: "src/\(manifest.lastPathComponent.replacingOccurrences(of: "_manifest.toml", with: ""))_hooks.cpp")
        let lists = (try? String(contentsOf: project.rexFolder.appending(path: "CMakeLists.txt"), encoding: .utf8)) ?? ""
        guard FileManager.default.fileExists(atPath: file.path), lists.contains("src/\(file.lastPathComponent)") else {
            throw AppError(title: "The hook file was not found", explanation: "CMakeLists.txt does not build \(file.path).", suggestion: "Create the project files again, or add the file to HOST_SOURCES in CMakeLists.txt.")
        }
        return file
    }

    // MARK: Profiles

    /// Adds code that comes with the app to the project's hook file. It returns false when the project hooks one of these functions already, and then changes nothing.
    func addHook(_ hook: GameProfile.Hook, to project: Project, from folder: URL = AppData.folder.appending(path: "profiles")) throws -> Bool {
        try requireOwnFiles(project)
        let scanner = HookScanner(sources: project.rexFolder.appending(path: "src", directoryHint: .isDirectory))
        guard hook.functions.allSatisfy({ scanner.hooks[$0] == nil }) else { return false }
        guard let manifest = try Recompiler.manifest(of: project), hook.file.wholeMatch(of: /[A-Za-z0-9_-]+\.cpp/) != nil else {
            throw AppError(title: "A fix could not be added", explanation: "“\(hook.title)” has no usable file, or the project has no manifest.", suggestion: "Create the project files again.")
        }
        let file = try hookFile(project, manifest: manifest)
        do {
            let code = try String(contentsOf: folder.appending(path: hook.file), encoding: .utf8)
            let text = try String(contentsOf: file, encoding: .utf8)
            try (text.trimmingCharacters(in: .newlines) + "\n\n" + code.trimmingCharacters(in: .newlines) + "\n").write(to: file, atomically: true, encoding: .utf8)
        } catch {
            throw AppError.wrap(error, title: "A fix could not be added", suggestion: "Check that \(file.path) can be changed.")
        }
        logger.info("Analyzer", "Added “\(hook.title)” to \(file.path).")
        return true
    }

    /// The profiles that come with the app and match this executable exactly.
    public nonisolated func matchingProfiles(for info: ExecutableInfo) -> [GameProfile] {
        let folder = AppData.folder.appending(path: "profiles")
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().filter { $0.hasSuffix(".json") }
            .compactMap { try? GameProfile.parse(Data(contentsOf: folder.appending(path: $0))) }.filter { $0.matches(info) }
    }

    /// What applying a profile would do. Hints that the person added by hand win over the ones in the profile.
    public func proposal(_ profile: GameProfile, module: GameModule, project: Project) async throws -> ProfileProposal {
        guard let info = module.info, profile.matches(info) else {
            throw AppError(title: "The profile is for another executable", explanation: "“\(profile.name)” is for the executable with SHA-256 \(profile.game.executableSHA256).", suggestion: "Use it only with the release it was made for.")
        }
        try requireOwnFiles(project)
        let present = Dictionary(uniqueKeysWithValues: try await store.hints(module: module.id, for: project.id).map { ($0.address, $0) })
        let usedNames = Set(present.values.compactMap(\.name))
        var new: [FunctionHint] = [], kept: [FunctionHint] = []
        for hint in try profile.hints() {
            if let old = present[hint.address], old.profile != profile.name { kept.append(old) } else if let name = hint.name, usedNames.contains(name), present[hint.address]?.name != name { kept.append(hint) } else { new.append(hint) }
        }
        return ProfileProposal(profile: profile, hints: new, kept: kept, isTestedWithSDK: project.sdkVersion.map(profile.testedWithSDK.contains) ?? false)
    }

    public func apply(_ proposal: ProfileProposal, module: GameModule, project: Project) async throws {
        try await store.applyProfile(proposal.profile, hints: proposal.hints, module: module.id, for: project.id)
    }

    /// Everything the project knows about one executable, without any game code.
    public func makeProfile(name: String, author: String, licence: String, module: GameModule, project: Project) async throws -> GameProfile {
        guard let info = module.info else {
            throw AppError(title: "Analyze the game first", explanation: "A profile names the exact executable, which has not been read yet.", suggestion: "Choose Analyze on the Game Analyzer page.")
        }
        let own = GameProfile.Source(id: "own", title: name, author: author, licence: licence, link: nil)
        var sources = [own], problems: [GameProfile.Problem] = [], origins: [String: [UInt32: String]] = [:]
        for applied in try await store.appliedProfiles(module: module.id, for: project.id) {
            // Keeps who found what. Two profiles can use the same id for different sources.
            var ids: [String: String] = [:]
            for source in applied.sources {
                if let same = sources.first(where: { $0.title == source.title && $0.author == source.author && $0.licence == source.licence && $0.link == source.link }) { ids[source.id] = same.id; continue }
                var copy = source, number = 2
                while sources.contains(where: { $0.id == copy.id }) { copy.id = "\(source.id)-\(number)"; number += 1 }
                sources.append(copy)
                ids[source.id] = copy.id
            }
            for function in applied.functions { if let address = UInt32(hexAddress: function.address) { origins[applied.name, default: [:]][address] = ids[function.source] } }
            problems += applied.knownProblems.map { var problem = $0; problem.source = ids[$0.source] ?? own.id; return problem }
        }
        let functions = try await store.hints(module: module.id, for: project.id).map { hint in
            GameProfile.Function(address: hint.address.hexAddress, name: hint.name, size: hint.size, reason: hint.reason, source: hint.profile.flatMap { origins[$0]?[hint.address] } ?? own.id)
        }
        for (subject, note) in try await store.notes(for: project.id).sorted(by: { $0.key.key < $1.key.key }) where subject.kind == .function && subject.moduleID == module.id {
            problems.append(.init(title: subject.key, detail: note, link: nil, source: own.id))
        }
        return GameProfile(
            name: name, game: .init(titleID: info.titleID, version: info.version, region: nil, executableSHA256: info.sha256, sectionDigest: info.sectionDigest),
            testedWithSDK: [project.sdkVersion].compactMap(\.self), functions: functions, knownProblems: problems, sources: sources
        )
    }
}

public struct AnalysisSnapshot: Sendable {
    public var project: Project
    public var facts: ProjectFacts
    /// By module. A module without generated code has no list.
    public var entries: [Int64: [FunctionEntry]]
    public var categories: [CategoryReport]
    public var hints: [Int64: [FunctionHint]]
    public var profiles: [Int64: [GameProfile]]

    public var report: ReportContent { ReportContent(project: project, facts: facts, categories: categories, entries: entries) }
    public var modules: [GameModule] { facts.releases.flatMap(\.modules) }

    public func title(of module: GameModule) -> String {
        facts.releases.count > 1 ? facts.releases.first { $0.id == module.releaseID }?.name ?? module.name : module.name
    }
}

public struct ProfileProposal: Sendable, Equatable, Identifiable {
    public var profile: GameProfile
    /// Added to the project.
    public var hints: [FunctionHint]
    /// Left as they are, because the project has something else for the address or name.
    public var kept: [FunctionHint]
    public var isTestedWithSDK: Bool
    public var id: String { profile.name }
}
