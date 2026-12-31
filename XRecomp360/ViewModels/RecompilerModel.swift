import Foundation
import Observation
import os
import XRecomp360Core

/// The Recompiler page: tools, SDK, the three steps, and the output and history of their runs.
@MainActor @Observable
final class RecompilerModel {
    struct ConsoleLine: Identifiable {
        let id: Int
        let line: OutputLine
    }

    struct PS5State: Equatable {
        var hasGame = false, hasProgram = false, hasIcon = false, namesPicture = false, holdsAt30 = false, showsPS5Buttons = true
        var package: URL?
        var made: GameVersion?
    }

    /// The automatic way to a `.pkg`, as far as it got since the app started.
    struct Automatic {
        let projectID: UUID
        var step = AutomaticStep.read
        var notes: [AutomaticNote] = []
        var error: AppError?
        var package: URL?
        var wasCancelled = false
        var isRunning = true
        /// The queue shows how it ended. A run with a game.log is not in the queue.
        var isFromQueue = false
        /// Makes a small update, whose folder is then in `package`.
        var isUpdate = false
    }

    /// The console keeps the last lines only. The log file has all of them.
    static let consoleLimit = 5_000

    private(set) var project: Project?
    private(set) var manifest: URL?
    private(set) var program: URL?
    private(set) var hasGeneratedCode = false
    private(set) var tools: [ToolReport] = []
    private(set) var isCheckingTools = false
    private(set) var sdks: [SDKInstallation] = []
    private(set) var foundSDKs: [URL] = []
    private(set) var resolution: SDKResolution = .noneInstalled
    private(set) var history: [ToolRun] = []

    /// The run whose output and problems are on screen.
    private(set) var shown: ToolRun?
    private(set) var problems: [Diagnostic] = []
    private(set) var console: [ConsoleLine] = []
    private(set) var hiddenLines = 0
    private(set) var activity: RunActivity?

    var isSettingUpSDK = false
    private(set) var setupStep: String?
    private(set) var setupBytes: ByteProgress?
    private(set) var setupError: AppError?

    /// When the current work started. `nil` when nothing runs.
    private(set) var startedAt: Date?
    private(set) var isCancelling = false
    /// Also true between two games of the queue, so that nothing else starts there.
    var isBusy: Bool { startedAt != nil || isQueueRunning || isCleaning }
    var isWorking: Bool { startedAt != nil }
    var isQueueRunning = false
    /// True while leftover files of projects are removed.
    var isCleaning = false

    @ObservationIgnored var report: (any Error, String) -> Void = { _, _ in }
    /// Asks for the discs that a game needs and that were not chosen, before its package is made.
    @ObservationIgnored var askForDiscs: @MainActor @Sendable ([GameDisc]) async throws -> [GameDisc] = { try await AutomaticPackager.stopsForMissingDisc($0) }
    /// Runs before a tool changes the files of the project.
    @ObservationIgnored var willRun: () async -> Void = {}
    @ObservationIgnored var sdkChanged: () -> Void = {}
    /// The folders of the PS5 tools, or `nil` when they are not chosen.
    var ps5Kit: PS5Kit? {
        guard let backend = settings.ps5BackendFolder ?? setup.backend, let toolchain = settings.ps5ToolchainFolder ?? setup.kit?.toolchain else { return nil }
        // A chosen folder that was moved or deleted does not stand in the way of a new setup.
        let kit = PS5Kit(backend: backend, toolchain: toolchain)
        return kit.isComplete ? kit : setup.kit
    }
    /// True when there are no PS5 tools anywhere, so the app offers to set them up.
    var needsPS5Setup: Bool { ps5Kit == nil && nearKit == nil }
    @ObservationIgnored private lazy var nearKit = PS5Kit.near(Bundle.main.bundleURL)
    @ObservationIgnored private let setup: PS5SetupModel
    @ObservationIgnored private let macTools: MacBuildTools
    @ObservationIgnored private let logger: AppLogger
    private(set) var ps5: PS5Output?
    private(set) var ps5State = PS5State()
    private(set) var automatic: Automatic?
    /// The PS5 folders were found next to the app.
    @ObservationIgnored var ps5KitFound: () -> Void = {}
    @ObservationIgnored var projectChanged: (Project) async -> Void = { _ in }
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let manager: SDKManager
    @ObservationIgnored private let recompiler: Recompiler
    @ObservationIgnored private let packager: AutomaticPackager
    @ObservationIgnored private let finder: @Sendable () -> ToolFinder
    @ObservationIgnored private let settings: SettingsModel
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lineCount = 0

