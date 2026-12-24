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

    static func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (ByteProgress) -> Void) async throws {
        let downloader = FileDownloader(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: downloader, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.downloadTask(with: url)
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    downloader.state.withLock { $0.continuation = continuation }
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw AppError.wrap(error, title: "The download failed", suggestion: "Check the internet connection and try again. Nothing was installed.")
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite expected: Int64) {
        progress(ByteProgress(done: totalBytesWritten, total: expected > 0 ? expected : nil))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            if let response = downloadTask.response as? HTTPURLResponse, response.statusCode != 200 {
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
