import Foundation
import os

public struct ByteProgress: Sendable, Equatable {
    public var done: Int64
    /// `nil` when the server does not say how large the file is.
    public var total: Int64?
}

/// Downloads one file with real byte counts. Cancelling the task stops it.
final class FileDownloader: NSObject, URLSessionDownloadDelegate, Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, any Error>?
        var failure: (any Error)?
    }

    private let destination: URL
    private let progress: @Sendable (ByteProgress) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    private init(destination: URL, progress: @escaping @Sendable (ByteProgress) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    /// A connection that breaks in the middle, as after the Mac slept, is tried again and goes on where it was when the server allows that.
    /// `pauses` are the waits before each new try. They start from the first again once more of the file has arrived.
    static func download(_ url: URL, to destination: URL, pauses: [Duration] = [.seconds(3), .seconds(10), .seconds(30)], progress: @escaping @Sendable (ByteProgress) -> Void) async throws {
        var resume: Data?, tries = 0, most: Int64 = 0
        while true {
            let arrived = OSAllocatedUnfairLock<Int64>(initialState: 0)
            do {
                return try await once(url, from: resume, to: destination) { bytes in
                    arrived.withLock { $0 = max($0, bytes.done) }
                    progress(bytes)
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                let now = arrived.withLock { $0 }
                if now > most { (most, tries) = (now, 0) }
                // Without a single byte so far there is no connection at all, which the person should know at once.
                guard error is URLError, most > 0, tries < pauses.count else {
                    throw AppError.wrap(error, title: "The download failed", suggestion: "Check the internet connection and try again. Nothing was installed.")
                }
                resume = (error as? URLError)?.downloadTaskResumeData
                do { try await Task.sleep(for: pauses[tries]) } catch { throw CancellationError() }
                tries += 1
            }
        }
    }

    private static func once(_ url: URL, from resume: Data?, to destination: URL, progress: @escaping @Sendable (ByteProgress) -> Void) async throws {
        let downloader = FileDownloader(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: downloader, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = resume.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                downloader.state.withLock { $0.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite expected: Int64) {
        progress(ByteProgress(done: totalBytesWritten, total: expected > 0 ? expected : nil))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            if let response = downloadTask.response as? HTTPURLResponse, ![200, 206].contains(response.statusCode) {
                throw AppError(
                    title: "The download failed", explanation: "The server answered with code \(response.statusCode) for \(downloadTask.originalRequest?.url?.absoluteString ?? "the file").",
                    suggestion: "Try again later. Nothing was installed."
                )
            }
            // The file is removed when this method returns.
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            state.withLock { $0.failure = error }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, failure) = state.withLock { state in
            defer { state.continuation = nil }
            return (state.continuation, error ?? state.failure)
        }
        if let failure { continuation?.resume(throwing: failure) } else { continuation?.resume() }
    }
}
