import Foundation

public enum AutomaticStep: Int, CaseIterable, Sendable, Identifiable {
    case read, generate, unpack, build, package, update

    public static let forPackage = [read, generate, unpack, build, package], forUpdate = [read, generate, build, update]

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .read: "Look at the game"
        case .generate: "Generate and repair the code"
        case .unpack: "Unpack the game files"
        case .build: "Build the PS5 program"
        case .package: "Make and check the .pkg"
        case .update: "Make and check the update"
        }
    }
}

public struct AutomaticNote: Sendable, Equatable {
    public enum Kind: Sendable { case fixed, info, warning }

    public var kind: Kind
    public var text: String

    public init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

public enum AutomaticEvent: Sendable {
    case step(AutomaticStep)
    case note(AutomaticNote)
    case run(RunEvent)
}

/// Takes a project from its game to a `.pkg` with the steps that the pages also offer one by one. It repairs what it knows how to repair, and checks that
/// each repair worked. Anything else ends it with the reason. It never forces code that ReXGlue calls wrong, and it cannot tell how a game plays.
public struct AutomaticPackager: Sendable {
    public typealias Handler = @Sendable (AutomaticEvent) -> Void
    /// Gets the discs that are there, the one of the project first, when one is missing. It gives back what the person wants in the package, which can be the same.
    public typealias DiscQuestion = @Sendable ([GameDisc]) async throws -> [GameDisc]

    /// Each round adds hints for new addresses, so this is only reached by a file that is not what it seems.
    static let mostRounds = 25
    static let ownReason = "Found by XRecomp360"

    private let store: any ProjectStoring
    private let recompiler: Recompiler
    private let analyzer: GameAnalyzer

    private let usesKnownFixes: Bool

    /// `usesKnownFixes` is off only to test the repairs alone.
    public init(store: any ProjectStoring, recompiler: Recompiler, analyzer: GameAnalyzer, usesKnownFixes: Bool = true) {
        self.usesKnownFixes = usesKnownFixes
        self.store = store
        self.recompiler = recompiler
        self.analyzer = analyzer
    }

    /// Without an answer about a missing disc no package is made.
    public static let stopsForMissingDisc: DiscQuestion = { discs in
        throw AppError(title: "A disc of the game is missing", explanation: "The game has \(discs[0].count) discs, and there is no disc \(list(GameDisc.missing(from: discs).map(String.init))).",
                       suggestion: "Choose all discs of the game together.")
    }

