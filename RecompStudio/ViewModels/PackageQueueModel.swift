import Foundation
import Observation
import RecompStudioCore

/// Makes the packages of the games one after another, after Start. A game that fails does not stop the ones after it. Cancel stops the game, and the rest needs a new Start.
@MainActor @Observable
final class PackageQueueModel {
    struct Result {
        var state: PackageQueue.State
        var warnings: [String] = []
    }

    private(set) var queue = PackageQueue()
    private(set) var isRunning = false { didSet { runningChanged(isRunning) } }
    /// True while the next game waits for a sheet to be closed or for other work to end.
    private(set) var isHeld = false

    /// Makes one package. It throws when the game could not even be started.
    @ObservationIgnored var make: (PackageQueue.Item) async throws -> Result = { _ in Result(state: .cancelled) }
    @ObservationIgnored var isFree: () -> Bool = { true }
    @ObservationIgnored var runningChanged: (Bool) -> Void = { _ in }
    @ObservationIgnored var report: (any Error) -> Void = { _ in }
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private(set) var isStopping = false

    /// Nothing is made before `start`.
    func add(_ discs: [GameDisc]) { queue.add(discs) }
    func insert(_ disc: GameDisc, into id: UUID) -> Bool { queue.insert(disc, into: id) }
    func goWithoutDiscs(_ id: UUID) { queue.goWithoutDiscs(id) }

    func set(_ switches: PackageQueue.Switches, for id: UUID) { queue.set(switches, for: id) }
    func warn(_ id: UUID, _ warnings: [String]) { queue.warn(id, warnings) }

    /// Only this game starts, the chosen ones still wait for Start.
    func retry(_ id: UUID) {
        queue.retry(id)
        runIfNeeded()
    }

    func remove(_ id: UUID) { queue.remove(id) }
    func removeFinished() { queue.removeFinished() }
    func rename(_ id: UUID, _ name: String) { queue.rename(id, name) }

    /// The chosen games get their turn, after the ones that wait already.
    func start() {
        queue.start()
        runIfNeeded()
    }

    private func runIfNeeded() {
        guard !isRunning, queue.waiting > 0 else { return }
        isRunning = true
        isStopping = false
        work = Task {
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Making PS5 packages")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            await run()
        }
    }

    /// Starts no other game, and waits until the present one has ended. The caller cancels that one.
    func stop() async {
        isStopping = true
        await work?.value
    }

    private func run() async {
        defer {
            queue.holdBack()
            isHeld = false
            isRunning = false
        }
        while queue.waiting > 0 {
            while !isFree(), !isStopping {
                isHeld = true
                try? await Task.sleep(for: .milliseconds(300))
            }
            isHeld = false
            guard !isStopping, let item = queue.startNext() else { return }
            do {
                let result = try await make(item)
                queue.finish(item.id, result.state, warnings: result.warnings)
                if result.state == .cancelled { return }
            } catch {
                queue.finish(item.id, .failed(AppError.wrap(error, title: "The game could not be used", suggestion: "Choose it again.")))
                // The list is on the page only when there are several games.
                if queue.items.count == 1 { report(error) }
            }
        }
    }
}
