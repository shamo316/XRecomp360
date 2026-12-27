import Foundation
import os

/// One external tool with its arguments. It is started directly and never through a shell.
public struct ToolCommand: Sendable, Equatable {
    public var executable: URL
    public var arguments: [String]
    public var folder: URL
    public var environment: [String: String]

    public init(_ executable: URL, _ arguments: [String], folder: URL, environment: [String: String]) {
        self.executable = executable
        self.arguments = arguments
        self.folder = folder
        self.environment = environment
    }

    /// The command as a line that can be pasted into Terminal. For display only.
    public var display: String {
        ([executable.path] + arguments).map(Self.quoted).joined(separator: " ")
    }

    private static func quoted(_ text: String) -> String {
        text.wholeMatch(of: /[A-Za-z0-9_@%+=:,.\/-]+/) != nil ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public struct OutputLine: Sendable, Equatable {
    public enum Source: String, Sendable { case stdout, stderr, app }
    public var source: Source
    public var text: String

    public init(_ source: Source, _ text: String) {
        self.source = source
        self.text = text
    }
}

public struct ProcessResult: Sendable, Equatable {
    /// The exit code, or the signal number when `endedBySignal` is true.
    public var status: Int32
    public var endedBySignal: Bool
    public var wasCancelled: Bool
    public var startedAt: Date
    public var endedAt: Date

    public var succeeded: Bool { status == 0 && !endedBySignal && !wasCancelled }
}

public enum ProcessRunner {
    /// Runs a tool and passes on each line as it arrives. The two streams stay separate.
    /// Cancelling the task stops the tool and everything it started: interrupt, then terminate, then kill,
    /// with `grace` seconds between the steps. The result then has `wasCancelled` set.
    @concurrent
    public static func run(
        _ command: ToolCommand, grace: TimeInterval = 5, onLine: @escaping @Sendable (OutputLine) -> Void
    ) async throws -> ProcessResult {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: command.executable.path) else {
            throw AppError(
                title: "\(command.executable.lastPathComponent) was not found",
                explanation: "There is no program at \(command.executable.path).",
                suggestion: "Check the tools on the Recompiler page.", details: command.display
            )
        }
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.folder
        process.environment = command.environment
        process.standardInput = FileHandle.nullDevice
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        let (ended, continuation) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in continuation.finish() }
        let startedAt = Date.now
        do {
            try process.run()
        } catch {
            throw AppError(
                title: "\(command.executable.lastPathComponent) could not be started",
                explanation: error.localizedDescription,
                suggestion: "If macOS blocked it, open System Settings, Privacy & Security, and allow it there. XRecomp360 does not remove that protection.",
                details: command.display
            )
        }
        let readers = [LineReader(output, .stdout, onLine), LineReader(errors, .stderr, onLine)]
        readers.forEach { $0.start() }

        let stopper = ProcessStopper(root: process.processIdentifier, grace: grace)
        await withTaskCancellationHandler {
            for await _ in ended {}
        } onCancel: {
            stopper.stop()
        }
        // `for await` ends early when the task is cancelled, so wait for the real end here.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                process.waitUntilExit()
                stopper.finish()
                // A process left behind by the tool could keep a pipe open, so the wait has a limit.
                readers.forEach { $0.wait(seconds: 2) }
                done.resume()
            }
        }
        return ProcessResult(
            status: process.terminationStatus, endedBySignal: process.terminationReason == .uncaughtSignal,
            wasCancelled: stopper.wasStopped, startedAt: startedAt, endedAt: .now
        )
    }

    /// Runs a short command and returns its output. For version checks.
    public static func capture(_ command: ToolCommand) async throws -> (result: ProcessResult, stdout: String, stderr: String) {
        let lines = OSAllocatedUnfairLock<[OutputLine]>(initialState: [])
        let result = try await run(command) { line in lines.withLock { $0.append(line) } }
        let all = lines.withLock { $0 }
        func text(_ source: OutputLine.Source) -> String { all.filter { $0.source == source }.map(\.text).joined(separator: "\n") }
        return (result, text(.stdout), text(.stderr))
    }
}

/// Reads a pipe on its own thread and splits it into lines.
/// The mutable state is used only by that thread. `finished` is a semaphore.
private final class LineReader: @unchecked Sendable {
    /// A longer line is passed on in pieces, so that broken output cannot use up the memory.
    private static let longestLine = 64 * 1024

    private let pipe: Pipe
    private let source: OutputLine.Source
    private let onLine: @Sendable (OutputLine) -> Void
    private let finished = DispatchSemaphore(value: 0)
    private var pending = Data()
    private var endedWithReturn = false

