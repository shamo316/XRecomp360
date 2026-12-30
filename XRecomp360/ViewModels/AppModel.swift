import AppKit
import Observation
import XRecomp360Core

@MainActor @Observable
final class AppModel {
    var section: AppSection = .makePackage { didSet { if AppSection.stepByStep.contains(section) { showsSteps = true } } }
    /// Step by Step is folded away in the sidebar until one of its pages is wanted.
    var showsSteps = false
    var editor: ProjectEditorModel?
    var manifestChoices: [URL] = []
    var error: AppError?
    private(set) var isPicking = false
    /// True from the choice of games until every question about their discs is answered. No game starts meanwhile.
    private(set) var isAskingForDiscs = false

    let settings: SettingsModel
    let projects: ProjectsModel
    let dashboard: DashboardModel
    let logs: LogsModel
    let recompiler: RecompilerModel
    let analyzer: AnalyzerModel
    let ps5: PS5Model
    let updates: UpdateModel
    let queue: PackageQueueModel
    let gameUpdates: GameUpdatesModel
    let sending: SendUpdateModel

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let logger: AppLogger
    @ObservationIgnored private let gameAnalyzer: GameAnalyzer
    @ObservationIgnored private let tools: Recompiler
    @ObservationIgnored private var started = false

    /// What can be removed from the projects in the list.
    struct Cleanup {
        /// `isPackageGone` when somebody moved the .pkg away, for example to a USB drive.
        var projects: [(id: UUID, name: String, bytes: Int64, isPackageGone: Bool)] = []
        /// Projects with files that stay, and why.
        var kept: [(name: String, reason: String)] = []
        var bytes: Int64 { projects.reduce(0) { $0 + $1.bytes } }
    }

    init(environment: AppEnvironment) {
        store = environment.store
        logger = environment.logger
        gameAnalyzer = environment.analyzer
        tools = environment.recompiler
        settings = environment.settings
        queue = PackageQueueModel(file: environment.queueFile, logger: environment.logger)
        gameUpdates = GameUpdatesModel(store: environment.store)
        sending = SendUpdateModel(settings: environment.settings, logger: environment.logger)
        projects = ProjectsModel(store: environment.store)
        dashboard = DashboardModel(store: environment.store)
        logs = LogsModel(logger: environment.logger)
        let setup = PS5SetupModel(environment: environment)
        recompiler = RecompilerModel(environment: environment, setup: setup)
        analyzer = AnalyzerModel(environment: environment)
        ps5 = PS5Model(environment: environment, setup: setup)
        updates = UpdateModel(logger: environment.logger)
        updates.isFree = { [weak self] in
            guard let self else { return true }
            return self.canStartCommand && self.error == nil && !self.recompiler.isBusy && !self.queue.isRunning && !self.isAskingForDiscs && !self.ps5.setup.isRunning && !self.analyzer.isBusy
        }
        queue.make = { [weak self] item in
            guard let self else { return .init(state: .cancelled) }
            if let id = item.update { return try await self.makeUpdate(of: id) }
            return try await self.makePackage(item)
        }
        queue.isFree = { [weak self] in
            guard let self else { return true }
            // The next game becomes the active project, which an open sheet may still be about.
            return !self.recompiler.isWorking && !self.recompiler.isCleaning && !self.isAskingForDiscs && self.editor == nil && self.analyzer.sheet == nil && !self.recompiler.isSettingUpSDK
        }
        queue.runningChanged = { [weak self] in self?.recompiler.isQueueRunning = $0 }
        setup.changed = { [weak self] in
            self?.ps5.reload()
            self?.ps5.checkTools()
        }
        analyzer.report = { [weak self] in self?.report($0, title: $1) }
        analyzer.sdk = { [weak self] in self?.recompiler.sdk }
        recompiler.willRun = { [weak self] in await self?.analyzer.stop() }
        recompiler.askForDiscs = { [weak self] discs in
            guard let self else { throw CancellationError() }
            self.isPicking = true
            defer { self.isPicking = false }
            if let wanted = await self.completed(discs, name: self.recompiler.project?.displayName ?? discs[0].url.lastPathComponent) { return wanted }
            // An error ends only this game, a cancelled one would pause the games after it.
            guard self.recompiler.isQueueRunning else { throw CancellationError() }
            throw AppError(title: "The game was left out", explanation: "A disc of it is missing.", suggestion: "Choose all its discs together.")
        }
        recompiler.ps5KitFound = { [weak self] in
            self?.ps5.reload()
            self?.ps5.checkTools()
        }
        recompiler.sdkChanged = { [weak self] in
            guard let self, self.analyzer.snapshot?.modules.contains(where: { $0.info == nil }) == true else { return }
            self.analyzer.reload()
        }
        recompiler.report = { [weak self] in self?.report($0, title: $1) }
        recompiler.projectChanged = { [weak self] project in
            await self?.attempt("The project could not be updated") { try await self?.refresh(project) }
        }
    }

