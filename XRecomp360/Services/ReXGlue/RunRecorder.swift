import Foundation
import os

public enum RunEvent: Sendable {
    case started(ToolRun)
    case line(OutputLine)
    case activity(RunActivity)
    case finished(ToolRun, [Diagnostic])
}

/// Receives the lines of one run from the two reader threads. It writes the log file, feeds the parser and passes the lines on.
final class RunRecorder<Parser: OutputParser>: Sendable {
    private struct State {
        var parser: Parser
        var file: FileHandle?
        var activity: RunActivity?
        var writeProblem: String?
    }

    private let state: OSAllocatedUnfairLock<State>
    private let onEvent: @Sendable (RunEvent) -> Void

    init(parser: Parser, logFile: URL, onEvent: @escaping @Sendable (RunEvent) -> Void) throws {
        self.onEvent = onEvent
        do {
            try FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: logFile, options: .withoutOverwriting)
            let file = try FileHandle(forWritingTo: logFile)
            state = OSAllocatedUnfairLock(uncheckedState: State(parser: parser, file: file))
        } catch {
            throw AppError.wrap(error, title: "The log file could not be created", suggestion: "Check that you can write to \(logFile.deletingLastPathComponent().path).")
        }
    }

    func note(_ text: String) { write(OutputLine(.app, text)) }

    func read(_ line: OutputLine) { write(line) }

    private func write(_ line: OutputLine) {
        // Sending inside the lock keeps the order of the screen and of the file the same.
        state.withLock { state in
            do { try state.file?.write(contentsOf: Data(((line.source == .app ? "# " : "") + line.text + "\n").utf8)) } catch {
                state.writeProblem = error.localizedDescription
                state.file = nil
            }
            onEvent(.line(line))
            guard line.source != .app else { return }
            state.parser.read(line)
            if let activity = state.parser.activity, activity != state.activity {
                state.activity = activity
                onEvent(.activity(activity))
            }
        }
    }

    /// Changes the parser after the last line and returns it.
    func finish(_ change: (inout Parser) -> Void = { _ in }) -> (parser: Parser, writeProblem: String?) {
        var parser = state.withLockUnchecked { $0.parser }
        change(&parser)
        return (parser, state.withLock { $0.writeProblem })
    }

    func close() {
        state.withLock { state in
            try? state.file?.close()
            state.file = nil
        }
    }
}