    /// With `isUpdate` it makes a small update for the last package instead, and gives back its folder. The game's files are not needed for it.
    @discardableResult
    public func run(_ id: UUID, sdk: SDKInstallation, kit: PS5Kit, isUpdate: Bool = false, askForDiscs: DiscQuestion = stopsForMissingDisc, onEvent: @escaping Handler) async throws -> URL {
        let forward: Recompiler.Handler = { onEvent(.run($0)) }
        func note(_ kind: AutomaticNote.Kind, _ text: String) async throws {
            onEvent(.note(AutomaticNote(kind, text)))
            try await store.addEvent(text, level: kind == .warning ? .warning : .info, for: id)
        }

        onEvent(.step(.read))
        var project = try await store.load(id)
        try analyzer.requireOwnFiles(project)
        try await recompiler.requireOneRelease(project)
        try kit.requireAll()
        guard sdk.version == SDKCatalog.current.version else {
            throw AppError(title: "The PS5 version needs ReXGlue \(SDKCatalog.current.version)", explanation: "This project uses \(sdk.version).", suggestion: "Set up ReXGlue \(SDKCatalog.current.version) on the Recompiler page.")
        }
        guard let source = project.gameSource else {
            throw AppError(title: "No game is chosen", explanation: "The project has no game files.", suggestion: "Choose the game on the Dashboard.")
        }
        if let before = project.sdkVersion, before != sdk.version {
            project = try await recompiler.pin(project, to: sdk)
            try await note(.info, "The game was made with ReXGlue \(before) before. This version of the app uses \(sdk.version), so its code is made again.")
        }
        if isUpdate { try await recompiler.requireUpdate(project, sdk: sdk, kit: kit) }
        for text in try Self.requireComplete(try PS5Output(project).parts(source)) { try await note(.warning, text) }
        var isUnpacked = isUpdate ? true : try await requireSpace(project, source, sdk: sdk)
        try Recompiler.requireSpaceForLinux(kit)
        if try Recompiler.manifest(of: project) == nil { try await finish(recompiler.createProject(project, sdk: sdk, onEvent: forward), id) }
        try await analyzer.analyze(project, sdk: sdk)
        project = try await store.load(id)
        guard let module = try await store.releases(for: id).first?.modules.first, let info = module.info else {
            throw AppError(title: "The game could not be read", explanation: "There is no record of its executable.", suggestion: "Choose Analyze on the Game Analyzer page.")
        }
        let output = PS5Output(project)
        var discs = try output.parts(source).count > 1 ? output.discs : [GameDisc(url: source.url, info: info)]
        let now = try await readAgain(discs, entrypoint: project.entrypointPath ?? "default.xex", sdk: sdk)
        if now != discs {
            try output.setDiscs(now)
            discs = now
        }
        // Here the game was read in any case, whichever way it was chosen, and nothing was made from it yet.
        if !isUpdate, !GameDisc.missing(from: discs).isEmpty {
            let wanted = try await askForDiscs(discs)
            try Task.checkCancellation()
            if wanted != discs {
                try output.setDiscs(wanted)
                discs = wanted
                for text in try Self.requireComplete(try output.parts(source).filter { $0.source.url != source.url }) { try await note(.warning, text) }
                isUnpacked = try await requireSpace(project, source, sdk: sdk)
            }
        }
        let addOns = isUpdate ? [] : try output.checkedAddOns(titleID: info.titleID)
        if !addOns.isEmpty { try await note(.info, "With \(Self.count(addOns.count, "add-on")): \(Self.list(addOns.map(\.name))).") }
        for addOn in addOns where !AddOnReader.programs(in: addOn).isEmpty { try await note(.warning, Self.programWarning(addOn)) }
        try await store.rememberGame(GameDisc(url: source.url, info: info), for: id)
        for text in Self.discWarnings(discs, info) { try await note(.warning, text) }
        let modules = try await addModules(project, sdk: sdk, note: note)
        if usesKnownFixes { try await applyKnownFixes(project, module, info, sdk: sdk, note: note) }

        onEvent(.step(.generate))
        try await generate(project, modules, sdk: sdk, onEvent: forward, note: note)

        if isUpdate {
            onEvent(.step(.build))
            try await build(project, sdk: sdk, kit: kit, isUpdate: true, onEvent: forward, note: note)
            onEvent(.step(.update))
            try await finish(recompiler.finishUpdate(project, sdk: sdk, kit: kit, onEvent: forward), id)
            guard let update = PS5Output(project).update else {
                throw AppError(title: "No update was made", explanation: "There is none in \(PS5Output(project).updates.path).", suggestion: "Try again.")
            }
            return update
        }

        onEvent(.step(.unpack))
        if !isUnpacked { try await finish(recompiler.unpackForPS5(project, sdk: sdk, onEvent: forward), id) }

        onEvent(.step(.build))
        try await build(project, sdk: sdk, kit: kit, onEvent: forward, note: note)

        onEvent(.step(.package))
        try await finish(recompiler.packageForPS5(project, sdk: sdk, kit: kit, onEvent: forward), id)
        guard let package = PS5Output(project).package else {
            throw AppError(title: "No package was made", explanation: "There is none in \(PS5Output(project).packages.path).", suggestion: "Try again.")
        }
        if let left = await recompiler.tidy(project) { onEvent(.note(left)) }
        return package
    }

    /// Found by the list of its files, so the game may still use the rest of it.
    static func programWarning(_ addOn: GameAddOn) -> String {
        "The add-on “\(addOn.name)” holds program code (\(list(AddOnReader.programs(in: addOn)))), which the app does not translate. It will probably not work, and the game may stop when it starts it."
    }

    // MARK: The game

    private static func requireComplete(_ parts: [(source: GameSource, folder: URL)]) throws -> [String] {
        try parts.filter { $0.source.kind == .discImage }.compactMap { try DiscImageChecker.warning($0.source.url) }
    }

