import Foundation

public typealias HashProgressHandler = @Sendable (HashProgress) -> Void

public protocol ProjectStoring: AnalysisStoring {
    func list() async throws -> [ProjectSummary]
    func create(_ draft: ProjectDraft, progress: HashProgressHandler?) async throws -> Project
    func importReXGlueProject(at folder: URL) async throws -> Project
    func open(_ id: UUID) async throws -> Project
    func save(_ project: Project, progress: HashProgressHandler?) async throws -> Project
    func removeFromLibrary(_ id: UUID) async throws
    func activeProjectID() async throws -> UUID?
    func setActiveProject(_ id: UUID?) async throws
    /// Records what a disc says about the game of a project, so that a later project of the same game gets the same app id.
    func rememberGame(_ disc: GameDisc, for id: UUID) async throws
    /// The version number of the last package with this app id. It stays when the project is removed, because the console may still have the game.
    func lastNumber(of appID: String) async throws -> String?
    func keepNumber(_ number: String, of appID: String) async throws

    func load(_ id: UUID) async throws -> Project
    func openExisting(at folder: URL) async throws -> Project
    func proposeImport(manifest: URL) async throws -> ImportProposal
    func suggestedFolder(for name: String) async -> URL
    func checkSource(_ id: UUID, progress: HashProgressHandler?) async throws -> SourceStatus
    func acceptCurrentSource(_ id: UUID, progress: HashProgressHandler?) async throws -> Project
    func events(for id: UUID, limit: Int) async throws -> [ProjectEvent]

    func addEvent(_ message: String, level: LogLevel, for id: UUID) async throws
    func saveRun(_ run: ToolRun, diagnostics: [Diagnostic], for id: UUID) async throws
    func runs(for id: UUID, limit: Int) async throws -> [ToolRun]
    func lastSuccessfulCodegen(for id: UUID) async throws -> ToolRun?
    func diagnostics(run: UUID, project: UUID) async throws -> [Diagnostic]
}