    /// False while a sheet or file panel is open.
    var canStartCommand: Bool { editor == nil && manifestChoices.isEmpty && !isPicking && !recompiler.isSettingUpSDK && analyzer.sheet == nil }

    func start() async {
        guard !started else { return }
        started = true
        logs.start()
        logger.info("App", "XRecomp360 \(Bundle.main.appVersion) started on \(ProcessInfo.processInfo.operatingSystemVersionString).")
        updates.start()
        if let kit = recompiler.ps5Kit { await tools.stopLeftLinux(kit) }
        await attempt("The project list could not be loaded") {
            try await projects.reload()
            if let id = try await store.activeProjectID() {
                let project = try await store.open(id)
                try await dashboard.show(project)
                await recompiler.show(project)
                await analyzer.show(project)
                try await projects.reload()
            }
        }
    }

    // MARK: Commands

    func newProject() {
        guard canStartCommand, !blockedByRun() else { return }
        section = .projects
        pick {
            await FilePicker.gameSource(start: nil)
        } then: { url in
            let source = try GameSourceDetector.detect(url)
            self.editor = ProjectEditorModel(creatingFrom: source, in: self.store) { await self.title(of: $0) }
        }
    }

    /// The title in the game itself, or `nil` when it cannot be read.
    private func title(of source: GameSource) async -> String? {
        guard let entrypoint = source.defaultEntrypoint, let sdk = await recompiler.installedSDK() else { return nil }
        return await gameAnalyzer.card(source, entrypoint: entrypoint, sdk: sdk)?.title
    }

    func edit(_ id: UUID) {
        guard canStartCommand, dashboard.project?.id != id || !blockedByRun() else { return }
        run("The project could not be opened") {
            self.editor = ProjectEditorModel(editing: try await self.store.load(id), store: self.store)
        }
    }

    func openExistingProject() {
        guard !blockedByRun() else { return }
        pick {
            await FilePicker.folder(title: "Open Existing Project", message: "Choose an XRecomp360 project folder. It contains recompstudio.sqlite.", start: self.settings.projectsFolder)
        } then: { folder in
            let project = try await self.store.openExisting(at: folder)
            try await self.activate(project)
        }
    }

    func importProject() {
        guard !blockedByRun() else { return }
        pick {
            await FilePicker.folder(title: "Import ReXGlue Project", message: "Choose the folder that contains a _manifest.toml file. XRecomp360 reads it and does not change it.")
        } then: { folder in
            let manifests = try RexManifestReader.manifests(in: folder)
            if manifests.count == 1 {
                try await self.propose(manifests[0])
            } else {
                self.manifestChoices = manifests
            }
        }
    }

    func importManifest(_ url: URL) {
        manifestChoices = []
        run("The project could not be imported") { try await self.propose(url) }
    }

    private func propose(_ manifest: URL) async throws {
        let proposal = try await store.proposeImport(manifest: manifest)
        section = .projects
        editor = ProjectEditorModel(importing: proposal, store: store)
    }

    /// Called by the editor after a project was created or saved.
    func editorFinished(_ project: Project, isNew: Bool) {
        editor = nil
        run("The project list could not be updated") {
            if isNew {
                try await self.activate(project)
            } else {
                try await self.refresh(project)
            }
        }
    }

    func makeActive(_ id: UUID) {
        guard !blockedByRun() else { return }
        run("The project could not be opened") { try await self.activate(self.store.load(id)) }
    }