    /// Another file can be in the place of a disc that was chosen earlier. The project itself notices that only for the disc it starts from.
    private func readAgain(_ discs: [GameDisc], entrypoint: String, sdk: SDKInstallation) async throws -> [GameDisc] {
        var now = discs
        for (index, disc) in discs.enumerated().dropFirst() {
            let found = try await analyzer.disc(try GameSourceDetector.detect(disc.url), entrypoint: entrypoint, sdk: sdk)
            guard disc.game == nil || found.isOfSameGame(as: disc) && found.number == disc.number else {
                throw AppError(title: "Disc \(disc.number) is another disc now", explanation: "“\(disc.url.lastPathComponent)” is not disc \(disc.number) of this game anymore.",
                               suggestion: "Choose all discs of the game together again.")
            }
            if disc.game != nil { now[index] = found }
        }
        return now
    }

    /// Checks that the unpacked discs fit, and what the packer needs at the same time. The build takes a few gigabytes at most. True when the discs are unpacked already.
    private func requireSpace(_ project: Project, _ source: GameSource, sdk: SDKInstallation) async throws -> Bool {
        let isUnpacked = try await recompiler.hasUnpackedGame(project, sdk: sdk)
        let size = try PS5Output(project).parts(source).reduce(0) { $0 + Recompiler.size($1.source.url) }
        try Recompiler.requireSpace((isUnpacked ? 2 : 3) * size + (4 << 30), at: project.folder)
        return isUnpacked
    }

    /// What can go wrong with a game of several discs. The code comes from the first of them.
    static func discWarnings(_ discs: [GameDisc], _ info: ExecutableInfo) -> [String] {
        guard let main = discs.first, main.count > 1 else { return [] }
        var warnings: [String] = []
        let missing = GameDisc.missing(from: discs)
        if !missing.isEmpty {
            warnings.append("The game has \(main.count) discs, and this .pkg is made without disc \(list(missing.map(String.init))). The game stops when it asks for a disc that is missing.")
        }
        let others = discs.dropFirst().filter { $0.program != main.program }
        if !others.isEmpty {
            warnings.append("Disc \(list(others.map { String($0.number) })) holds another program than disc \(main.number). The .pkg runs the program of disc \(main.number) and takes only files from the others.")
        }
        if discs.count > 1, !info.imports.contains(where: { $0.functions.contains { $0.name == "XamSwapDisc" } }) {
            warnings.append("The game has no call that changes the disc, so it may never use the others.")
        }
        return warnings
    }

    private typealias Note = (AutomaticNote.Kind, String) async throws -> Void

    /// Adds the DLL files of the game to the project. They are on its disc, so nobody has to look for them. Returns all executables, the main one first.
    private func addModules(_ project: Project, sdk: SDKInstallation, note: Note) async throws -> [GameModule] {
        let before = try await store.releases(for: project.id).first?.modules.count ?? 0
        let others = try await analyzer.addAllModules(to: project, sdk: sdk)
        let modules = try await store.releases(for: project.id).first?.modules ?? []
        if modules.count > before { try await note(.fixed, "Added \(Self.count(modules.count - before, "DLL file")) of the game: \(Self.list(modules.dropFirst(before).compactMap(\.filePath))).") }
        for (index, module) in modules.enumerated() {
            let missing = Self.missingLibraries(module, among: modules)
            guard !missing.isEmpty else { continue }
            if index == 0 {
                throw AppError(title: "A part of the game is missing", explanation: "The game cannot start without \(Self.list(missing)). It belongs on the game's disc, next to default.xex, and is not in the files you chose.", suggestion: "Your copy of the game is probably not complete. Make the disc image again from your own disc. Do not download single DLL files.")
            }
            try await note(.warning, "\(module.filePath ?? module.name) needs \(Self.list(missing)), which is not in the game's files. The game stops if it uses that part.")
        }
        if !others.programs.isEmpty {
            try await note(.warning, "The game has more programs: \(Self.list(others.programs)). The PS5 version holds default.xex and its DLL files, so the game stops if it starts one of them.")
        }
        if !others.unreadable.isEmpty { try await note(.warning, "These program files could not be read and are left out: \(Self.list(others.unreadable)).") }
        let unknown = Set(modules.flatMap { $0.info?.imports.filter(\.isKernel) ?? [] }.flatMap { library in library.functions.filter { !$0.exportedBySDK }.map { "\(library.library) \($0.ordinal)" } }).count
        if unknown > 0 { try await note(.warning, "ReXGlue lacks \(unknown) of the console functions that this game names. See the Compatibility page.") }
        return modules
    }