    init(environment: AppEnvironment, setup: PS5SetupModel) {
        self.setup = setup
        macTools = environment.macTools
        logger = environment.logger
        store = environment.store
        manager = environment.sdks
        recompiler = environment.recompiler
        packager = AutomaticPackager(store: environment.store, recompiler: environment.recompiler, analyzer: environment.analyzer)
        finder = environment.tools
        settings = environment.settings
    }

    var sdk: SDKInstallation? { if case .ready(let sdk) = resolution { sdk } else { nil } }
    var needsImportPermission: Bool { project.map { $0.origin == .importedReXGlue && !$0.allowsImportWrites } ?? false }
    var hasGame: Bool { project?.gameSource != nil && project?.entrypointPath != nil }
    var toolProblems: [ToolReport] { tools.filter { !$0.isReady && !$0.tool.isOnlyForSourceBuild } }

    // MARK: State

    func show(_ project: Project?) async {
        if self.project?.id != project?.id, !isWorking {
            clearOutput()
            shown = nil
        }
        self.project = project
        await refresh()
        if shown == nil, let last = history.first { select(last) }
    }

    /// Reads the state from disk again.
    func refresh() async {
        do {
            sdks = try await manager.installed()
            foundSDKs = try await manager.found()
            resolution = try await manager.resolve(version: project?.sdkVersion, commit: project?.sdkCommit)
            guard let project else {
                (manifest, program, history, hasGeneratedCode) = (nil, nil, [], false)
                ps5 = nil
                return
            }
            history = try await store.runs(for: project.id, limit: 100)
            hasGeneratedCode = try await recompiler.hasGeneratedCode(project)
            manifest = try Recompiler.manifest(of: project)
            program = Recompiler.program(of: project)
            readPS5(project)
        } catch {
            report(error, "The state of the project could not be read")
        }
    }

    /// The SDK for this version of the app, whatever the active project uses. The first time it is unpacked from the app.
    func installedSDK() async -> SDKInstallation? {
        guard let sdk = try? await manager.current(onEvent: { _ in }) else { return nil }
        if !isBusy, !sdks.contains(sdk) { await refresh() }
        return sdk
    }

    func refreshTools() async {
        guard !isCheckingTools else { return }
        isCheckingTools = true
        tools = await finder().report()
        isCheckingTools = false
        await refresh()
    }

    func setToolsFolder(_ url: URL?) {
        settings.setToolsFolder(url)
        Task { await refreshTools() }
    }

    func chooseToolsFolder() {
        Task {
            if let url = await FilePicker.folder(title: "Extra Tools Folder", message: "Choose a folder that contains cmake, ninja or git.") { setToolsFolder(url) }
        }
    }

    // MARK: Project settings

    func setConfiguration(_ configuration: BuildConfiguration) { change { $0.buildConfiguration = configuration } }
    func setJobs(_ jobs: Int?) { change { $0.buildJobs = jobs } }
    func allowImportWrites() { change { $0.allowsImportWrites = true } }

    func use(_ sdk: SDKInstallation) {
        change {
            $0.sdkVersion = sdk.version
            $0.sdkCommit = sdk.commit
        }
    }

    private func change(_ edit: (inout Project) -> Void) {
        guard var project, !isBusy else { return }
        edit(&project)
        guard project != self.project else { return }
        self.project = project
        let changed = project
        Task {
            do { await projectChanged(try await store.save(changed)) } catch {
                report(error, "The project could not be saved")
                if let old = try? await store.load(changed.id) { await show(old) }
            }
        }
    }

    // MARK: Steps

    func createProject(replacing: Bool = false) {
        step { try await self.recompiler.createProject($0, sdk: $1, replacing: replacing, onEvent: $2) }
    }

    func generate(force: Bool = false, ignoringStamp: Bool = false) {
        step { try await self.recompiler.generate($0, sdk: $1, force: force, ignoringStamp: ignoringStamp, onEvent: $2) }
    }