    private func activate(_ project: Project) async throws {
        let opened = try await store.open(project.id)
        try await store.setActiveProject(project.id)
        projects.selection = project.id
        try await projects.reload()
        try await dashboard.show(opened)
        await recompiler.show(opened)
        await analyzer.show(opened)
    }

    private func refresh(_ project: Project) async throws {
        try await projects.reload()
        guard dashboard.project?.id == project.id else { return }
        try await dashboard.show(project)
        await recompiler.show(project)
        await analyzer.show(project)
    }

    /// The page shows the active project, so that project stays active while one of its tools runs.
    private func blockedByRun() -> Bool {
        guard recompiler.isBusy else { return false }
        error = AppError(title: "A tool is still running", explanation: "It works on the game that is open.", suggestion: "Wait for it to end, or cancel it on the Make .pkg, Recompiler or PS5 Builder page.")
        return true
    }

    func remove(_ id: UUID) {
        guard dashboard.project?.id != id || !blockedByRun() else { return }
        run("The project could not be removed") {
            try await self.store.removeFromLibrary(id)
            if self.dashboard.project?.id == id {
                self.dashboard.clear()
                await self.recompiler.show(nil)
                await self.analyzer.show(nil)
            }
            self.projects.selection = nil
            try await self.projects.reload()
        }
    }

    /// Looks through all projects for what a finished package no longer needs. It changes nothing. `nil` when it could not look.
    func findLeftovers() async -> Cleanup? {
        guard canStartCommand, !blockedByRun() else { return nil }
        recompiler.isCleaning = true
        defer { recompiler.isCleaning = false }
        var found: Cleanup?
        await attempt("The projects could not be looked through") {
            var all = Cleanup()
            for summary in try await self.store.list() {
                guard let project = try? await self.store.load(summary.id), let left = try? await self.tools.leftovers(of: project, includingCode: true) else { continue }
                if left.bytes > 0 { all.projects.append((project.id, project.displayName, left.bytes, PS5Output(project).package == nil)) }
                if let reason = left.kept { all.kept.append((project.displayName, reason)) }
            }
            found = all
        }
        return found
    }

    /// Removes it, and returns the size of what is gone.
    func removeLeftovers(_ cleanup: Cleanup) async -> Int64 {
        guard !blockedByRun() else { return 0 }
        recompiler.isCleaning = true
        defer { recompiler.isCleaning = false }
        var removed: Int64 = 0
        await attempt("Some files could not be removed") {
            var problem: (any Error)?
            for item in cleanup.projects {
                do { removed += try await self.tools.removeLeftovers(of: try await self.store.load(item.id), includingCode: true).bytes } catch { problem = error }
            }
            await self.recompiler.refresh()
            if let project = self.dashboard.project { try await self.dashboard.show(project) }
            if let problem { throw problem }
        }
        return removed
    }

    /// Opens a source file in the person's editor.
    func open(_ file: URL) {
        guard FileManager.default.fileExists(atPath: file.path), NSWorkspace.shared.open(file) else {
            error = AppError(title: "The file could not be opened", explanation: "\(file.path) is missing, or no app on this Mac opens it.", suggestion: "Choose an app for this kind of file in Finder.")
            return
        }
    }

