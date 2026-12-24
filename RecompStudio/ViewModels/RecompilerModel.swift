import Foundation
import Observation
import os
import RecompStudioCore

/// The Recompiler page: tools, SDK, the three steps, and the output and history of their runs.
@MainActor @Observable
final class RecompilerModel {
    struct ConsoleLine: Identifiable {
        let id: Int
        let line: OutputLine
    }

    struct PS5State: Equatable {
        var hasGame = false, hasProgram = false, hasIcon = false
        var package: URL?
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
    var isBusy: Bool { startedAt != nil }

    @ObservationIgnored var report: (any Error, String) -> Void = { _, _ in }
    /// Runs before a tool changes the files of the project.
    @ObservationIgnored var willRun: () async -> Void = {}
    @ObservationIgnored var sdkChanged: () -> Void = {}
    /// The folders of the PS5 tools, or `nil` when they are not chosen.
    var ps5Kit: PS5Kit? {
        guard let backend = settings.ps5BackendFolder, let toolchain = settings.ps5ToolchainFolder else { return nil }
        return PS5Kit(backend: backend, toolchain: toolchain)
    }
    private(set) var ps5: PS5Output?
    private(set) var ps5State = PS5State()
    @ObservationIgnored var projectChanged: (Project) async -> Void = { _ in }
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let manager: SDKManager
    @ObservationIgnored private let recompiler: Recompiler
    @ObservationIgnored private let finder: @Sendable () -> ToolFinder
    @ObservationIgnored private let settings: SettingsModel
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lineCount = 0

    init(environment: AppEnvironment) {
        store = environment.store
        manager = environment.sdks
        recompiler = environment.recompiler
        finder = environment.tools
        settings = environment.settings
    }

    var sdk: SDKInstallation? { if case .ready(let sdk) = resolution { sdk } else { nil } }
    var needsImportPermission: Bool { project.map { $0.origin == .importedReXGlue && !$0.allowsImportWrites } ?? false }
    var hasGame: Bool { project?.gameSource != nil && project?.entrypointPath != nil }
    var toolProblems: [ToolReport] { tools.filter { !$0.isReady && !$0.tool.isOnlyForSourceBuild } }

    // MARK: State

    func show(_ project: Project?) async {
        if self.project?.id != project?.id, !isBusy {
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
            hasGeneratedCode = try await store.lastSuccessfulCodegen(for: project.id) != nil
            manifest = try Recompiler.manifest(of: project)
            program = Recompiler.program(of: project)
            readPS5(project)
        } catch {
            report(error, "The state of the project could not be read")
        }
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
        step { try await self.recompiler.packageForPS5($0, sdk: $1, kit: kit, onEvent: $2) }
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

    private func readPS5(_ project: Project) {
        let output = PS5Output(project)
        ps5 = output
        ps5State = PS5State(hasGame: output.hasGame, hasProgram: output.hasProgram, hasIcon: output.hasIcon, package: output.package)
    }

    func cancel() {
        guard isBusy else { return }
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

    func downloadSDK() { setUp { try await self.manager.installPackage(onEvent: $0) } }
    func buildSDK() { setUp { try await self.manager.buildFromSource(onEvent: $0) } }
    func addSDK(_ folder: URL) { setUp { _ in try await self.manager.add(folder: folder) } }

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
private final class EventQueue<Event: Sendable>: Sendable {
    private let events = OSAllocatedUnfairLock<[Event]>(initialState: [])

    func add(_ event: Event) { events.withLock { $0.append(event) } }

    func take() -> [Event] {
        events.withLock { events in
            defer { events = [] }
            return events
        }
    }
}