    /// The DLL files that an executable cannot be loaded without and that the game does not have. ReXGlue takes a file with either ending.
    static func missingLibraries(_ module: GameModule, among modules: [GameModule]) -> [String] {
        func base(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() }
        let present = Set(modules.dropFirst().compactMap(\.filePath).map(base))
        return (module.info?.imports ?? []).filter { !$0.isKernel && !present.contains(base($0.library)) }.map(\.library)
    }

    private func applyKnownFixes(_ project: Project, _ module: GameModule, _ info: ExecutableInfo, sdk: SDKInstallation, note: Note) async throws {
        for profile in analyzer.matchingProfiles(for: info) {
            if profile.testedWithSDK.contains(sdk.version), !profile.functions.isEmpty {
                let applied = try await store.appliedProfiles(module: module.id, for: project.id).contains { $0.name == profile.name }
                let proposal = try await analyzer.proposal(profile, module: module, project: project)
                if !applied, !proposal.hints.isEmpty {
                    try await analyzer.apply(proposal, module: module, project: project)
                    try await note(.fixed, "Used \(proposal.hints.count) known function hints for this exact game.")
                }
            }
            for hook in profile.hooks ?? [] where hook.testedWithSDK.contains(sdk.version) {
                if try await analyzer.addHook(hook, to: project) { try await note(.fixed, "Added a known fix for this exact game: \(hook.title). \(hook.reason).") }
            }
        }
        let output = PS5Output(project)
        for problem in KnownProblems.ofTheApp?.problems(titleID: info.titleID) ?? [] {
            // A value that is there was chosen before, by this list, a log or the person.
            if let setting = problem.setting {
                guard output.settingValues[setting.key] == nil else { continue }
                try output.set(setting.key, setting.value)
            }
            if let text = problem.note { try await note(text.kind, text.text) }
        }
    }

    // MARK: Code

