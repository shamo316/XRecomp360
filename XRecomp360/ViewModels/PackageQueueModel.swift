import Foundation
import Observation
import XRecomp360Core

/// Makes the packages of the games one after another, after Start. A game that fails does not stop the ones after it. Cancel stops the game, and the rest stays in the queue until Continue.
@MainActor @Observable
final class PackageQueueModel {
    struct Result {
        var state: PackageQueue.State
        var warnings: [String] = []
        var log: URL?
        var made: GameVersion?
    }

    private(set) var queue = PackageQueue() { didSet { keep() } }
    /// The games that wait were in the queue when the app ended.
    private(set) var isFromLastTime = false
    private(set) var isRunning = false { didSet { runningChanged(isRunning) } }
    /// True while the next game waits for a sheet to be closed or for other work to end.
    private(set) var isHeld = false

    /// Makes one package. It throws when the game could not even be started.
    @ObservationIgnored var make: (PackageQueue.Item) async throws -> Result = { _ in Result(state: .cancelled) }
    @ObservationIgnored var isFree: () -> Bool = { true }
    @ObservationIgnored var runningChanged: (Bool) -> Void = { _ in }
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private(set) var isStopping = false
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let logger: AppLogger
    @ObservationIgnored private var written: Data?
    @ObservationIgnored private var isKept = false

    init(file: URL, logger: AppLogger) {
        self.file = file
        self.logger = logger
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            queue = try PackageQueue(kept: data)
            written = data
            isFromLastTime = queue.held > 0
            if !queue.items.isEmpty { logger.info("Queue", "\(queue.items.count) games are still there from the last time.") }
        } catch { logger.warning("Queue", "The kept queue could not be read: \(error.localizedDescription)") }
    }

    /// Before the app quits. The game that is stopped for that stays in the kept queue.
    func keepAsItIs() { isKept = true }

    /// After every change, so that a crash loses nothing.
    private func keep() {
        guard !isKept, let data = try? queue.kept(), data != written else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            written = data
        } catch { logger.warning("Queue", "The queue could not be kept for the next time: \(error.localizedDescription)") }
    }

    /// Nothing is made before `start`.
    func add(_ discs: [GameDisc]) { queue.add(discs) }
    func insert(_ disc: GameDisc, into id: UUID) -> Bool { queue.insert(disc, into: id) }
    func goWithoutDiscs(_ id: UUID) { queue.goWithoutDiscs(id) }

    func set(_ switches: PackageQueue.Switches, for id: UUID) { queue.set(switches, for: id) }
    /// Gives back what belongs to another game.
    func add(_ addOns: [GameAddOn], to id: UUID) -> [GameAddOn] { queue.add(addOns, to: id) }
    func removeAddOn(_ addOn: GameAddOn.ID, from id: UUID) { queue.removeAddOn(addOn, from: id) }
    func warn(_ id: UUID, _ warnings: [String]) { queue.warn(id, warnings) }

    func addUpdate(of project: UUID, disc: GameDisc, name: String) {
        queue.addUpdate(of: project, disc: disc, name: name)
        runIfNeeded()
    }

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

    /// Goes on with the games that a Cancel has held back.
    func resume() {
        isFromLastTime = false
        queue.resume()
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
            if queue.waiting > 0 { isFromLastTime = false }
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
                queue.finish(item.id, result.state, warnings: result.warnings, log: result.log, made: result.made)
                if result.state == .cancelled { return }
            } catch {
                queue.finish(item.id, .failed(AppError.wrap(error, title: "The game could not be used", suggestion: "Choose it again.")))
            }
        }
    }
}