public actor ProjectStore: ProjectStoring {
    private let libraryURL: URL
    private let projectsFolder: @Sendable () -> URL
    private let logger: AppLogger
    private var openLibrary: LibraryDatabase?
    /// Runs of this app that have not ended yet.
    private var liveRuns: Set<UUID> = []

    public init(libraryURL: URL, logger: AppLogger, projectsFolder: @escaping @Sendable () -> URL) {
        self.libraryURL = libraryURL
        self.logger = logger
        self.projectsFolder = projectsFolder
    }

    // MARK: Library

    public func list() throws -> [ProjectSummary] {
        try library().entries().map { entry in
            var summary = ProjectSummary(
                id: entry.id, displayName: entry.displayName, folder: entry.folder,
                lastOpenedAt: entry.lastOpenedAt, state: .ready(.notChosen)
            )
            do {
                let (project, source) = try ProjectDatabase(folder: entry.folder, create: false).load()
                if project.gameSource != nil { try? remember(project, source, isUsed: false) }
                summary.displayName = project.displayName
                summary.state = .ready(presence(of: source))
                summary.made = PS5Output(project).made
            } catch {
                summary.state = .unavailable(reason: (error as? AppError)?.explanation ?? error.localizedDescription)
            }
            return summary
        }
    }

    public func activeProjectID() throws -> UUID? { try library().activeProjectID() }

    public func setActiveProject(_ id: UUID?) throws { try library().setActiveProject(id) }

    public func rememberGame(_ disc: GameDisc, for id: UUID) throws {
        let (project, source) = try database(id).load()
        try remember(project, source, disc: disc)
    }

    public func lastNumber(of appID: String) throws -> String? { try library().packageNumbers()[appID] }

    public func keepNumber(_ number: String, of appID: String) throws {
        let library = try library()
        var all = try library.packageNumbers()
        all[appID] = GameVersion.higher(all[appID], number)
        try library.setPackageNumbers(all)
    }

    /// Without `isUsed`, a game that is known already keeps its place in the order.
    private func remember(_ project: Project, _ source: SourceFile?, disc: GameDisc? = nil, isUsed: Bool = true) throws {
        let library = try library(), before = try library.knownGames()
        var games = before, game = KnownGame(appID: PS5Output(project).appID, identity: KnownGame.identity(disc), source: source)
        if let index = games.firstIndex(where: { $0.appID == game.appID }) {
            // The same file still holds the game that was read before.
            if game.identity == nil, source == nil || KnownGame(appID: "", identity: nil, source: source).isSameGame(as: games[index]) { game.identity = games[index].identity }
            if isUsed { games.remove(at: index) } else { games[index] = game }
        } else if !isUsed {
            games.insert(game, at: 0)
        }
        if isUsed { games.append(game) }
        if games != before { try library.setKnownGames(games) }
    }

    public func removeFromLibrary(_ id: UUID) throws {
        if let (project, source) = try? database(id).load(), project.gameSource != nil { try? remember(project, source) }
        let name = try library().entry(id)?.displayName ?? id.uuidString
        try library().remove(id)
        logger.info("Projects", "Removed “\(name)” from the list. Its files were not changed.")
    }

    // MARK: Reading

    public func load(_ id: UUID) throws -> Project { try database(id).load().project }

    public func open(_ id: UUID) throws -> Project {
        let project = try load(id)
        try library().markOpened(id, at: .now)
        if try database(id).closeAbandonedRuns(except: liveRuns) > 0 {
            logger.warning("Projects", "A tool of “\(project.displayName)” was still running when the app last ended. Its result is not known.")
        }
        logger.info("Projects", "Opened “\(project.displayName)”.")
        return project
    }

    /// Adds a project folder that is not in the list, or that was moved.
    public func openExisting(at folder: URL) throws -> Project {
        let folder = folder.standardizedFileURL
        let project = try ProjectDatabase(folder: folder, create: false).load().project
        if let known = try library().entry(project.id),
           PathValidator.canonicalPath(known.folder) != PathValidator.canonicalPath(folder),
           (try? ProjectDatabase(folder: known.folder, create: false).load().project.id) == project.id {
            throw AppError(
                title: "This is a copy of a project that is already in the list",
                explanation: "“\(project.displayName)” is already open from \(known.folder.path).",
                suggestion: "Use the project in the list, or remove it from the list before you open this copy."
            )
        }
        try library().put(id: project.id, displayName: project.displayName, folder: folder)
        return try open(project.id)
    }

    public func events(for id: UUID, limit: Int) throws -> [ProjectEvent] { try database(id).events(limit: limit) }

    public func addEvent(_ message: String, level: LogLevel, for id: UUID) throws {
        try database(id).addEvent(projectID: id, level: level, message: message)
    }

    public func saveRun(_ run: ToolRun, diagnostics: [Diagnostic], for id: UUID) throws {
        if run.outcome == .running { liveRuns.insert(run.id) } else { liveRuns.remove(run.id) }
        try database(id).save(run, diagnostics: diagnostics, projectID: id)
    }

    public func runs(for id: UUID, limit: Int) throws -> [ToolRun] { try database(id).runs(limit: limit) }

    public func lastSuccessfulCodegen(for id: UUID) throws -> ToolRun? { try database(id).lastSuccessfulCodegen() }

    public func diagnostics(run: UUID, project: UUID) throws -> [Diagnostic] { try database(project).diagnostics(runID: run) }

    public func suggestedFolder(for name: String) -> URL {
        let slug = name.isEmpty ? "project" : name
        let root = projectsFolder()
        var candidate = root.appending(path: slug, directoryHint: .isDirectory)
        var number = 2
        while (try? PathValidator.checkEmptyOrNew(candidate, role: "project folder")) == nil {
            candidate = root.appending(path: "\(slug)-\(number)", directoryHint: .isDirectory)
            number += 1
        }
        return candidate
    }

    // MARK: Creating

    public func create(_ draft: ProjectDraft, progress: HashProgressHandler? = nil) async throws -> Project {
        let now = Timestamp.now()
        let folder = draft.folder.standardizedFileURL
        var project = Project(
            id: try freeID(), displayName: draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            rexName: draft.rexName, details: draft.details, origin: draft.origin, folder: folder,
            rexProjectFolder: draft.rexProjectFolder, gameSource: draft.gameSource, entrypointPath: draft.entrypointPath,
            outputFolder: draft.outputFolder ?? ProjectDraft.defaultOutputFolder(for: folder, origin: draft.origin),
            sdkVersion: draft.sdkVersion, sdkCommit: nil, createdAt: now, updatedAt: now
        )
        do {
            try validateNames(project)
            try validateEntrypoint(project)
            try validateNewFolders(project)
            // Reading a large file can take a while, so nothing is written before it is done.
            let source = try await record(project, progress: progress)
            try Task.checkCancellation()
            try validateNewFolders(project)
            try giveAppID(&project, source, draft.disc)
            try write(project, source: source)
            if project.gameSource != nil { try? remember(project, source, disc: draft.disc) }
        } catch {
            logFailure(error, "Could not create “\(project.displayName)”")
            throw error
        }
        logger.info("Projects", "\(draft.origin == .created ? "Created" : "Imported") “\(project.displayName)” in \(folder.path).")
        return try load(project.id)
    }

    /// The app id on the console follows from the id. With the same one, the console would put a second game in place of the first and mix their saves.
    private func freeID() throws -> UUID {
        let library = try library()
        return Self.freeID(taken: try usedAppIDs().union(library.knownGames().map(\.appID)).union(library.entries().map { PS5Output.standardAppID($0.id) }))
    }

    /// Those of the projects that are there. One on a disk that is not connected cannot be read.
    private func usedAppIDs() throws -> Set<String> {
        Set(try library().entries().compactMap { try? ProjectDatabase(folder: $0.folder, create: false).load().project }.map { PS5Output($0).appID })
    }

    /// A game that had one before gets it back, unless a project that is there uses it: then somebody wants the game twice.
    private func giveAppID(_ project: inout Project, _ source: SourceFile?, _ disc: GameDisc?) throws {
        guard project.gameSource != nil else { return }
        let known = try library().knownGames(), used = try usedAppIDs()
        let game = KnownGame(appID: "", identity: KnownGame.identity(disc), source: source)
        guard let old = known.last(where: { $0.isSameGame(as: game) && !used.contains($0.appID) }) else { return }
        project.ps5AppID = old.appID
        logger.info("Projects", "“\(project.displayName)” had the app id \(old.appID) before and keeps it.")
    }

    static func freeID(taken: Set<String>, make: () -> UUID = { UUID() }) -> UUID {
        var id = make()
        for _ in 0..<1_000 where taken.contains(PS5Output.standardAppID(id)) { id = make() }
        return id
    }

    private func write(_ project: Project, source: SourceFile?) throws {
        var createdFolders: [URL] = []
        let databaseURL = ProjectDatabase.url(in: project.folder)
        do {
            var missing: [URL] = []
            var folder = project.folder
            while !FileManager.default.fileExists(atPath: folder.path) {
                missing.append(folder)
                folder = folder.deletingLastPathComponent()
            }
            for folder in missing.reversed() {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                createdFolders.append(folder)
            }
            let event = project.origin == .created
                ? "Project created"
                : "Imported from \(project.rexProjectFolder?.path ?? "a ReXGlue project")"
            try ProjectDatabase(folder: project.folder, create: true).save(project, source: source, event: event)
            try library().put(id: project.id, displayName: project.displayName, folder: project.folder)
        } catch {
            // The folder was empty or new, so the database file can only come from this attempt.
            try? FileManager.default.removeItem(at: databaseURL)
            // rmdir removes empty folders only.
            for folder in createdFolders.reversed() { rmdir(folder.path) }
            throw AppError.wrap(
                error, title: "The project could not be created",
                suggestion: "Check that you can write to \(project.folder.deletingLastPathComponent().path)."
            )
        }
    }

    // MARK: Importing

    /// Reads a manifest and fills in a draft. It never writes to the imported folder.
    public func proposeImport(manifest url: URL) throws -> ImportProposal {
        let manifest = try RexManifestReader.read(url)
        let source = url.deletingLastPathComponent().standardizedFileURL
        var issues = manifest.issues.map(\.text)
        let name = manifest.name ?? ""

        var draft = ProjectDraft(folder: suggestedFolder(for: ProjectNaming.isValidRexName(name) ? name : "imported"))
        draft.origin = .importedReXGlue
        draft.displayName = name.isEmpty ? source.lastPathComponent : name
        draft.rexName = name
        draft.rexProjectFolder = source
        draft.sdkVersion = manifest.sdkVersion
        // Without game_root, ReXGlue uses the folder of the entrypoint.
        let root = manifest.gameRoot.map(manifest.resolve) ?? manifest.entrypointPath.map { manifest.resolve($0).deletingLastPathComponent() }
        if let root {
            do {
                draft.gameSource = try GameSourceDetector.detect(root)
            } catch {
                issues.append("The game source in the manifest cannot be used. \((error as? AppError)?.explanation ?? error.localizedDescription)")
            }
        }
        if let path = manifest.entrypointPath, let source = draft.gameSource {
            if source.kind == .folder {
                let file = manifest.resolve(path)
                do {
                    try ExecutableChecker.check(file)
                    draft.entrypointPath = PathValidator.relativePath(of: file, in: source.url)
                    if draft.entrypointPath == nil { issues.append("The executable is outside the game folder: \(file.path)") }
                } catch {
                    issues.append((error as? AppError)?.explanation ?? error.localizedDescription)
                }
            } else {
                draft.entrypointPath = path
            }
        }
        return ImportProposal(draft: draft, manifest: url, issues: issues)
    }

    public func importReXGlueProject(at folder: URL) async throws -> Project {
        let manifests = try RexManifestReader.manifests(in: folder)
        guard manifests.count == 1 else {
            throw AppError(
                title: "This folder has several manifests",
                explanation: manifests.map(\.lastPathComponent).joined(separator: ", "),
                suggestion: "Choose which manifest to import."
            )
        }
        return try await create(proposeImport(manifest: manifests[0]).draft)
    }

    // MARK: Editing

    public func save(_ project: Project, progress: HashProgressHandler? = nil) async throws -> Project {
        do {
            let (before, recorded) = try ProjectDatabase(folder: project.folder, create: false).load()
            var updated = project
            updated.displayName = project.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.updatedAt = Timestamp.now()
            try validateNames(updated)
            try validateEntrypoint(updated)
            try PathValidator.checkSeparate(updated.folder, role: "project folder", from: updated.gameSource?.url)
            try PathValidator.checkSeparate(updated.outputFolder, role: "output folder", from: updated.gameSource?.url)
            if updated.outputFolder.standardizedFileURL.path != before.outputFolder.standardizedFileURL.path {
                try validateNewOutput(updated)
            }
            let source: SourceFile? = if let recorded, updated.gameSource?.kind == before.gameSource?.kind, recorded.url.path == recordedURL(updated)?.path {
                recorded
            } else {
                try await record(updated, progress: progress)
            }
            try Task.checkCancellation()
            let database = try ProjectDatabase(folder: updated.folder, create: false)
            try database.save(updated, source: source, event: changeDescription(from: before, to: updated))
            if updated.gameSource != before.gameSource || updated.entrypointPath != before.entrypointPath { try database.gameChanged() }
            try library().put(id: updated.id, displayName: updated.displayName, folder: updated.folder)
            logger.info("Projects", "Saved “\(updated.displayName)”.")
            return try load(updated.id)
        } catch {
            logFailure(error, "Could not save “\(project.displayName)”")
            throw error
        }
    }

    private func changeDescription(from before: Project, to after: Project) -> String {
        var changes: [String] = []
        if before.displayName != after.displayName { changes.append("name") }
        if before.rexName != after.rexName { changes.append("ReXGlue name") }
        if before.details != after.details { changes.append("description") }
        if before.gameSource?.url.path != after.gameSource?.url.path { changes.append("game source") }
        if before.entrypointPath != after.entrypointPath { changes.append("executable") }
        if before.outputFolder.path != after.outputFolder.path { changes.append("output folder") }
        if before.sdkVersion != after.sdkVersion || before.sdkCommit != after.sdkCommit {
            changes.append("ReXGlue version, now \(after.sdkVersion ?? "none")")
        }
        if before.buildConfiguration != after.buildConfiguration || before.buildJobs != after.buildJobs { changes.append("build settings") }
        if before.ps5Title != after.ps5Title || before.ps5AppID != after.ps5AppID { changes.append("PS5 name or app id") }
        if before.allowsImportWrites != after.allowsImportWrites {
            changes.append(after.allowsImportWrites ? "ReXGlue may write to the imported project" : "the imported project is read only")
        }
        return changes.isEmpty ? "Project saved without changes" : "Changed: " + changes.joined(separator: ", ")
    }

    // MARK: Original files

    /// Compares the recorded file with the file on disk. An executable is read completely.
    /// For a package or disc image, only size and modification date are compared.
    public func checkSource(_ id: UUID, progress: HashProgressHandler? = nil) async throws -> SourceStatus {
        let database = try database(id)
        let (project, recorded) = try database.load()
        guard let recorded else { return .notChosen }
        let status = try await status(of: recorded, project: project, progress: progress)
        guard case .unchanged = status else { return status }
        for file in try database.releaseFiles() {
            let other = try await self.status(of: file, project: project, progress: progress)
            guard case .unchanged = other else { return other }
        }
        return status
    }

    private func status(of recorded: SourceFile, project: Project, progress: HashProgressHandler?) async throws -> SourceStatus {
        guard FileManager.default.fileExists(atPath: recorded.url.path) else {
            logger.warning("Projects", "The game file of “\(project.displayName)” is missing: \(recorded.url.path)")
            return .missing(recorded.url)
        }
        let current: SourceFile
        do {
            current = if recorded.sha256 == nil {
                try FileFingerprinter.attributes(recorded.url)
            } else {
                try await FileFingerprinter.fingerprint(recorded.url, progress: progress)
            }
        } catch let error as CancellationError {
            throw error
        } catch {
            logFailure(error, "Could not check the game file of “\(project.displayName)”")
            return .unreadable(recorded.url, reason: (error as? AppError)?.explanation ?? error.localizedDescription)
        }
        if current.matches(recorded) { return .unchanged(recorded) }
        logger.warning("Projects", "The game file of “\(project.displayName)” changed since it was chosen: \(recorded.url.path)")
        return .changed(recorded: recorded, current: current)
    }

    /// Records the file that is on disk now, after the person confirmed the change.
    public func acceptCurrentSource(_ id: UUID, progress: HashProgressHandler? = nil) async throws -> Project {
        let database = try database(id)
        var (project, _) = try database.load()
        let source = try await record(project, progress: progress)
        project.updatedAt = Timestamp.now()
        try database.save(project, source: source, event: "Recorded the current game file" + (source?.sha256.map { ", SHA-256 \($0)" } ?? ""))
        try database.gameChanged()
        logger.info("Projects", "Recorded the current game file of “\(project.displayName)”.")
        return try load(id)
    }

    /// The original file that identifies the game: the executable in a folder, or the image itself.
    private func recordedURL(_ project: Project) -> URL? {
        project.gameSource?.kind == .folder ? project.executable : project.gameSource?.url
    }

    func record(_ project: Project, progress: HashProgressHandler?) async throws -> SourceFile? {
        guard let source = project.gameSource else { return nil }
        guard try GameSourceDetector.detect(source.url).kind == source.kind else {
            throw AppError(title: "The game source changed", explanation: "\(source.url.path) is no longer the kind of source you chose.", suggestion: "Choose the game again.")
        }
        guard let url = recordedURL(project) else { return nil }
        guard source.kind == .folder else { return try FileFingerprinter.attributes(url) }
        guard PathValidator.relativePath(of: url, in: source.url) != nil else {
            throw AppError(
                title: "The executable is outside the game folder",
                explanation: "ReXGlue needs \(url.path) to be inside \(source.url.path).",
                suggestion: "Choose an executable inside the game folder, or choose another game folder."
            )
        }
        try ExecutableChecker.check(url)
        return try await FileFingerprinter.fingerprint(url, progress: progress)
    }

    private func presence(of source: SourceFile?) -> SourcePresence {
        guard let source else { return .notChosen }
        guard let current = try? FileFingerprinter.attributes(source.url) else { return .missing }
        // An executable has a checksum, so a new date alone does not mean that its content changed.
        let same = source.sha256 == nil ? current.matches(source) : current.byteCount == source.byteCount
        return same ? .present : .changed
    }

    // MARK: Validation

    private func validateNames(_ project: Project) throws {
        guard !project.displayName.isEmpty else {
            throw AppError(title: "The project needs a name", explanation: "The name is empty.", suggestion: "Enter a name, such as the title of the game.")
        }
        guard ProjectNaming.isValidRexName(project.rexName) else {
            throw AppError(
                title: "The ReXGlue name is not valid",
                explanation: project.rexName.isEmpty ? "The ReXGlue name is empty." : "ReXGlue does not accept “\(project.rexName)” as a project name.",
                suggestion: "Start with a letter and use only the letters A to Z, digits and _."
            )
        }
    }

    func validateEntrypoint(_ project: Project) throws {
        guard let path = project.entrypointPath else { return }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard project.gameSource != nil, !path.isEmpty, !parts.contains(""), !parts.contains("..") else {
            throw AppError(
                title: "The path of the executable is not valid",
                explanation: "“\(path)” is not a path inside a game source.",
                suggestion: "Enter a path such as default.xex or folder/game.xex."
            )
        }
    }

    private func validateNewFolders(_ project: Project) throws {
        try PathValidator.checkSeparate(project.folder, role: "project folder", from: project.gameSource?.url)
        if let imported = project.rexProjectFolder {
            guard !PathValidator.contains(imported, project.folder), !PathValidator.contains(project.folder, imported) else {
                throw AppError(
                    title: "The project folder and the imported project overlap",
                    explanation: "XRecomp360 keeps its own data outside \(imported.path).",
                    suggestion: "Choose a project folder somewhere else."
                )
            }
        }
        try PathValidator.checkEmptyOrNew(project.folder, role: "project folder")
        try PathValidator.checkSeparate(project.outputFolder, role: "output folder", from: project.gameSource?.url)
        try validateNewOutput(project)
    }

    private func validateNewOutput(_ project: Project) throws {
        guard !PathValidator.contains(project.outputFolder, project.folder) else {
            throw AppError(
                title: "The output folder contains the project folder",
                explanation: "\(project.outputFolder.path) would mix generated files with project data.",
                suggestion: "Choose a folder inside the project folder, or somewhere else."
            )
        }
        if let imported = project.rexProjectFolder, PathValidator.contains(imported, project.outputFolder) {
            throw AppError(
                title: "The output folder is inside the imported project",
                explanation: "XRecomp360 does not write to \(imported.path).",
                suggestion: "Choose an output folder somewhere else."
            )
        }
        try PathValidator.checkEmptyOrNew(project.outputFolder, role: "output folder")
    }

    // MARK: Helpers

    func library() throws -> LibraryDatabase {
        if let openLibrary { return openLibrary }
        let library = try LibraryDatabase(url: libraryURL)
        openLibrary = library
        return library
    }

    func database(_ id: UUID) throws -> ProjectDatabase {
        guard let entry = try library().entry(id) else {
            throw AppError(title: "The project is not in the list", explanation: "It may have been removed.", suggestion: "Add it again with Open Existing Project.")
        }
        return try ProjectDatabase(folder: entry.folder, create: false)
    }

    private func logFailure(_ error: any Error, _ message: String) {
        if error is CancellationError {
            logger.info("Projects", "\(message): cancelled.")
        } else {
            let text = (error as? AppError).map { "\($0.title). \($0.explanation)" } ?? error.localizedDescription
            logger.error("Projects", "\(message): \(text)")
        }
    }
}

public extension ProjectStoring {
    func create(_ draft: ProjectDraft) async throws -> Project { try await create(draft, progress: nil) }
    func save(_ project: Project) async throws -> Project { try await save(project, progress: nil) }
    func checkSource(_ id: UUID) async throws -> SourceStatus { try await checkSource(id, progress: nil) }
}
