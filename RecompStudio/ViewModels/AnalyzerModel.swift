import Foundation
import Observation
import RecompStudioCore

/// What the Game Analyzer and Compatibility pages show about the active project.
@MainActor @Observable
final class AnalyzerModel {
    enum Sheet: Identifiable {
        case hint(FunctionHint?), hook(FunctionEntry), test(Subject, title: String, digest: String), module, release, profile(ProfileProposal), exportProfile

        var id: String {
            switch self {
            case .hint(let hint): "hint \(hint?.address ?? 0)"
            case .hook(let entry): "hook \(entry.id)"
            case .test(let subject, _, _): "test \(subject)"
            case .module: "module"
            case .release: "release"
            case .profile(let proposal): "profile \(proposal.id)"
            case .exportProfile: "exportProfile"
            }
        }
    }

    private(set) var project: Project?
    private(set) var snapshot: AnalysisSnapshot?
    /// What runs now. `nil` when nothing does.
    private(set) var activity: String?
    /// Why the last automatic update did not work.
    private(set) var problem: AppError?
    var sheet: Sheet?
    /// Profiles of the app that match the shown module and are not applied.
    private(set) var suggestions: [GameProfile] = []

    var selectedModule: Int64? { didSet { if oldValue != selectedModule { moduleChanged() } } }
    var search = "" { didSet { if oldValue != search { filter() } } }
    var status: FunctionStatus? { didSet { if oldValue != status { filter() } } }
    var sort = FunctionSort() { didSet { if oldValue != sort { filter() } } }
    var selectedFunction: UInt32? { didSet { if oldValue != selectedFunction { loadCalls() } } }
    private(set) var rows: [FunctionEntry] = []
    /// Goes up when `rows` changes, so that the table compares one number and not every row.
    private(set) var rowsVersion = 0
    private(set) var statusCounts: [FunctionStatus: Int] = [:]
    private(set) var callers: [UInt32] = []
    private(set) var callees: [UInt32] = []

    @ObservationIgnored var report: (any Error, String) -> Void = { _, _ in }
    @ObservationIgnored var sdk: () -> SDKInstallation? = { nil }
    @ObservationIgnored let analyzer: GameAnalyzer
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var calls: Task<Void, Never>?

    init(environment: AppEnvironment) {
        analyzer = environment.analyzer
        store = environment.store
    }

    var isBusy: Bool { activity != nil }
    var module: GameModule? { snapshot?.modules.first { $0.id == selectedModule } ?? snapshot?.modules.first }
    var entries: [FunctionEntry]? { module.flatMap { snapshot?.entries[$0.id] } }
    var selectedEntry: FunctionEntry? { selectedFunction.flatMap { address in entries?.first { $0.id == address } } }
    var hints: [FunctionHint] { module.flatMap { snapshot?.hints[$0.id] } ?? [] }
    var profiles: [GameProfile] { module.flatMap { snapshot?.profiles[$0.id] } ?? [] }
    /// XRecomp360 writes hints, modules and releases into the manifest, which it only does for its own projects.
    var managesFiles: Bool { project?.origin == .created }

    // MARK: Loading

    /// Reads the project again. It reads executables and function lists only where something is new.
    func show(_ project: Project?) async {
        await stop()
        if self.project?.id != project?.id {
            snapshot = nil
            selectedModule = nil
            selectedFunction = nil
            search = ""
            status = nil
            sheet = nil
        }
        self.project = project
        problem = nil
        filter()
        guard let project else { return }
        start("Reading the analysis", isQuiet: true) { try await self.analyzer.update(project, sdk: self.sdk()) }
    }

    func reload() {
        guard let project, !isBusy else { return }
        start("Reading the analysis", isQuiet: true) { try await self.analyzer.update(project, sdk: self.sdk()) }
    }

    /// Reads every executable again.
    func analyze() {
        guard let project, let sdk = sdk(), !isBusy else { return }
        start("Reading the executables. The first time, this builds a small helper program.") {
            try await self.analyzer.analyze(project, sdk: sdk)
            try await self.analyzer.importFunctions(project)
        }
    }