    func build(clean: Bool = false) {
        step { try await self.recompiler.build($0, sdk: $1, clean: clean, onEvent: $2) }
    }

    // MARK: PS5 steps

    func unpackForPS5() { step { try await self.recompiler.unpackForPS5($0, sdk: $1, onEvent: $2) } }

    func buildForPS5() {
        guard let kit = ps5Kit else { return }
        step { try await self.recompiler.buildForPS5($0, sdk: $1, kit: kit, onEvent: $2) }
    }

    func packageForPS5() {
        guard let kit = ps5Kit else { return }
        step { try await self.recompiler.finishPackage($0, sdk: $1, kit: kit, onEvent: $2) }
    }

    /// Runs every step from the game of the active project to a `.pkg`. `log` is the game's log from the console, to repair what stopped it there first.
    func makePackage(learningFrom log: URL? = nil) {
        guard !isBusy else { return }
        startPackage(learningFrom: log)
    }

    /// The same for the queue, which waits for the end. `nil` when it could not start.
    func makePackageInQueue(withoutMissingDiscs: Bool, isUpdate: Bool = false) async -> Automatic? {
        guard let id = project?.id, !isWorking else { return nil }
        startPackage(learningFrom: nil, withoutMissingDiscs: withoutMissingDiscs, isUpdate: isUpdate)
        await work?.value
        return automatic.flatMap { $0.projectID == id ? $0 : nil }
    }

    private func startPackage(learningFrom log: URL?, withoutMissingDiscs: Bool = false, isUpdate: Bool = false) {
        guard let project, !isWorking else { return }
        begin()
        shown = nil
        problems = []
        automatic = Automatic(projectID: project.id, isFromQueue: isQueueRunning, isUpdate: isUpdate)
        let id = project.id
        work = Task {
            let queue = EventQueue<AutomaticEvent>(), setup = EventQueue<SDKSetupEvent>()
            let reader = follow(queue) { self.receive($0) }, setupReader = follow(setup) { self.receive($0) }
            await willRun()
            do {
                let kit = try findPS5Kit()
                if let log {
                    automatic?.notes += try await packager.learn(from: log, project: project)
                }
                let sdk = try await manager.current { setup.add($0) }
                let ask = askForDiscs
                let package = try await packager.run(id, sdk: sdk, kit: kit, isUpdate: isUpdate, askForDiscs: { withoutMissingDiscs ? $0 : try await ask($0) }) { queue.add($0) }
                automatic?.package = package
            } catch is CancellationError {
                automatic?.wasCancelled = true
            } catch {
                automatic?.error = AppError.wrap(error, title: isUpdate ? "The update could not be made" : "The .pkg could not be made", suggestion: "Try again.")
            }
            reader.cancel()
            setupReader.cancel()
            queue.take().forEach(receive)
            setupStep = nil
            setupBytes = nil
            automatic?.isRunning = false
            end()
            if let project = try? await store.load(id) { await projectChanged(project) }
        }
    }

    /// The chosen folders, or the ones in the folder the app was built in.
    private func findPS5Kit() throws -> PS5Kit {
        if let ps5Kit { return ps5Kit }
        guard let kit = nearKit else {
            throw AppError(title: "The PS5 build tools are not set up", explanation: "The app needs them once, before the first package.", suggestion: "Choose Set Up on the Make .pkg page.")
        }
        settings.setPS5BackendFolder(kit.backend)
        settings.setPS5ToolchainFolder(kit.toolchain)
        ps5KitFound()
        return kit
    }

    private func receive(_ event: AutomaticEvent) {
        switch event {
        case .step(let step): automatic?.step = step
        case .note(let note): automatic?.notes.append(note)
        case .run(let event): receive(event)
        }
    }