    init(_ pipe: Pipe, _ source: OutputLine.Source, _ onLine: @escaping @Sendable (OutputLine) -> Void) {
        self.pipe = pipe
        self.source = source
        self.onLine = onLine
    }

    func start() {
        let thread = Thread { [self] in
            let descriptor = pipe.fileHandleForReading.fileDescriptor
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = read(descriptor, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                consume(buffer[..<count])
            }
            if !pending.isEmpty { emit() }
            finished.signal()
        }
        thread.name = "Tool output"
        thread.start()
    }

    func wait(seconds: Double) { _ = finished.wait(timeout: .now() + seconds) }

    /// A line ends with a line feed, a carriage return, or both. Tools use a lone return for progress.
    private func consume(_ bytes: ArraySlice<UInt8>) {
        for byte in bytes {
            if byte == 0x0A, endedWithReturn {
                endedWithReturn = false
                continue
            }
            endedWithReturn = byte == 0x0D
            if byte == 0x0A || byte == 0x0D {
                emit()
            } else {
                pending.append(byte)
                if pending.count >= Self.longestLine { emit() }
            }
        }
    }

    private func emit() {
        onLine(OutputLine(source, String(decoding: pending, as: UTF8.self)))
        pending.removeAll(keepingCapacity: true)
    }
}

/// Stops one started process and its descendants. It never looks at other processes.
private final class ProcessStopper: Sendable {
    private struct State {
        var stopped = false
        var rootEnded = false
        var seen: Set<ProcessIdentity> = []
    }

    private let root: ProcessIdentity?
    private let grace: TimeInterval
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(root: pid_t, grace: TimeInterval) {
        self.root = ProcessIdentity(root)
        self.grace = grace
    }

    var wasStopped: Bool { state.withLock { $0.stopped } }

    func stop() {
        let first = state.withLock { state in
            guard !state.stopped, !state.rootEnded else { return false }
            state.stopped = true
            return true
        }
        guard first, let root else { return }
        look()
        // Build tools pass an interrupt on to the compilers they started.
        root.signalGroup(SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [self] in
            guard !state.withLock({ $0.rootEnded }) else { return }
            look()
            root.signalGroup(SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [self] in
                guard !state.withLock({ $0.rootEnded }) else { return }
                look()
                killSeen()
                root.signalGroup(SIGKILL)
            }
        }
    }

    /// Called when the main process ended. After a cancel, whatever it left running is stopped too.
    func finish() {
        guard state.withLock({ $0.rootEnded = true; return $0.stopped }) else { return }
        let limit = Date.now + grace
        while Date.now < limit, state.withLock({ $0.seen.contains(where: \.isRunning) }) { usleep(50_000) }
        killSeen()
    }

    /// Remembers all current descendants. A process that lost its parent can no longer be found through it.
    private func look() {
        guard let root else { return }
        let found = root.descendants()
        state.withLock { $0.seen.formUnion(found) }
    }

    private func killSeen() {
        for process in state.withLock({ $0.seen }) { process.signal(SIGKILL) }
    }
}

/// A process ID with its start time, because macOS uses an ID again after a process ends.
struct ProcessIdentity: Hashable, Sendable {
    let pid: pid_t
    private let started: UInt64

    init?(_ pid: pid_t) {
        guard let started = Self.startTime(pid) else { return nil }
        self.pid = pid
        self.started = started
    }

    var isRunning: Bool { Self.startTime(pid) == started }

    func signal(_ number: Int32) {
        if isRunning { kill(pid, number) }
    }

    /// Signals the group when the process leads one, as `Process` arranges, and otherwise only the process.
    func signalGroup(_ number: Int32) {
        guard isRunning else { return }
        kill(getpgid(pid) == pid ? -pid : pid, number)
    }

    func descendants() -> [ProcessIdentity] {
        var ids = [pid_t](repeating: 0, count: 1_024)
        let count = proc_listchildpids(pid, &ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return ids.prefix(Int(count)).compactMap(ProcessIdentity.init).flatMap { [$0] + $0.descendants() }
    }

    /// Whether the process that had this number at `date` still runs. One that started clearly later only got the same number.
    /// Unlike the rest here, this works for the processes of other users too.
    static func isRunning(_ pid: pid_t, since date: Date) -> Bool {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard pid > 0, sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0, Int32(info.kp_proc.p_stat) != SZOMB else { return false }
        // The clock can be set a little while the Mac runs.
        return TimeInterval(info.kp_proc.p_starttime.tv_sec) < date.timeIntervalSince1970 + 60
    }

    private static func startTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        // A zombie has ended and only waits for its parent.
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }
}