    private func generate(_ project: Project, _ modules: [GameModule], sdk: SDKInstallation, onEvent: @escaping Recompiler.Handler, note: Note) async throws {
        var repairs: [String] = []  // told only when they turned out to be right
        var notCode: [Int64: Set<UInt32>] = [:], usesPointers = true
        /// A pointer is only a sign of a function, and so is a branch to a last part. When the code does not work out with these hints, it is made without them, as before.
        func dropPointers() async throws -> Bool {
            var found = false
            for module in modules {
                for hint in try await store.hints(module: module.id, for: project.id) where hint.reason == Self.pointerReason || hint.reason.hasPrefix(Self.lastPartReason) {
                    try await store.removeHint(hint.address, module: module.id, for: project.id)
                    found = true
                }
            }
            usesPointers = false
            repairs.removeAll { $0.contains(Self.pointerNote) || $0.contains(Self.lastPartNote) }
            return found
        }
        func place(_ module: GameModule) -> String { module.isDLL ? " in \(module.filePath ?? module.name)" : "" }
        // ReXGlue stops at the first executable with a mistake, so each one can need its own rounds.
        for _ in 0..<Self.mostRounds * max(modules.count, 1) {
            let run = try await recompiler.generate(project, sdk: sdk, onEvent: onEvent)
            if run.outcome == .cancelled { throw CancellationError() }
            var hints: [Int64: [UInt32: FunctionHint]] = [:]
            for module in modules { hints[module.id] = Dictionary(uniqueKeysWithValues: try await store.hints(module: module.id, for: project.id).map { ($0.address, $0) }) }
            guard run.outcome == .succeeded else {
                var isNew = false
                let problems = try await store.diagnostics(run: run.id, project: project.id)
                for module in modules {
                    guard let info = module.info else { continue }
                    let new = Self.missingStarts(Self.problems(problems, in: module), known: Set(hints[module.id, default: [:]].keys), info: info)
                    guard !new.isEmpty else { continue }
                    isNew = true
                    try await store.saveHints(new, module: module.id, for: project.id)
                    repairs.append("ReXGlue had missed \(Self.count(new.count, "function"))\(place(module)): \(Self.list(new.map(\.address.hexAddress))).")
                }
                if !isNew {
                    let problem = try await failure(run, project.id)
                    guard try await dropPointers() else { throw problem }
                }
                continue
            }
            var isRight = true, untranslated = 0, unknown: Set<String> = [], lost: [UInt32] = []
            for module in modules {
                let known = hints[module.id, default: [:]], folder = project.rexFolder.appending(path: "generated/\(module.name)", directoryHint: .isDirectory)
                let check = try await FunctionImporter.check(folder)
                // V0.5.0 also saved such hints for the jumps to the console's functions, and ReXGlue writes no function for those.
                let doubtful = check.empty.union(check.absent).filter { known[$0]?.reason == Self.pointerReason }
                if !doubtful.isEmpty {
                    for address in doubtful { try await store.removeHint(address, module: module.id, for: project.id) }
                    notCode[module.id, default: []].formUnion(doubtful)
                    isRight = false
                    continue
                }
                let wrong = check.empty.filter { known[$0]?.reason.hasPrefix(Self.ownReason) == true }.sorted()
                if !wrong.isEmpty {
                    for address in wrong { try await store.removeHint(address, module: module.id, for: project.id) }
                    // The code was made with the wrong hints, so nobody should build it.
                    try? FileManager.default.removeItem(at: folder)
                    throw AppError(title: "The code calls places that hold no code", explanation: "There is nothing to translate at \(Self.list(wrong.map(\.hexAddress)))\(place(module)).", suggestion: "The executable may be damaged or packed in a way that ReXGlue does not know. Check your copy of the game.")
                }
                untranslated += check.untranslated
                unknown.formUnion(check.unknownInstructions)
                lost += check.lost
                if check.broken.isEmpty {
                    guard usesPointers else { continue }
                    let whole = Self.wholeFunctions(check, known: Set(known.keys))
                    if !whole.isEmpty {
                        isRight = false
                        try await store.saveHints(whole, module: module.id, for: project.id)
                        repairs.append("ReXGlue had ended \(Self.count(whole.count, "function")) \(Self.lastPartNote)\(place(module)): \(Self.list(whole.map(\.address.hexAddress))).")
                        continue
                    }
                    let new = Self.pointedStarts(module.info, starts: check.starts, without: notCode[module.id, default: []].union(known.keys))
                    if new.isEmpty { continue }
                    isRight = false
                    try await store.saveHints(new, module: module.id, for: project.id)
                    repairs.append("ReXGlue had missed \(Self.count(new.count, "function")) \(Self.pointerNote)\(place(module)): \(Self.list(new.map(\.address.hexAddress))).")
                    continue
                }
                isRight = false
                let longer: [FunctionHint]
                do { longer = try Self.longerFunctions(check, hints: known) } catch {
                    guard try await dropPointers() else { throw error }
                    break
                }
                try await store.saveHints(longer, module: module.id, for: project.id)
                repairs.append("ReXGlue had ended \(Self.count(longer.count, "function")) too early\(place(module)): \(Self.list(longer.map(\.address.hexAddress))).")
            }
            if isRight {
                for repair in repairs { try await note(.fixed, repair) }
                if untranslated > 0 { try await note(.warning, "ReXGlue could not translate every instruction in \(Self.count(untranslated, "function")) (\(Self.list(unknown.sorted()))). The game stops if it reaches one of them.") }
                if !lost.isEmpty { try await note(.warning, "In \(Self.count(lost.count, "function")), a jump leads to a place where ReXGlue found no code: \(Self.list(lost.map(\.hexAddress))). The game can stop there.") }
                return
            }
        }
        throw AppError(title: "The code could not be repaired", explanation: "ReXGlue still reports new problems after \(Self.mostRounds * max(modules.count, 1)) rounds.", suggestion: "Check that the game file is complete.")
    }

    /// The errors that belong to one executable. ReXGlue names the DLL that an error is in, with its folder when another folder holds a file of that name.
    /// Two DLL files can have the same address, so that alone would not tell.
    static func problems(_ all: [Diagnostic], in module: GameModule) -> [Diagnostic] {
        guard module.isDLL else { return all.filter { $0.file == nil } }
        let path = module.filePath?.lowercased(), name = path.map { ($0 as NSString).lastPathComponent }
        return all.filter { problem in problem.file.map { $0.lowercased() }.map { $0 == name || $0 == path } ?? false }
    }

