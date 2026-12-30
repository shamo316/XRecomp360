import Foundation
import Network

/// One connection to an FTP program. Every wait has an end, and a cancelled task closes the connection.
final class FTPConnection: @unchecked Sendable {
    /// `late` is a wait that came to its end, `lost` everything else that ends a connection.
    enum Failure: Error { case noAnswer, refused, notAllowed, late, lost }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.recompstudio.ftp")
    /// Only used by the one task that reads.
    private var buffer = Data()
    private var isAtEnd = false

    init(host: String, port: UInt16) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 2121, using: NWParameters(tls: nil, tcp: tcp))
    }

    func close() { connection.cancel() }

    /// macOS asks the person once about the local network. The connection waits meanwhile, so that wait is longer.
    func open(wait: Double, permissionWait: Double = 30) async throws {
        try await waiting(permissionWait) { (done: @escaping @Sendable (Result<Void, any Error>) -> Void) in
            self.queue.asyncAfter(deadline: .now() + wait) {
                guard self.connection.state != .ready, !self.isNotAllowed else { return }
                done(.failure(Failure.noAnswer))
            }
            self.connection.stateUpdateHandler = { state in
                switch state {
                case .ready: done(.success(()))
                case .waiting(.posix(.ECONNREFUSED)), .failed(.posix(.ECONNREFUSED)): done(.failure(Failure.refused))
                case .failed: done(.failure(self.isNotAllowed ? Failure.notAllowed : Failure.noAnswer))
                case .cancelled:
                    done(.failure(Failure.lost))
                    self.connection.stateUpdateHandler = nil
                default: break
                }
            }
            self.connection.start(queue: self.queue)
        } late: { self.isNotAllowed ? .notAllowed : .noAnswer }
    }

    private var isNotAllowed: Bool { connection.currentPath?.unsatisfiedReason == .localNetworkDenied }

    func send(_ data: Data?, isLast: Bool = false, wait: Double) async throws {
        try await waiting(wait) { (done: @escaping @Sendable (Result<Void, any Error>) -> Void) in
            self.connection.send(content: data, contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: isLast || data != nil, completion: .contentProcessed { error in
                done(error == nil ? .success(()) : .failure(Failure.lost))
            })
        }
    }

    /// `nil` at the end.
    func receive(wait: Double) async throws -> Data? {
        // The last bytes and the end can come together. To ask again after that is an error.
        if isAtEnd { return nil }
        let (data, isEnd) = try await waiting(wait) { (done: @escaping @Sendable (Result<(Data?, Bool), any Error>) -> Void) in
            self.connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isEnd, error in
                if let data, !data.isEmpty { done(.success((data, isEnd))) } else if isEnd { done(.success((nil, true))) } else { done(.failure(error ?? Failure.lost)) }
            }
        }
        isAtEnd = isEnd
        return data
    }

    /// Without the end of the line.
    func line(wait: Double) async throws -> String {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[..<end], as: UTF8.self)
                buffer = Data(buffer[(end + 1)...])
                return line.trimmingCharacters(in: .newlines)
            }
            guard buffer.count < 1 << 16, let more = try await receive(wait: wait) else { throw Failure.lost }
            buffer.append(more)
        }
    }

    private func waiting<Value: Sendable>(_ seconds: Double, _ start: @escaping @Sendable (@escaping @Sendable (Result<Value, any Error>) -> Void) -> Void,
                                          late: @escaping @Sendable () -> Failure = { .late }) async throws -> Value {
        try Task.checkCancellation()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let once = Once(continuation)
                    queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
                        if once.finish(.failure(late())) { self?.connection.cancel() }
                    }
                    start { once.finish($0) }
                }
            } onCancel: { connection.cancel() }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error as? Failure ?? .lost
        }
    }
}

/// The answer, the time limit and the end of the connection can come together.
private final class Once<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?

    init(_ continuation: CheckedContinuation<Value, any Error>) { self.continuation = continuation }

    @discardableResult func finish(_ result: Result<Value, any Error>) -> Bool {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
        return waiting != nil
    }
}