    func showInFinder(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            error = AppError(title: "The location was not found", explanation: "\(url.path) does not exist.", suggestion: "It may have been moved, renamed or be on a disk that is not connected.")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: PS5 package

    /// Asks for games and puts them into the list with what the app finds out about them. They are made after Start.
    func chooseGames() {
        guard !isAskingForDiscs else { return }
        pick { await FilePicker.games() } then: { await self.add($0) }
    }

    /// Gives the chosen games their turn. The first Start shows the queue. Later ones leave the page as it is, for choosing more games.
    func startChosen() {
        let isFirst = !recompiler.isBusy
        queue.start()
        if isFirst { section = .queue }
    }

    /// Puts the game of the active project into the list again, with its discs and switches.
    func chooseAgain() {
        if let project = recompiler.project { choose(project) }
    }

    private func choose(_ project: Project) {
        guard !isAskingForDiscs, let url = project.gameSource?.url else { return }
        let discs = PS5Output(project).discs.map(\.url)
        let isListed = discs.first.map(PathValidator.canonicalPath) == PathValidator.canonicalPath(url)
        Task { await add(isListed ? [url] + discs.dropFirst().filter { FileManager.default.fileExists(atPath: $0.path) } : [url]) }
    }

    func add(_ urls: [URL]) async {
        isAskingForDiscs = true
        defer { isAskingForDiscs = false }
        let before = queue.queue.items
        // Somebody can choose add-ons together with the games, or a folder that holds nothing else.
        let (urls, found) = await Task.detached { Self.sorted(urls) }.value
        var discs: [GameDisc] = [], problems: [URL: String] = [:]
        for url in urls {
            do {
                discs.append(try await readDisc(at: url))
                if try GameSourceDetector.detect(url).kind == .discImage { problems[url] = try await Task.detached { try DiscImageChecker.warning(url) }.value }
            } catch {
                discs.removeAll { $0.url == url }
                discs.append(GameDisc(url: url))
                let problem = AppError.wrap(error, title: "The game could not be read", suggestion: "")
                problems[url] = "\(problem.title). \(problem.explanation)"
            }
        }
        queue.add(discs)
        for item in queue.queue.items where item.state == .chosen && urls.contains(where: { url in item.discs.contains { $0.url == url } }) {
            let found = item.discs.compactMap { problems[$0.url] }
            if !found.isEmpty { queue.warn(item.id, found) }
            await complete(item.id, described: before.first { $0.id == item.id }?.url)
        }
        place(found)
        // These are not on the page for choosing, so it would look as if nothing had happened.
        let paths = Set(urls.map(PathValidator.canonicalPath))
        let open = queue.queue.items.filter { item in
            (item.state == .waiting || item.state == .held || item.state == .running) && item.discs.contains { paths.contains(PathValidator.canonicalPath($0.url)) }
        }
        if !open.isEmpty {
            error = AppError(title: open.count == 1 ? "“\(open[0].name)” is in the queue already" : "\(open.count) games are in the queue already", explanation: open.count == 1 ? "A game is in the queue only once." : open.map(\.name).joined(separator: ", "), suggestion: "The Queue page shows it. To change its switches, remove it there and choose it again.")
        }
    }

    /// Takes the add-ons out of what was chosen. A folder with a program is a game, also when add-ons lie in it.
    private nonisolated static func sorted(_ urls: [URL]) -> (games: [URL], addOns: AddOnReader.Found) {
        var games: [URL] = [], all = AddOnReader.Found()
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isFolder, ExecutableChecker.defaultExecutable(in: url) != nil { games.append(url); continue }
            let found = AddOnReader.find(in: [url])
            // A file that is no add-on is looked at as a game, which gives the better explanation.
            if isFolder ? found.addOns.isEmpty && found.problems.isEmpty : !AddOnReader.isAddOn(url) { games.append(url); continue }
            all.addOns += found.addOns
            all.problems += found.problems
        }
        return (games, all)
    }

    /// Gives each add-on to the chosen game that it belongs to.
    private func place(_ found: AddOnReader.Found) {
        var problems = found.problems
        for titleID in Set(found.addOns.map(\.titleID)).sorted() {
            let addOns = found.addOns.filter { $0.titleID == titleID }
            if let item = queue.queue.items.first(where: { $0.state == .chosen && $0.discs[0].titleID == titleID }) {
                _ = queue.add(addOns, to: item.id)
            } else {
                problems.append(AppError(title: addOns.count == 1 ? "The game of an add-on is not chosen" : "The game of \(addOns.count) add-ons is not chosen", explanation: "\(addOns.map(\.name).joined(separator: ", ")): this is for the game with the title \(titleID), which is not in the list.", suggestion: "Choose the game first, or together with its add-ons."))
            }
        }
        tell(problems)
    }

    private func tell(_ problems: [AppError]) {
        guard let first = problems.first else { return }
        error = problems.count == 1 ? first : AppError(title: "\(problems.count) add-ons were left out", explanation: problems.map { "\($0.title). \($0.explanation)" }.joined(separator: "\n"), suggestion: first.suggestion)
    }