    /// Hints for the places that code branches to although ReXGlue knows no function there.
    static func missingStarts(_ problems: [Diagnostic], known: Set<UInt32>, info: ExecutableInfo) -> [FunctionHint] {
        var found: [UInt32: FunctionHint] = [:]
        for problem in problems where problem.severity == .error && problem.category == "UnresolvedCall" {
            guard let address = problem.address.flatMap(UInt32.init(hexAddress:)), isCode(address, info), !known.contains(address) else { continue }
            found[address] = FunctionHint(address: address, reason: "\(ownReason): a branch\(problem.callSite.map { " at \($0)" } ?? "") leads to it")
        }
        return found.values.sorted { $0.address < $1.address }
    }

    static let pointerNote = "that only a pointer leads to"
    static let pointerReason = "\(ownReason): a pointer leads to it"

    /// Hints for small functions that ReXGlue took for a part of another one. It stops the game when the game calls one of them.
    static func pointedStarts(_ info: ExecutableInfo?, starts: [UInt32], without known: Set<UInt32>) -> [FunctionHint] {
        guard let info, let pointed = info.pointedCode else { return [] }
        // The game's jumps to the console's functions are not among the starts, and ReXGlue has them already.
        let jumps = info.imports.flatMap(\.functions).compactMap(\.thunk)
        let all = Set(starts).union(info.fiberFunctions?.values.map { $0 } ?? []).union(known).union(jumps)
        // A section without a single function holds data, such as shaders, although the game marks it as code.
        let code = info.sections.filter { section in starts.contains { $0 >= section.address && $0 - section.address < section.size } }
        return pointed.filter { address in !all.contains(address) && isCode(address, info) && code.contains { address >= $0.address && address - $0.address < $0.size } }.map { FunctionHint(address: $0, reason: pointerReason) }
    }

    static func isCode(_ address: UInt32, _ info: ExecutableInfo) -> Bool {
        address % 4 == 0 && info.sections.contains { $0.executable && address >= $0.address && address - $0.address < $0.size }
    }

    /// A function that jumps past its end goes on to the start of the next one.
    static func longerFunctions(_ check: FunctionImporter.CodeCheck, hints: [UInt32: FunctionHint]) throws -> [FunctionHint] {
        try check.broken.map { function in
            guard let first = function.missing.first, let last = function.missing.last, first > function.address,
                  let end = check.starts.first(where: { $0 > last }), end - function.address < 1 << 20,
                  Int(end - function.address) > hints[function.address]?.size ?? 0 else {
                throw AppError(title: "A function could not be repaired", explanation: "The code at \(function.address.hexAddress) jumps to \(list(function.missing.map(\.hexAddress))), which is not in the function.", suggestion: "Its size has to be worked out by hand. You can enter it on the Game Analyzer page.")
            }
            var hint = hints[function.address] ?? FunctionHint(address: function.address)
            hint.size = Int(end - function.address)
            hint.reason = "\(ownReason): it jumps to \(last.hexAddress)"
            hint.profile = nil
            return hint
        }
    }

    static let lastPartNote = "before the last part"
    static let lastPartReason = "\(ownReason): its last part begins at "

    /// Hints for functions that ReXGlue ended where the game's code for errors begins, although their last part comes after it. The game stops when it gets there.
    static func wholeFunctions(_ check: FunctionImporter.CodeCheck, known: Set<UInt32>) -> [FunctionHint] {
        check.cutShort.compactMap { function in
            guard !known.contains(function.address), let first = function.missing.first, let last = function.missing.last, first > function.address,
                  let end = check.starts.first(where: { $0 > last }), end - function.address < 1 << 20 else { return nil }
            var hint = FunctionHint(address: function.address, reason: lastPartReason + last.hexAddress)
            hint.size = Int(end - function.address)
            return hint
        }
    }

    // MARK: Build