    /// An empty title or id goes back to the standard one.
    func setPS5(title: String, appID: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines), appID = appID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard appID.isEmpty || PS5Output.isAppID(appID) else {
            report(AppError(title: "The app id is not in the right form", explanation: "“\(appID)” is not PPSA with five digits.", suggestion: "Use an id such as PPSA90123, and another one for each game."), "")
            return
        }
        change {
            $0.ps5Title = title.isEmpty || title == $0.displayName ? nil : title
            $0.ps5AppID = appID.isEmpty ? nil : appID
        }
    }

    func choosePS5Icon() {
        Task {
            guard let ps5, let picture = await FilePicker.file(title: "PS5 Icon", message: "Choose a picture. A square of 512 by 512 pixels is made from its middle.") else { return }
            do { try ps5.setIcon(from: picture) } catch { report(error, "The icon could not be saved") }
            if let project { readPS5(project) }
        }
    }

    func removePS5Icon() {
        do { try ps5?.removeIcon() } catch { report(error, "The icon could not be removed") }
        if let project { readPS5(project) }
    }

    /// The next .pkg has it.
    func setNamesPicture(_ on: Bool) {
        do { try ps5?.setNamesPicture(on) } catch { report(error, "The setting could not be saved") }
        if let project { readPS5(project) }
    }

    /// The next .pkg has it.
    func setHoldsAt30(_ on: Bool) {
        do { try ps5?.setHoldsAt30(on) } catch { report(error, "The setting could not be saved") }
        if let project { readPS5(project) }
    }

    /// The next .pkg has it.
    func setShowsPS5Buttons(_ on: Bool) {
        do { try ps5?.setShowsPS5Buttons(on) } catch { report(error, "The setting could not be saved") }
        if let project { readPS5(project) }
    }

    private func readPS5(_ project: Project) {
        let output = PS5Output(project)
        ps5 = output
        ps5State = PS5State(hasGame: output.hasGame, hasProgram: output.hasProgram, hasIcon: output.hasIcon, namesPicture: output.namesPicture, holdsAt30: output.holdsAt30, showsPS5Buttons: output.showsPS5Buttons, package: output.package, made: output.made)
    }

    func cancel() {
        guard isWorking else { return }
        isCancelling = true
        work?.cancel()
    }

    /// Cancels and waits until the tool has ended and the run is saved.
    func stop() async {
        cancel()
        await work?.value
    }

    private func step(_ run: @escaping (Project, SDKInstallation, @escaping Recompiler.Handler) async throws -> ToolRun) {
        guard let project, let sdk, !isBusy else { return }
        begin()
        shown = nil
        problems = []
        let id = project.id
        work = Task {
            let queue = EventQueue<RunEvent>()
            let reader = follow(queue) { self.receive($0) }
            await willRun()
            do {
                _ = try await run(project, sdk) { queue.add($0) }
            } catch is CancellationError {
                // Cancelled before a tool started, so there is no run to record.
            } catch {
                report(error, "The step could not run")
            }
            reader.cancel()
            queue.take().forEach(receive)
            end()
            if let project = try? await store.load(id) { await projectChanged(project) }
        }
    }

    private func begin() {
        startedAt = .now
        isCancelling = false
        clearOutput()
    }

    private func end() {
        startedAt = nil
        isCancelling = false
        activity = nil
    }

    private func clearOutput() {
        console = []
        hiddenLines = 0
        lineCount = 0
        activity = nil
    }

    private func receive(_ event: RunEvent) {
        switch event {
        case .started(let run):
            shown = run
            problems = []
            activity = nil
        case .line(let line): add(line)
        case .activity(let activity): self.activity = activity
        case .finished(let run, let diagnostics):
            shown = run
            problems = diagnostics
        }
    }

    private func add(_ line: OutputLine) {
        console.append(ConsoleLine(id: lineCount, line: line))
        lineCount += 1
        // Removing a block at a time keeps this cheap.
        if console.count > Self.consoleLimit + 500 {
            hiddenLines += 500
            console.removeFirst(500)
        }
    }

    /// Hands events to the page ten times a second, so that fast output does not slow the window down.
    private func follow<Event>(_ queue: EventQueue<Event>, _ receive: @escaping (Event) -> Void) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                queue.take().forEach(receive)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: History

    /// Shows an earlier run with its log file.
    func select(_ run: ToolRun) {
        guard !isBusy, let project else { return }
        clearOutput()
        shown = run
        problems = []
        Task {
            do {
                let diagnostics = try await store.diagnostics(run: run.id, project: project.id)
                let file = run.logFile
                let lines = await Task.detached { () -> [String]? in
                    guard let file, let data = try? Data(contentsOf: file) else { return nil }
                    var lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
                    if lines.last?.isEmpty == true { lines.removeLast() }
                    return lines
                }.value
                guard shown?.id == run.id, !isBusy else { return }
                problems = diagnostics
                clearOutput()
                if let lines {
                    hiddenLines = max(0, lines.count - Self.consoleLimit)
                    for text in lines.suffix(Self.consoleLimit) {
                        add(text.hasPrefix("# ") ? OutputLine(.app, String(text.dropFirst(2))) : OutputLine(.stdout, text))
                    }
                } else {
                    add(OutputLine(.app, "The log file of this run is not there any more."))
                }
            } catch {
                report(error, "The run could not be read")
            }
        }
    }

    // MARK: SDK setup

    func openSetup() {
        setupError = nil
        isSettingUpSDK = true
        Task { await refreshTools() }
    }

    func installSDK() { setUp { try await self.manager.installPackage(onEvent: $0) } }
    func buildSDK() { setUp { try await self.manager.buildFromSource(onEvent: $0) } }
    func addSDK(_ folder: URL) { setUp { _ in try await self.manager.add(folder: folder) } }

    /// CMake and Ninja, for programs that run on this Mac.
    func downloadMacTools() {
        guard !isBusy else { return }
        begin()
        shown = nil
        problems = []
        work = Task {
            let queue = EventQueue<SDKSetupEvent>()
            let reader = follow(queue) { self.receive($0) }
            queue.add(.step("Downloading CMake and Ninja"))
            do {
                try await macTools.install(logger: logger) { event in
                    switch event {
                    case .bytes(_, let bytes): queue.add(.bytes(bytes))
                    case .line(let line): queue.add(.line(line))
                    case .activity(let activity): queue.add(.activity(activity))
                    case .step, .noUpdates: break
                    }
                }
            } catch is CancellationError {
                // The half finished files are removed.
            } catch {
                report(error, "CMake and Ninja could not be set up")
            }
            reader.cancel()
            queue.take().forEach(receive)
            setupStep = nil
            setupBytes = nil
            end()
            await refreshTools()
        }
    }

    func chooseSDK() {
        Task {
            if let url = await FilePicker.folder(title: "ReXGlue SDK", message: "Choose an unpacked ReXGlue SDK, with bin and lib inside.") { addSDK(url) }
        }
    }

    func remove(_ sdk: SDKInstallation) {
        guard !isBusy else { return }
        Task {
            do { try await manager.remove(sdk.id) } catch { report(error, "The SDK could not be removed from the list") }
            await refresh()
        }
    }

    private func setUp(_ run: @escaping (@escaping SDKManager.Handler) async throws -> SDKInstallation) {
        guard !isBusy else { return }
        begin()
        shown = nil
        problems = []
        setupError = nil
        work = Task {
            let queue = EventQueue<SDKSetupEvent>()
            let reader = follow(queue) { self.receive($0) }
            var installed = false
            do {
                _ = try await run { queue.add($0) }
                installed = true
            } catch is CancellationError {
                // The person cancelled, and the half finished files are removed.
            } catch {
                setupError = AppError.wrap(error, title: "ReXGlue could not be set up", suggestion: "Try again.")
            }
            reader.cancel()
            queue.take().forEach(receive)
            setupStep = nil
            setupBytes = nil
            end()
            await refresh()
            if installed {
                isSettingUpSDK = false
                sdkChanged()
            }
        }
    }

    private func receive(_ event: SDKSetupEvent) {
        switch event {
        case .step(let step):
            setupStep = step
            setupBytes = nil
            activity = nil
        case .bytes(let bytes): setupBytes = bytes
        case .activity(let activity): self.activity = activity
        case .line(let line): add(line)
        }
    }
}

/// Events from the threads of a running tool, until the page takes them.
final class EventQueue<Event: Sendable>: Sendable {
    private let events = OSAllocatedUnfairLock<[Event]>(initialState: [])

    func add(_ event: Event) { events.withLock { $0.append(event) } }

    func take() -> [Event] {
        events.withLock { events in
            defer { events = [] }
            return events
        }
    }
}