    /// Ends the current work and waits for it, before a tool changes the files.
    func stop() async {
        work?.cancel()
        await work?.value
    }

    func cancel() { work?.cancel() }

    private func start(_ title: String, isQuiet: Bool = false, _ run: @escaping () async throws -> Void) {
        guard let project else { return }
        activity = title
        problem = nil
        work = Task {
            do {
                try await run()
            } catch is CancellationError {
                activity = nil
                return
            } catch {
                let wrapped = AppError.wrap(error, title: "The game could not be analyzed", suggestion: "Try again. The Logs page has more information.")
                if isQuiet { problem = wrapped } else { report(wrapped, wrapped.title) }
            }
            // What was read before stays on the page.
            do {
                let result = try await analyzer.snapshot(project)
                if !Task.isCancelled, self.project?.id == project.id { receive(result) }
            } catch is CancellationError {
            } catch {
                report(error, "The analysis could not be read")
            }
            activity = nil
        }
    }

    private func receive(_ result: AnalysisSnapshot) {
        snapshot = result
        if !result.modules.contains(where: { $0.id == selectedModule }) { selectedModule = result.modules.first?.id }
        filter()
        loadCalls()
        findSuggestions()
    }

    private func moduleChanged() {
        selectedFunction = nil
        filter()
        findSuggestions()
    }

    private func findSuggestions() {
        let applied = Set(profiles.map(\.name))
        suggestions = managesFiles ? module?.info.map { analyzer.matchingProfiles(for: $0).filter { !applied.contains($0.name) } } ?? [] : []
    }

    private func filter() {
        let all = entries ?? []
        statusCounts = Dictionary(uniqueKeysWithValues: FunctionStatus.allCases.map { status in (status, all.count { $0.statuses.contains(status) }) })
        rows = FunctionFilter(search: search, status: status, sort: sort).apply(to: all)
        rowsVersion += 1
    }

    private func loadCalls() {
        calls?.cancel()
        (callers, callees) = ([], [])
        guard let project, let module, let address = selectedFunction else { return }
        calls = Task {
            let from = try? await store.callers(of: address, module: module.id, for: project.id)
            let to = try? await store.callees(of: address, module: module.id, for: project.id)
            guard !Task.isCancelled, selectedFunction == address else { return }
            (callers, callees) = (from ?? [], to ?? [])
        }
    }

    /// Selects a function, and removes a filter that hides it.
    func show(function address: UInt32) {
        if !rows.contains(where: { $0.id == address }) {
            search = ""
            status = nil
        }
        selectedFunction = address
    }

    func name(of address: UInt32) -> String { entries?.first { $0.id == address }?.function.name ?? address.hexAddress }

    // MARK: Changes

    /// Runs a change and reads the project again. A sheet shows the error that this returns.
    func perform(_ title: String, _ change: @escaping (Project) async throws -> Void) async -> AppError? {
        guard let project else { return nil }
        await stop()
        var failure: AppError?
        activity = title
        do { try await change(project) } catch is CancellationError {} catch {
            failure = AppError.wrap(error, title: "The change could not be made", suggestion: "Try again. The Logs page has more information.")
        }
        do { receive(try await analyzer.snapshot(project)) } catch { report(error, "The analysis could not be read") }
        activity = nil
        return failure
    }

    /// The same for a button outside a sheet.
    func change(_ title: String, _ change: @escaping (Project) async throws -> Void) {
        guard !isBusy else { return }
        Task { if let error = await perform(title, change) { report(error, error.title) } }
    }

    func setNote(_ text: String, on subject: Subject) { change("Saving the note") { try await self.store.setNote(text, on: subject, for: $0.id) } }
    func remove(_ evidence: Evidence) { change("Removing the test result") { try await self.store.removeEvidence(evidence.id, for: $0.id) } }

    func addTest(_ draft: EvidenceDraft, on subject: Subject, digest: String) async -> AppError? {
        await perform("Saving the test result") { try await self.store.addEvidence(draft, on: subject, codeDigest: digest, for: $0.id) }
    }

    func save(_ hint: FunctionHint, module: Int64) async -> AppError? {
        await perform("Saving the hint") { try await self.store.saveHints([hint], module: module, for: $0.id) }
    }

