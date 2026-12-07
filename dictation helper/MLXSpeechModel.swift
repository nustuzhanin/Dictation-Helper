import Foundation

enum RecognitionEngine: String, CaseIterable, Sendable {
    case apple
    case gigaAM

    var modelConfiguration: MLXModelConfiguration? {
        switch self {
        case .apple: nil
        case .gigaAM:
            MLXModelConfiguration(
                repositoryID: "vanch007/GigaAM-v4-MLX"
            )
        }
    }
}

struct MLXModelConfiguration: Sendable {
    let repositoryID: String

    nonisolated func load(
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> any MLXSpeechModel {
        try await NativeMLXSpeechModel.load(configuration: self, onProgress: onProgress)
    }
}

nonisolated struct MLXModelProgress: Decodable, Sendable {
    enum Phase: String, Decodable, Sendable {
        case downloading
        case initializing
    }

    let phase: Phase
    let downloadedBytes: Int64?
    let totalBytes: Int64?

    var fraction: Double? {
        guard let downloadedBytes, let totalBytes, totalBytes > 0 else { return nil }
        return min(1, max(0, Double(downloadedBytes) / Double(totalBytes)))
    }
}

/// The microphone pipeline supplies mono Float32 samples at 16 kHz.
nonisolated protocol MLXSpeechModel: Sendable {
    var isAvailable: Bool { get }
    func makeStream() throws -> any MLXSpeechStream
}

nonisolated protocol MLXSpeechStream {
    /// Both methods return only the new text since the previous call.
    func append(_ samples: [Float]) throws -> String
    func finish() throws -> String
    func cancel()
}
