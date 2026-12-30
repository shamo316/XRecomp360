import Foundation
import Observation
import XRecomp360Core

/// The setup of the PS5 build tools, for a Mac that has none.
@MainActor @Observable
final class PS5SetupModel {
    private(set) var kit: PS5Kit?
    private(set) var hasStarted = false
    private(set) var step: PS5SetupStep?
    private(set) var download: (name: String, bytes: ByteProgress)?
    private(set) var activity: RunActivity?
    private(set) var lastLine: String?
    private(set) var error: AppError?
    private(set) var startedAt: Date?
    private(set) var isCancelling = false
    private(set) var size: Int64?
    var isRunning: Bool { startedAt != nil }

    let logFile: URL
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private let installer: PS5Installer
    @ObservationIgnored private var work: Task<Void, Never>?

    init(environment: AppEnvironment) {
        installer = environment.ps5Installer
        logFile = environment.setupLog
        refresh()
    }

    var backend: URL? { installer.backend }
    var folder: URL { installer.root }

    func refresh() {
        guard !isRunning else { return }
        kit = installer.kit
        hasStarted = installer.hasStarted
        guard hasStarted else { size = nil; return }
        let folder = folder
        Task { size = await Task.detached { PS5Installer.size(folder) }.value }
    }

    func start() {
        run {
            try await self.installer.install(log: self.logFile, onEvent: $0)
        }
    }

    func remove() { run { _ in try await self.installer.remove() } }

    func cancel() {
        guard isRunning else { return }
        isCancelling = true
        work?.cancel()
    }

    func stop() async {
        cancel()
        await work?.value
    }

    private func run(_ body: @escaping (@escaping PS5Installer.Handler) async throws -> Void) {
        guard !isRunning else { return }
        startedAt = .now
        isCancelling = false
        error = nil
        // The Mac must not fall asleep in the middle of it.
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Setting up the PS5 build tools")
        work = Task {
            let queue = EventQueue<PS5SetupEvent>()
            let reader = Task {
                while !Task.isCancelled {
                    queue.take().forEach(receive)
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            do { try await body { queue.add($0) } } catch is CancellationError {
                // The next setup goes on where this one was.
            } catch {
                self.error = AppError.wrap(error, title: "The setup stopped", suggestion: "Try again. It goes on where it stopped.")
            }
            reader.cancel()
            queue.take().forEach(receive)
            ProcessInfo.processInfo.endActivity(awake)
            (startedAt, download, activity, lastLine) = (nil, nil, nil, nil)
            refresh()
            changed()
        }
    }

    private func receive(_ event: PS5SetupEvent) {
        switch event {
        case .step(let step): (self.step, download, activity, lastLine) = (step, nil, nil, nil)
        case .bytes(let name, let bytes): download = (name, bytes)
        case .activity(let activity): (self.activity, download) = (activity, nil)
        case .noUpdates(let problem): error = problem
        case .line(let line):
            let text = line.text.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, line.source != .app { (lastLine, download) = (text, nil) }
        }
    }
}
