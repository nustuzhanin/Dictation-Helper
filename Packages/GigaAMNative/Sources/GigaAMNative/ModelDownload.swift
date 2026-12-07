import Foundation

/// A delegate-driven task is intentional: URLSession's async download convenience
/// method suppresses didWriteData callbacks on supported macOS versions.
final class ModelDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let publish: @Sendable (Int64) -> Void
    private let lock = NSLock()
    // Accessed under lock: cancellation can arrive before start or during a callback.
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false
    private var finished = false

    private init(publish: @escaping @Sendable (Int64) -> Void) {
        self.publish = publish
    }

    static func download(
        from url: URL, onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws -> (URL, URLResponse) {
        let download = ModelDownload(publish: onProgress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.start(url: url, continuation: continuation)
            }
        } onCancel: {
            download.cancel()
        }
    }

    private func start(url: URL, continuation: CheckedContinuation<(URL, URLResponse), Error>) {
        lock.lock()
        guard !cancelled else {
            finished = true
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: url)
        self.session = session
        self.task = task
        lock.unlock()
        task.resume()
    }

    private func cancel() {
        lock.lock()
        if !finished { cancelled = true }
        let task = task
        lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<(URL, URLResponse), Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            if case .success(let (url, _)) = result { try? FileManager.default.removeItem(at: url) }
            return
        }
        finished = true
        let cancelled = cancelled
        let continuation = continuation
        let session = session
        self.continuation = nil
        self.session = nil
        self.task = nil
        lock.unlock()

        // Break URLSession's ownership of its delegate after queued callbacks finish.
        session?.finishTasksAndInvalidate()
        if cancelled {
            if case .success(let (url, _)) = result { try? FileManager.default.removeItem(at: url) }
            continuation?.resume(throwing: CancellationError())
        } else {
            continuation?.resume(with: result)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let shouldPublish = lock.withLock { !cancelled && !finished }
        if shouldPublish { publish(totalBytesWritten) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let response = downloadTask.response else {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        do {
            // The system deletes location when this callback returns. Move it
            // before resuming the caller; the caller owns and removes this file.
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("dictation-model-\(UUID().uuidString).download")
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success((destination, response)))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