    /// A build that stops without an error in the code can have failed because of the build system, so it gets a second chance. What was compiled is kept.
    private func build(_ project: Project, sdk: SDKInstallation, kit: PS5Kit, isUpdate: Bool = false, onEvent: @escaping Recompiler.Handler, note: Note) async throws {
        do {
            let run = try await recompiler.buildForPS5(project, sdk: sdk, kit: kit, isUpdate: isUpdate, onEvent: onEvent)
            if run.outcome == .succeeded { return }
            if run.outcome == .cancelled { throw CancellationError() }
            if try await store.diagnostics(run: run.id, project: project.id).contains(where: { $0.severity == .error && $0.file != nil }) { throw try await failure(run, project.id) }
        } catch let error as AppError where error.title == Recompiler.linuxDidNotStart {}
        try Task.checkCancellation()
        try await note(.warning, "The build stopped without an error in the code, so it was started once more.")
        try await finish(recompiler.buildForPS5(project, sdk: sdk, kit: kit, isUpdate: isUpdate, onEvent: onEvent), project.id)
    }

    // MARK: A crash on the console

    /// Reads the log that a game wrote on the PS5. A game can reach a function through a pointer only, and then ReXGlue finds out when the game runs.
    /// It adds the hints for them, and the next run builds them in. Some other problems need a setting. A game that may run too fast is only pointed out, because the log cannot prove it.
    public func learn(from log: URL, project: Project) async throws -> [AutomaticNote] {
        try analyzer.requireOwnFiles(project)
        let text: String
        do { text = String(decoding: try Data(contentsOf: log, options: .mappedIfSafe), as: UTF8.self) } catch {
            throw AppError.wrap(error, title: "The log could not be read", suggestion: "Choose the file game.log of the game.")
        }
        let name = (try Recompiler.manifest(of: project)).flatMap { try? RexManifestReader.read($0).name } ?? project.rexName
        guard let game = text.firstMatch(of: /XRecomp360, (.+), build \w+/)?.1 else {
            throw AppError(title: "This is not a game log", explanation: "\(log.lastPathComponent) does not start like a log of a game made with XRecomp360.", suggestion: "Choose the file game.log of the game.")
        }
        guard game == name else {
            throw AppError(title: "The log is from another game", explanation: "It names “\(game)”, and this project is “\(name)”.", suggestion: "Make the project of that game active first.")
        }
        guard let module = try await store.releases(for: project.id).first?.modules.first, let info = module.info else {
            throw AppError(title: "Analyze the game first", explanation: "There is no record of its executable.", suggestion: "Choose Analyze on the Game Analyzer page.")
        }
        let known = Set(try await store.hints(module: module.id, for: project.id).map(\.address))
        let hints = Self.functionsMissing(in: text).filter { !known.contains($0) && Self.isCode($0, info) }
            .map { FunctionHint(address: $0, reason: "\(Self.ownReason): the game called it on the console") }
        let output = PS5Output(project)
        var notes: [AutomaticNote] = []
        if !hints.isEmpty {
            try await store.saveHints(hints, module: module.id, for: project.id)
            notes.append(AutomaticNote(.fixed, "The game had stopped at \(hints.map(\.address.hexAddress).joined(separator: ", ")), a function that ReXGlue had missed."))
        }
        for (problem, reason) in Self.problems(in: text) {
            guard let setting = problem.setting, output.settingValues[setting.key] != setting.value else { continue }
            try output.set(setting.key, setting.value)
            notes.append(AutomaticNote(.fixed, reason))
        }
        for note in notes { try await store.addEvent("Learned from \(log.lastPathComponent): \(note.text)", level: .info, for: project.id) }
        if Self.mayRunTooFast(text), !output.holdsAt30 {
            let isReported = KnownProblems.ofTheApp?.problems(titleID: info.titleID).contains(.speed) == true
            let why = Self.tooFast + (isReported ? " This one is reported to follow its pictures." : "")
            if notes.isEmpty { throw AppError(title: "The game may run too fast", explanation: why, suggestion: Self.holdIt) }
            notes.append(AutomaticNote(.warning, "\(why) \(Self.holdIt)"))
        }
        guard !notes.isEmpty else {
            throw AppError(title: "The log shows nothing that can be repaired", explanation: "XRecomp360 looks for functions that ReXGlue had missed, incomplete graphics commands, crashes in the first 64 KB of memory and signs of a game that runs too fast. There is nothing new in it.", suggestion: "Another cause needs someone to look at the log.")
        }
        return notes
    }

