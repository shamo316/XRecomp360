import Foundation
import Observation
import XRecomp360Core

@MainActor @Observable
final class DashboardModel {
    struct Statistic: Identifiable {
        let title: String
        let value: Availability<String>
        var id: String { title }
    }

    struct Warning: Identifiable {
        enum Action { case chooseGame, chooseExecutable, acceptCurrent }
        let id: String
        let message: String
        let actions: [Action]
    }

    private(set) var project: Project?
    private(set) var source: SourceStatus?
    private(set) var events: [ProjectEvent] = []
    private(set) var checkError: String?
    private(set) var builds: [ToolRun] = []
    private(set) var lastCodegen: ToolRun?
    /// Clean Up in Settings removes the code of finished games.
    private var codeWasRemoved = false
    private var unresolved: Availability<String> = .unavailable(reason: "No code generated yet")
    /// Set while the app reads the executable.
    private(set) var reading: HashProgress?
    private(set) var isReading = false

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var cancelReading: (() -> Void)?

    init(store: any ProjectStoring) { self.store = store }

    func show(_ project: Project) async throws {
        self.project = project
        let runs = try await store.runs(for: project.id, limit: 200)
        builds = Array(runs.filter { $0.kind == .build && $0.outcome != .running }.prefix(10))
        lastCodegen = runs.first { $0.kind == .codegen && ($0.outcome == .succeeded || $0.outcome == .failed) }
        codeWasRemoved = lastCodegen?.outcome == .succeeded && !Recompiler.hasCode(project)
        unresolved = try await unresolvedCalls(project)
        events = try await store.events(for: project.id, limit: 20)
        checkSource()
    }

    private func unresolvedCalls(_ project: Project) async throws -> Availability<String> {
        guard let run = lastCodegen else { return .unavailable(reason: "No code generated yet") }
        guard run.sdkVersion.map(ReXGlueOutputParser.knows) == true else { return .unavailable(reason: "XRecomp360 cannot read the output of this ReXGlue version") }
        let addresses = try await store.diagnostics(run: run.id, project: project.id).filter { $0.category == "UnresolvedCall" }.compactMap(\.address)
        // A run can fail before ReXGlue looks for them.
        if addresses.isEmpty, run.outcome != .succeeded { return .unavailable(reason: "The last run failed before this was known") }
        return .available(Set(addresses).count.formatted())
    }

    func clear() {
        check?.cancel()
        project = nil
        builds = []
        lastCodegen = nil
        source = nil
        events = []
        checkError = nil
    }

    /// Compares the game file with its record. An executable is read completely.
    func checkSource() {
        guard let id = project?.id else { return }
        check?.cancel()
        source = nil
        checkError = nil
        let store = self.store
        check = Task {
            do {
                let status = try await whileReading { try await store.checkSource(id, progress: $0) }
                if !Task.isCancelled, project?.id == id { source = status }
            } catch is CancellationError {
                if !Task.isCancelled, project?.id == id { checkError = "The check was cancelled." }
            } catch {
                if !Task.isCancelled, project?.id == id { checkError = (error as? AppError)?.explanation ?? error.localizedDescription }
            }
        }
    }

    func cancelRead() { cancelReading?() }

    /// Runs work that reads a large file, with real byte counts and a way to cancel.
    func whileReading<T: Sendable>(_ work: @escaping @Sendable (@escaping HashProgressHandler) async throws -> T) async throws -> T {
        let (stream, continuation) = AsyncStream<HashProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task.detached {
            defer { continuation.finish() }
            return try await work { continuation.yield($0) }
        }
        isReading = true
        cancelReading = { task.cancel() }
        return try await withTaskCancellationHandler {
            for await progress in stream { reading = progress }
            defer {
                if !Task.isCancelled {
                    isReading = false
                    reading = nil
                    cancelReading = nil
                }
            }
            return try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Nothing here is estimated. A value without a source says so.
    func statistics(_ analysis: AnalysisSnapshot?) -> [Statistic] {
        func describe(_ run: ToolRun?, _ missing: String) -> Availability<String> {
            run.map { .available("\($0.outcomeTitle), \($0.startedAt.formatted(date: .abbreviated, time: .shortened))") } ?? .unavailable(reason: missing)
        }
        let functions = analysis.flatMap { $0.entries.isEmpty ? nil : $0.entries.values.flatMap(\.self) }
        let wasRead = analysis?.modules.contains { $0.info != nil } == true
        func count(_ value: Int?) -> Availability<String> { value.map { .available($0.formatted()) } ?? .unavailable(reason: "No function list yet") }
        let missing: Availability<String> = if !wasRead { .unavailable(reason: "The executable has not been read yet") }
            else if analysis?.facts.exports == nil { .unavailable(reason: "No export list for this ReXGlue version") }
            else { .available((analysis?.categories.reduce(0) { $0 + $1.missing.count } ?? 0).formatted()) }
        return [
            Statistic(title: "Code generation", value: describe(lastCodegen, "No code generated yet")),
            Statistic(title: "Unresolved functions", value: unresolved),
            Statistic(title: "Generated code size", value: codeWasRemoved ? .unavailable(reason: "Removed after the .pkg was made") : lastCodegen?.generatedBytes.map { .available($0.formatted(.byteCount(style: .file))) }
                ?? .unavailable(reason: lastCodegen == nil ? "No code generated yet" : "The last run wrote no code")),
            Statistic(title: "Last build", value: describe(builds.first, "No build yet")),
            Statistic(title: "Functions discovered", value: count(functions?.count)),
            // A body with an instruction that ReXGlue could not translate is not counted.
            Statistic(title: "Functions translated", value: count(functions?.count { $0.statuses.contains(.generated) && $0.function.untranslated.isEmpty })),
            Statistic(title: "Console functions missing", value: missing),
        ]
    }

    func warnings(_ analysis: AnalysisSnapshot?) -> [Warning] {
        guard let project else { return [] }
        var result: [Warning] = []
        guard let game = project.gameSource else {
            return [.init(id: "game", message: "No game is chosen.", actions: [.chooseGame])]
        }
        let isFolder = game.kind == .folder
        if isFolder, !FileManager.default.fileExists(atPath: game.url.path) {
            return [.init(id: "game", message: "The game folder was not found: \(game.url.path)", actions: [.chooseGame])]
        }
        if !isFolder, lastCodegen?.image == nil, analysis?.modules.first?.info == nil {
            result.append(.init(id: "inside", message: "The executable “\(project.entrypointPath ?? "not set")” inside the \(game.kind == .package ? "package" : "disc image") has not been read yet. That happens once ReXGlue is set up on the Recompiler page.", actions: []))
        }
        let choose: Warning.Action = isFolder ? .chooseExecutable : .chooseGame
        let file = isFolder ? "executable" : "game file"
        switch source {
        case .notChosen:
            result.append(.init(id: "file", message: "No executable is chosen.", actions: [.chooseExecutable]))
        case .missing(let url):
            result.append(.init(id: "file", message: "The \(file) was not found: \(url.path)", actions: [choose]))
        case .unreadable(_, let reason):
            result.append(.init(id: "file", message: "The \(file) could not be read. \(reason)", actions: [choose]))
        case .changed:
            result.append(.init(id: "file", message: "The \(file) is not the one you chose. It changed since then. XRecomp360 did not change it.", actions: [.acceptCurrent, choose]))
        case .unchanged, nil:
            break
        }
        return result
    }
}