    func remove(_ hint: FunctionHint) {
        guard let module else { return }
        change("Removing the hint") { try await self.store.removeHint(hint.address, module: module.id, for: $0.id) }
    }

    func createHook(_ template: HookTemplate, for entry: FunctionEntry, name: String?, value: UInt32, address: UInt32?) async -> AppError? {
        guard let module else { return nil }
        return await perform("Writing the hook") { try await self.analyzer.createHook(template, for: entry.function, name: name, value: value, at: address, module: module, project: $0) }
    }

    /// Takes the record of a hook away that is not in the sources any more.
    func forget(_ hook: HookRecord) { change("Removing the record") { try await self.store.removeHook(hook.name, module: hook.moduleID, for: $0.id) } }

    func otherExecutables() async throws -> [ExecutableFile] {
        guard let project, let sdk = sdk() else { return [] }
        return try await analyzer.otherExecutables(project, sdk: sdk)
    }

    func addModule(_ file: ExecutableFile) async -> AppError? {
        guard let sdk = sdk() else { return nil }
        return await perform("Reading the module") { try await self.analyzer.addModule(file, to: $0, sdk: sdk) }
    }

    func remove(_ module: GameModule) { change("Removing the module") { try await self.store.removeModule(module.id, for: $0.id) } }
    func remove(_ release: GameRelease) { change("Removing the release") { try await self.store.removeRelease(release.id, for: $0.id) } }

    func addRelease(_ name: String, mainName: String?, file: URL, entrypoint: String) async -> AppError? {
        guard let sdk = sdk() else { return nil }
        return await perform("Reading the release") {
            try await self.analyzer.addRelease(name, mainName: mainName, source: try GameSourceDetector.detect(file), entrypoint: entrypoint, to: $0, sdk: sdk)
        }
    }

    // MARK: Profiles and reports

    func propose(_ profile: GameProfile) {
        guard let project, let module, !isBusy else { return }
        Task {
            do { sheet = .profile(try await analyzer.proposal(profile, module: module, project: project)) } catch { report(error, "The profile cannot be used") }
        }
    }

    func importProfile() {
        Task {
            guard let url = await FilePicker.file(title: "Import Profile", message: "Choose an XRecomp360 game profile. Nothing changes until you have seen what is in it.") else { return }
            do { propose(try GameProfile.parse(Data(contentsOf: url))) } catch { report(error, "The profile could not be read") }
        }
    }

    func apply(_ proposal: ProfileProposal) async -> AppError? {
        guard let module else { return nil }
        return await perform("Applying the profile") { try await self.analyzer.apply(proposal, module: module, project: $0) }
    }

    func remove(_ profile: GameProfile) {
        guard let module else { return }
        change("Removing the profile") { try await self.store.removeProfile(profile.name, module: module.id, for: $0.id) }
    }

    func exportProfile(name: String, author: String, licence: String) async -> AppError? {
        guard let project, let module else { return nil }
        do {
            let data = try await analyzer.makeProfile(name: name, author: author, licence: licence, module: module, project: project).data()
            try await save(data, as: "\(project.rexName) profile.json", title: "Export Profile")
            return nil
        } catch {
            return AppError.wrap(error, title: "The profile could not be exported", suggestion: "Choose another place and try again.")
        }
    }

    func export(_ kind: ReportKind, as format: ReportFormat) {
        guard let project, let snapshot else { return }
        Task {
            do {
                let content = snapshot.report
                let text = await Task.detached { ReportWriter.write(kind, as: format, content) }.value
                try await save(Data(text.utf8), as: "\(project.rexName) \(kind.rawValue).\(format.fileExtension)", title: "Export \(kind.title)")
            } catch {
                report(error, "The report could not be exported")
            }
        }
    }

    private func save(_ data: Data, as name: String, title: String) async throws {
        guard let url = await FilePicker.save(title: title, name: name) else { return }
        // A folder with game files is never written to.
        for release in snapshot?.facts.releases ?? [] {
            if let source = release.source { try PathValidator.checkSeparate(url, role: "exported file", from: source.url) }
        }
        try data.write(to: url, options: .atomic)
    }
}