    /// What the log shows that a setting of ReXGlue can help with.
    static func problems(in log: String) -> [(KnownProblems.Problem, String)] {
        var found: [(KnownProblems.Problem, String)] = []
        if log.contains("has \"invalid\" type") { found.append((.fetchConstants, "The game sent incomplete graphics commands. They are accepted from now on.")) }
        let crash = log.matches(of: /.*guest address 0x0000[0-9A-Fa-f]{4}\b.*/).contains { !$0.output.contains("function at guest") && !$0.output.contains("is in no heap") }
        if crash {
            found.append((.firstPage, "The game had stopped because it touched the first 64 KB of memory. That is allowed from now on."))
        }
        return found
    }

    private static let tooFast = "In parts it showed an even 30 pictures a second, and in others clearly more. Some games move faster with more pictures. Others are made for that."
    private static let holdIt = "If it feels too fast, turn on “Hold at 30 pictures a second” and make the .pkg again."

    /// The log has a line every 10 seconds. A game that is even at 30 in some parts and above 36 in others can be one that the Xbox 360 was too slow for.
    static func mayRunTooFast(_ log: String) -> Bool {
        guard !log.contains("Held at 30 pictures a second") else { return false }
        var even = 0, fast = 0
        for line in log.matches(of: /Pictures: (\d+) \(to 20 ms: \d+, 28: \d+, 38: (\d+),/) {
            guard let all = Int(line.1), let near30 = Int(line.2) else { continue }
            if all > 360 { fast += 1 } else if all >= 280, all <= 310, near30 * 10 >= all * 9 { even += 1 }
        }
        return even >= 3 && fast >= 3
    }

    static func functionsMissing(in log: String) -> [UInt32] {
        Set(log.matches(of: /Call to invalid or unregistered function at guest address (0x[0-9A-Fa-f]{8})/).compactMap { UInt32(hexAddress: String($0.1)) }).sorted()
    }

    // MARK: Helpers

    private func finish(_ run: ToolRun, _ id: UUID) async throws {
        if run.outcome == .cancelled { throw CancellationError() }
        guard run.outcome == .succeeded else { throw try await failure(run, id) }
    }

    private func failure(_ run: ToolRun, _ id: UUID) async throws -> AppError {
        let errors = try await store.diagnostics(run: run.id, project: id).filter { $0.severity == .error }
        let text = errors.prefix(3).map { ($0.location.map { "\($0): " } ?? "") + $0.message }.joined(separator: "\n") + (errors.count > 3 ? "\nand \(errors.count - 3) more." : "")
        if let known = Self.knownCause(run.kind, text) { return known }
        return AppError(title: "“\(run.kind.title)” failed", explanation: text.isEmpty ? run.summary ?? "The tool gave no reason." : text, suggestion: "XRecomp360 knows no repair for this. The log file has the whole output.")
    }

    /// Failures that have nothing to do with the code of the game, in words that say what to do.
    static func knownCause(_ kind: RunKind, _ text: String) -> AppError? {
        let isFull = ["No space left on device", "disk is full", "Disk quota exceeded"].contains { text.localizedCaseInsensitiveContains($0) }
        if isFull || kind == .ps5Files && text.contains("cannot write ") {
            return AppError(title: isFull ? "The disk is full" : "The game files could not be written", explanation: "“\(kind.title)” stopped because it could not write a file.",
                            suggestion: "Free some space on the disk with the project, and on the Mac's own disk, which holds the Linux build system. Then try again. What is done already is kept.", details: text)
        }
        if kind == .ps5Files, text.contains("cannot read ") || text.contains("cannot map ") || text.contains("Input/output error") {
            return AppError(title: "The game could not be read to its end", explanation: "“\(kind.title)” stopped at a part of the game that cannot be read.",
                            suggestion: "Check that the disk with the game is still connected. If it is, the file is damaged or not complete, so copy it again, or make it again from your own disc.", details: text)
        }
        if kind == .ps5Build, text.contains("Read-only file system") {
            return AppError(title: "The Linux build system cannot write", explanation: "Linux stopped writing after a problem with its disk, which happens when the Mac's disk was full.",
                            suggestion: "Free some space, restart the Mac and try again. If it happens again, choose Remove on the PS5 Builder page and set up the tools again.", details: text)
        }
        return nil
    }

    static func list(_ names: [String]) -> String { names.prefix(4).joined(separator: ", ") + (names.count > 4 ? " and \(names.count - 4) more" : "") }
    static func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }
}