    /// Asks for the add-ons of a chosen game.
    func addAddOns(to id: UUID) {
        guard !isAskingForDiscs, let item = queue.queue.items.first(where: { $0.id == id }) else { return }
        pick { await FilePicker.addOns(start: item.addOns.last?.url.deletingLastPathComponent() ?? item.url.deletingLastPathComponent()) } then: { urls in
            let found = await Task.detached { AddOnReader.find(in: urls) }.value
            var problems = found.problems
            for other in self.queue.add(found.addOns, to: id) {
                problems.append(AppError(title: "“\(other.name)” belongs to another game", explanation: "It is for the title \(other.titleID), and “\(item.name)” is \(item.discs[0].titleID ?? "unknown").", suggestion: "Add it to the game it was made for."))
            }
            if found.addOns.isEmpty, problems.isEmpty {
                problems.append(AppError(title: "There are no add-ons in this folder", explanation: urls.map(\.path).joined(separator: ", "), suggestion: "Choose the add-ons as they were on the hard disk of the Xbox 360."))
            }
            self.tell(problems)
        }
    }

    /// Asks again about a disc that a chosen game was to go without.
    func addMissingDisc(to id: UUID) {
        guard canStartCommand, !isAskingForDiscs, let url = queue.queue.items.first(where: { $0.id == id })?.url else { return }
        isAskingForDiscs = true
        Task {
            await complete(id, described: url)
            isAskingForDiscs = false
        }
    }

    /// Asks for the missing discs and fills in the name and switches. `described` is the first disc for which that was done before.
    private func complete(_ id: UUID, described: URL?) async {
        func first() -> URL? { queue.queue.items.first { $0.id == id }?.url }
        let url = first()
        if url != described { await describe(id) }
        await askForDiscs(of: id)
        // The game starts from its lowest disc, which can be the one that was added now.
        if first() != url { await describe(id) }
    }

    /// The name and the switches of the project that the game has already, or the ones that a new project would get.
    private func describe(_ id: UUID) async {
        guard let url = queue.queue.items.first(where: { $0.id == id })?.url, let source = try? GameSourceDetector.detect(url) else { return }
        if let known = await knownProject(for: source) {
            queue.rename(id, known.displayName)
            queue.set(Self.switches(of: known), for: id)
            _ = queue.add(PS5Output(known).addOns, to: id)
        } else {
            queue.rename(id, ProjectNaming.name(of: source, title: await title(of: source)))
        }
    }

    private static func switches(of project: Project) -> PackageQueue.Switches {
        PS5Output(project).switches
    }

    /// Makes a game of the list again, with the switches that its project has now.
    func retry(_ id: UUID) {
        guard let item = queue.queue.items.first(where: { $0.id == id }) else { return }
        let url = item.url
        Task {
            if item.update == nil, let source = try? GameSourceDetector.detect(url), let known = await knownProject(for: source) { queue.set(Self.switches(of: known), for: id) }
            queue.retry(id)
        }
    }

    private func readDisc(at url: URL) async throws -> GameDisc {
        let source = try GameSourceDetector.detect(url)
        guard let entrypoint = await knownProject(for: source)?.entrypointPath ?? source.defaultEntrypoint else { throw Self.noExecutable(url) }
        guard let sdk = await recompiler.installedSDK() else {
            throw AppError(title: "The app reads this game after Start", explanation: "ReXGlue could not be unpacked from the app yet.", suggestion: "")
        }
        if source.kind == .discImage { _ = try await Task.detached { try DiscImageChecker.requireComplete(url) }.value }
        return try await gameAnalyzer.disc(source, entrypoint: entrypoint, sdk: sdk)
    }

    private static func noExecutable(_ url: URL) -> AppError {
        AppError(title: "The folder has no default.xex", explanation: "There is none at the top of \(url.path).", suggestion: "Choose the folder that holds it, or the disc image.")
    }

    /// Asks for the missing discs of a chosen game, so that the queue does not have to stop for it later.
    private func askForDiscs(of id: UUID) async {
        guard let item = queue.queue.items.first(where: { $0.id == id }), item.state == .chosen, !item.missingDiscs.isEmpty else { return }
        guard let discs = await completed(item.discs, name: item.name) else { return queue.remove(id) }
        for disc in discs { _ = queue.insert(disc, into: id) }
        if !GameDisc.missing(from: discs).isEmpty { queue.goWithoutDiscs(id) }
    }

