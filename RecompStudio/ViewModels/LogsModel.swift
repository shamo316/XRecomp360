import AppKit
import Observation
import RecompStudioCore

@MainActor @Observable
final class LogsModel {
    private(set) var entries: [LogEntry] = []
    private(set) var fileProblem: String?
    var minimumLevel: LogLevel = .debug
    var search = ""

    @ObservationIgnored private let logger: AppLogger
    @ObservationIgnored private var observer: Task<Void, Never>?

    init(logger: AppLogger) { self.logger = logger }

    func start() {
        guard observer == nil else { return }
        let logger = self.logger
        observer = Task { [weak self] in
            let changes = logger.changes()
            self?.entries = logger.entries
            for await _ in changes {
                // About ten updates each second at most.
                try? await Task.sleep(for: .milliseconds(100))
                let problem = await Task.detached { logger.file.flush() }.value
                self?.entries = logger.entries
                self?.fileProblem = problem
            }
        }
    }

    var visible: [LogEntry] {
        entries.filter {
            $0.level >= minimumLevel
                && (search.isEmpty || $0.message.localizedCaseInsensitiveContains(search) || $0.category.localizedCaseInsensitiveContains(search))
        }
    }

    var currentFile: URL { logger.currentFile }

    func copyVisible() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(visible.map(\.line).joined(separator: "\n"), forType: .string)
    }
}
