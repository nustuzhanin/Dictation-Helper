import Foundation
import GigaAMNative
import os

/// The model is initialized off the main actor and then exclusively accessed on
/// MLXRecordingSession's serial audio queue. No process, pipes, or PCM encoding.
nonisolated final class NativeMLXSpeechModel: MLXSpeechModel, @unchecked Sendable {
    private let model: GigaAMModel

    var isAvailable: Bool { true }

    init(model: GigaAMModel) { self.model = model }

    static func load(
        language: String?,
        metalAvailability: any MetalAvailabilityProviding = SystemMetalAvailability(),
        allowExternal: Bool,
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> NativeMLXSpeechModel {
        guard metalAvailability.isAvailable else {
            throw MLXModelStoreError.metalUnavailable
        }
        let directory = try await GigaAMModelStore.prepare(onProgress: { progress in
            onProgress(MLXModelProgress(phase: .downloading,
                                        downloadedBytes: progress.downloadedBytes,
                                        totalBytes: progress.totalBytes))
        }, allowExternal: allowExternal)
        try Task.checkCancellation()
        onProgress(MLXModelProgress(phase: .initializing, downloadedBytes: nil, totalBytes: nil))

        // `GigaAMModel(directory:)` loads weights and evaluates them synchronously.
        // Run it on a background thread, but only under the shared MLX gate so it
        // can never overlap inference or another model load.
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let model: NativeMLXSpeechModel = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<NativeMLXSpeechModel, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    MLXExecutionGate.shared.acquireBlocking()
                    defer { MLXExecutionGate.shared.release() }

                    if cancelled.withLock({ $0 }) {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    continuation.resume(with: Result {
                        NativeMLXSpeechModel(model: try GigaAMModel(directory: directory))
                    })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
        try Task.checkCancellation()
        return model
    }

    func makeStream() throws -> any MLXSpeechStream { Stream(stream: model.makeStream()) }

    private struct Stream: MLXSpeechStream {
        let stream: GigaAMStream

        func append(_ samples: [Float]) throws -> String { try stream.append(samples) }
        func finish() throws -> String { try stream.finish() }
        func cancel() { stream.cancel() }
        func resetText() { stream.resetText() }
    }
}