    /// Asks for each disc that the game says it has and that is not there. The person can go on without it. `nil` when the game is left out.
    private func completed(_ discs: [GameDisc], name: String) async -> [GameDisc]? {
        var discs = discs, problem: String?
        while let missing = GameDisc.missing(from: discs).first {
            switch DiscQuestion.ask(name, discs, missing: missing, problem: problem) {
            case .goOn: return discs
            case .leaveOut: return nil
            case .choose:
                problem = nil
                guard let url = await FilePicker.gameSource(start: discs[0].url.deletingLastPathComponent()) else { continue }
                let disc = (try? await readDisc(at: url)) ?? GameDisc(url: url)
                if !disc.isOfSameGame(as: discs[0]) {
                    problem = disc.game == nil ? "“\(url.lastPathComponent)” could not be read as a disc of a game." : "“\(url.lastPathComponent)” is not a disc of the same version of this game."
                } else if discs.contains(where: { $0.number == disc.number }) {
                    problem = "“\(url.lastPathComponent)” is disc \(disc.number), which you have already chosen."
                } else {
                    discs.append(disc)
                }
            }
        }
        return discs
    }

    /// Stops the present work and starts no other game.
    func stopWork() async {
        queue.keepAsItIs()
        async let queueEnded: Void = queue.stop()
        await recompiler.stop()
        await queueEnded
    }

    /// Makes the package of one game in the queue. A game that has a project already keeps it.
    private func makePackage(_ item: PackageQueue.Item) async throws -> PackageQueueModel.Result {
        let url = item.url
        let source = try GameSourceDetector.detect(url)
        guard let entrypoint = await knownProject(for: source)?.entrypointPath ?? source.defaultEntrypoint else { throw Self.noExecutable(url) }
        let project = try await project(for: source, disc: item.discs[0], entrypoint: entrypoint)
        queue.rename(item.id, project.displayName)
        let output = PS5Output(project)
        try output.setDiscs(item.discs)
        try output.setAddOns(item.addOns)
        try output.apply(item.switches)
        await analyzer.stop()
        try await activate(project)
        guard !queue.isStopping, let end = await recompiler.makePackageInQueue(withoutMissingDiscs: item.goesWithoutDiscs) else { return .init(state: .cancelled) }
        let warnings = end.notes.filter { $0.kind == .warning }.map(\.text)
        if let package = end.package { return .init(state: .done(package), warnings: warnings, made: output.made) }
        return .init(state: end.error.map { .failed($0) } ?? .cancelled, warnings: warnings, log: recompiler.shown?.logFile)
    }

    // MARK: Small updates

    /// True while a package or an update of this game is made or waits for its turn.
    func isMaking(_ id: UUID) -> Bool { recompiler.isBusy && recompiler.project?.id == id }

    /// The update gets in line like a package. Its page and the Queue show how it goes.
    func makeUpdate(_ game: UpdatableGame) {
        run("The update could not be started") {
            let project = try await self.store.load(game.id)
            guard let source = project.gameSource else { throw AppError(title: "This project has no game", explanation: "The game that it was made from is not known.", suggestion: "Choose the game on the Make .pkg page.") }
            self.queue.addUpdate(of: game.id, disc: GameDisc(url: source.url), name: game.name)
        }
    }

    func setSwitches(_ switches: PackageQueue.Switches, for id: UUID) {
        gameUpdates.show(switches, for: id)
        run("The switch could not be changed") {
            try await self.gameUpdates.keepSwitches(of: id)
            await self.recompiler.refresh()
        }
    }

    /// Chooses the game for a new package.
    func remake(_ id: UUID) {
        run("The game could not be chosen") {
            self.choose(try await self.store.load(id))
            self.section = .makePackage
        }
    }

    func send(_ update: URL, of id: UUID) {
        run("The update could not be sent") {
            let project = try await self.store.load(id)
            self.sending.open(.init(id: id, name: PS5Output(project).title, appID: PS5Output(project).appID, folder: update))
        }
    }

    private func makeUpdate(of id: UUID) async throws -> PackageQueueModel.Result {
        await analyzer.stop()
        try await activate(try await store.load(id))
        guard !queue.isStopping, let end = await recompiler.makePackageInQueue(withoutMissingDiscs: true, isUpdate: true) else { return .init(state: .cancelled) }
        let warnings = end.notes.filter { $0.kind == .warning }.map(\.text)
        if let update = end.package { return .init(state: .done(update), warnings: warnings) }
        return .init(state: end.error.map { .failed($0) } ?? .cancelled, warnings: warnings, log: recompiler.shown?.logFile)
    }

