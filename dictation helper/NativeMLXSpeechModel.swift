import Foundation
import GigaAMNative

/// The model is initialized off the main actor and then exclusively accessed on
/// MLXRecordingSession's serial audio queue. No process, pipes, or PCM encoding.
nonisolated final class NativeMLXSpeechModel: MLXSpeechModel, @unchecked Sendable {
    private let model: GigaAMModel

    var isAvailable: Bool { true }

    init(model: GigaAMModel) { self.model = model }

    static func load(
        configuration: MLXModelConfiguration,
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> NativeMLXSpeechModel {
        guard configuration.repositoryID == GigaAMModelStore.repositoryID else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let directory = try await GigaAMModelStore.prepare { progress in
            onProgress(MLXModelProgress(phase: .downloading,
                                        downloadedBytes: progress.downloadedBytes,
                                        totalBytes: progress.totalBytes))
        }
        try Task.checkCancellation()
        onProgress(MLXModelProgress(phase: .initializing, downloadedBytes: nil, totalBytes: nil))
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    NativeMLXSpeechModel(model: try GigaAMModel(directory: directory))
                })
            }
        }
    }

    func makeStream() throws -> any MLXSpeechStream { Stream(stream: model.makeStream()) }

    private struct Stream: MLXSpeechStream {
        let stream: GigaAMStream

        func append(_ samples: [Float]) throws -> String { try stream.append(samples) }
        func finish() throws -> String { try stream.finish() }
        func cancel() { stream.cancel() }
    }
}
