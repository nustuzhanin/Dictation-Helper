//
//  MLXAudioSpeechModel.swift
//  dictation helper
//

import Foundation
import HuggingFace
import MLX
import MLXAudioSTT
import os

/// Bridges the batch MLX models from `mlx-audio-swift` (Parakeet, Qwen3-ASR) to
/// the app's incremental `MLXSpeechModel` contract.
///
/// These models decode a whole segment at once: `append` only accumulates
/// samples, and `finish` returns the final text. That matches the app's existing
/// segment rotation, where text is inserted once a chunk ends.
nonisolated final class MLXAudioSpeechModel: MLXSpeechModel, @unchecked Sendable {
    private let model: any STTGenerationModel
    /// The language hint is read when a new segment starts and can change while
    /// the model stays loaded, so it is guarded rather than a plain `let`.
    private let languageLock: OSAllocatedUnfairLock<String?>

    var isAvailable: Bool { true }

    init(model: any STTGenerationModel, language: String?) {
        self.model = model
        self.languageLock = OSAllocatedUnfairLock(initialState: language)
    }

    func updateLanguage(_ language: String?) {
        languageLock.withLock { $0 = language }
    }

    func cancelGeneration() {
        (model as? Qwen3EOSModel)?.cancel()
    }

    static func load(
        configuration: MLXModelConfiguration,
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> MLXAudioSpeechModel {
        guard configuration.metalAvailability.isAvailable else {
            throw MLXModelStoreError.metalUnavailable
        }
        guard let repositoryID = configuration.descriptor.repositoryID else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }

        onProgress(MLXModelProgress(phase: .initializing, downloadedBytes: nil, totalBytes: nil))
        let cache = HubCache(cacheDirectory: MLXModelStore.cacheRoot)
        let family = configuration.descriptor.family

        let loadTask = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let loaded = try await MLXExecutionGate.shared.withAsyncLock {
                try Task.checkCancellation()
                let model: any STTGenerationModel
                switch family {
                case .parakeet:
                    model = try await ParakeetModel.fromPretrained(repositoryID, cache: cache)
                case .qwen3ASR:
                    let qwen = try await Qwen3ASRModel.fromPretrained(repositoryID, cache: cache)
                    model = Qwen3EOSModel(
                        model: qwen,
                        eosTokenIds: Self.qwen3EOSTokenIds(repositoryID: repositoryID)
                    )
                case .gigaAM, .apple, .unsupported:
                    throw MLXModelStoreError.unsupportedArchitecture(family.rawValue)
                }
                return LoadedModel(model)
            }
            try Task.checkCancellation()
            return loaded
        }
        // `Task.detached` does not inherit cancellation, so forward it explicitly.
        let loaded = try await withTaskCancellationHandler {
            try await loadTask.value
        } onCancel: {
            loadTask.cancel()
        }

        return MLXAudioSpeechModel(model: loaded.model, language: configuration.language)
    }

    /// Internal for tests: parses the `eos_token_id` field of a Qwen3 config.
    nonisolated static func eosTokenIds(from data: Data) -> [Int]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["eos_token_id"] else { return nil }

        if let ids = raw as? [Int], !ids.isEmpty {
            return ids
        }
        if let id = raw as? Int {
            return [id]
        }
        if let numbers = raw as? [NSNumber], !numbers.isEmpty {
            return numbers.map(\.intValue)
        }
        if let number = raw as? NSNumber {
            return [number.intValue]
        }
        return nil
    }

    /// Internal for tests: resolves EOS ids from a downloaded repository
    /// directory, preferring `generation_config.json` over `config.json`.
    nonisolated static func qwen3EOSTokenIds(in directory: URL) -> [Int] {
        for name in ["generation_config.json", "config.json"] {
            let url = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let ids = eosTokenIds(from: data) else { continue }
            return ids
        }
        return [151645, 151643]
    }

    private static func qwen3EOSTokenIds(repositoryID: String) -> [Int] {
        qwen3EOSTokenIds(in: MLXModelStore.modelDirectory(repositoryID: repositoryID))
    }

    func makeStream() throws -> any MLXSpeechStream {
        (model as? Qwen3EOSModel)?.resetCancellation()
        return BatchStream(model: model, language: languageLock.withLock { $0 })
    }

    /// Carries the non-Sendable model across the detached task boundary. The
    /// model is never touched from two places at once.
    private final class LoadedModel: @unchecked Sendable {
        let model: any STTGenerationModel
        init(_ model: any STTGenerationModel) { self.model = model }
    }

    private final class BatchStream: MLXSpeechStream, @unchecked Sendable {
        private let model: any STTGenerationModel
        private let language: String?
        private var samples: [Float] = []
        private var cancelled = false

        init(model: any STTGenerationModel, language: String?) {
            self.model = model
            self.language = language
        }

        func append(_ newSamples: [Float]) throws -> String {
            guard !cancelled else { return "" }
            samples.append(contentsOf: newSamples)
            return ""
        }

        func finish() throws -> String {
            guard !cancelled else { throw CancellationError() }
            defer { samples.removeAll(keepingCapacity: false) }
            guard !samples.isEmpty else { return "" }

            let audio = MLXArray(samples)
            let output = model.generate(audio: audio, generationParameters: parameters())
            Memory.clearCache()
            return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func cancel() {
            cancelled = true
            samples.removeAll(keepingCapacity: false)
        }

        private func parameters() -> STTGenerateParameters {
            let base = model.defaultGenerationParameters
            guard let language else { return base }
            return STTGenerateParameters(
                maxTokens: base.maxTokens,
                temperature: base.temperature,
                topP: base.topP,
                topK: base.topK,
                verbose: false,
                language: language,
                chunkDuration: base.chunkDuration,
                minChunkDuration: base.minChunkDuration
            )
        }
    }
}

/// Maps the app's recognition locale to the language name expected by the
/// models. Unsupported languages fall back to the model default.
nonisolated enum MLXModelLanguage {
    static func name(for localeIdentifier: String, descriptor: MLXModelDescriptor) -> String? {
        let code = String(localeIdentifier.prefix(2)).lowercased()
        guard descriptor.supportedLanguages.isEmpty || descriptor.supportedLanguages.contains(code) else {
            return nil
        }
        switch code {
        case "ru": return "Russian"
        case "en": return "English"
        default: return nil
        }
    }
}