    private func knownProject(for source: GameSource) async -> Project? {
        // The active project comes first, because a game can have several.
        let ids = [recompiler.project?.id].compactMap { $0 } + ((try? await store.list()) ?? []).map(\.id)
        for id in ids {
            if let known = try? await store.load(id), known.origin == .created, known.gameSource.map({ PathValidator.canonicalPath($0.url) }) == PathValidator.canonicalPath(source.url) { return known }
        }
        return nil
    }

    private func project(for source: GameSource, disc: GameDisc, entrypoint: String) async throws -> Project {
        if let known = await knownProject(for: source) { return known }
        let name = ProjectNaming.name(of: source, title: await title(of: source))
        let suggested = ProjectNaming.suggestedRexName(for: name), rexName = ProjectNaming.isValidRexName(suggested) ? suggested : "game"
        var draft = ProjectDraft(folder: await store.suggestedFolder(for: rexName))
        draft.displayName = name
        draft.rexName = rexName
        draft.gameSource = source
        draft.entrypointPath = entrypoint
        // The disc could not be read yet when the game was chosen before ReXGlue was set up.
        draft.disc = disc.game == nil ? try? await readDisc(at: source.url) : disc
        return try await store.create(draft, progress: nil)
    }

    func chooseGameLog() {
        guard !blockedByRun() else { return }
        pick { await FilePicker.file(title: "Game Log", message: "Choose the file game.log that the game wrote on the PS5, or game1.log for the run before.") } then: {
            self.recompiler.makePackage(learningFrom: $0)
            self.section = .queue
        }
    }

    // MARK: Dashboard actions

    func chooseGameSource() {
        guard let project = dashboard.project, !blockedByRun() else { return }
        pick {
            await FilePicker.gameSource(start: project.gameSource?.url.deletingLastPathComponent())
        } then: { url in
            var changed = project
            let source = try GameSourceDetector.detect(url)
            changed.gameSource = source
            changed.entrypointPath = source.defaultEntrypoint
            try await self.saveFromDashboard(changed)
        }
    }

    func chooseExecutable() {
        guard let project = dashboard.project, !blockedByRun() else { return }
        pick {
            await FilePicker.executable(start: project.gameSource?.url)
        } then: { file in
            var changed = project
            (changed.gameSource, changed.entrypointPath) = GameSource.containing(file, current: project.gameSource)
            try await self.saveFromDashboard(changed)
        }
    }

    private func saveFromDashboard(_ project: Project) async throws {
        let store = self.store
        let saved = try await dashboard.whileReading { try await store.save(project, progress: $0) }
        try await refresh(saved)
    }

    func acceptCurrentSource() {
        guard let id = dashboard.project?.id, !blockedByRun() else { return }
        run("The game file could not be recorded") {
            let store = self.store
            let saved = try await self.dashboard.whileReading { try await store.acceptCurrentSource(id, progress: $0) }
            try await self.refresh(saved)
        }
    }

    // MARK: Helpers

    private func pick<Choice: Sendable>(_ choose: @escaping () async -> Choice?, then work: @escaping (Choice) async throws -> Void) {
        guard canStartCommand else { return }
        isPicking = true
        Task {
            let choice = await choose()
            isPicking = false
            if let choice { await attempt("The selection could not be used") { try await work(choice) } }
        }
    }

    private func run(_ title: String, _ work: @escaping () async throws -> Void) {
        Task { await attempt(title, work) }
    }

    private func attempt(_ title: String, _ work: () async throws -> Void) async {
        do {
            try await work()
        } catch is CancellationError {
            // The person cancelled, so there is nothing to report.
        } catch {
            report(error, title: title)
        }
    }

    private func report(_ error: any Error, title: String) {
        let wrapped = AppError.wrap(error, title: title, suggestion: "Try again. The Logs page has more information.")
        logger.error("App", "\(wrapped.title). \(wrapped.explanation)")
        self.error = wrapped
    }
}
