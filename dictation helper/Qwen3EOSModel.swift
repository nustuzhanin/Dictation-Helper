//
//  Qwen3EOSModel.swift
//  dictation helper
//

import Foundation
import MLX
import MLXAudioSTT
import Tokenizers
import os

/// Qwen3-ASR repositories converted for MLX can carry their own vocabulary and
/// end-of-sequence ids (fine-tunes such as Rumble-2-Flash use a 99,630-token
/// vocab and EOS ids `[99562, 99564]`). The upstream `Qwen3ASRModel.generate`
/// hardcodes the official Qwen3 ids, so a fine-tune never stops early and runs
/// to the token limit. This adapter drives the same public building blocks and
/// stops on the ids stored in the repository instead.
nonisolated final class Qwen3EOSModel: STTGenerationModel, @unchecked Sendable {
    private let model: Qwen3ASRModel
    private let eosTokenIds: Set<Int>
    /// Checked inside the token loop so cancellation does not have to wait for
    /// a whole segment to finish generating.
    private let generationCancelled = OSAllocatedUnfairLock(initialState: false)

    init(model: Qwen3ASRModel, eosTokenIds: [Int]) {
        self.model = model
        self.eosTokenIds = Set(eosTokenIds)
    }

    func cancel() {
        generationCancelled.withLock { $0 = true }
    }

    /// Called when a new segment starts; each stream gets a fresh cancellation
    /// state while the weights stay loaded.
    func resetCancellation() {
        generationCancelled.withLock { $0 = false }
    }

    private var isCancelled: Bool {
        generationCancelled.withLock { $0 }
    }

    var defaultGenerationParameters: STTGenerateParameters {
        model.defaultGenerationParameters
    }

    func generate(audio: MLXArray, generationParameters parameters: STTGenerateParameters) -> STTOutput {
        let startTime = Date()
        let chunks = splitAudioIntoChunks(
            audio,
            sampleRate: model.sampleRate,
            chunkDuration: parameters.chunkDuration,
            minChunkDuration: parameters.minChunkDuration
        )

        var allTexts: [String] = []
        var segments: [[String: Any]] = []
        var promptTokens = 0
        var generationTokens = 0
        var remaining = parameters.maxTokens

        for (chunkAudio, offset) in chunks {
            if remaining <= 0 || isCancelled { break }

            let seconds = Float(chunkAudio.dim(0)) / Float(model.sampleRate)
            let result = decode(chunkAudio, maxTokens: remaining, language: parameters.language)
            allTexts.append(result.text)
            promptTokens += result.promptTokens
            generationTokens += result.generationTokens
            remaining -= result.generationTokens
            segments.append([
                "text": result.text,
                "start": Double(offset),
                "end": Double(offset) + Double(seconds),
            ])
            Memory.clearCache()
        }

        let totalTime = Date().timeIntervalSince(startTime)
        return STTOutput(
            text: allTexts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines),
            segments: segments,
            promptTokens: promptTokens,
            generationTokens: generationTokens,
            totalTokens: promptTokens + generationTokens,
            promptTps: totalTime > 0 ? Double(promptTokens) / totalTime : 0,
            generationTps: totalTime > 0 ? Double(generationTokens) / totalTime : 0,
            totalTime: totalTime,
            peakMemoryUsage: Double(Memory.peakMemory) / 1e9
        )
    }

    /// The app only uses segmented decoding, so streaming is expressed as a
    /// single final result.
    func generateStream(
        audio: MLXArray,
        generationParameters parameters: STTGenerateParameters
    ) -> AsyncThrowingStream<STTGeneration, Error> {
        AsyncThrowingStream { continuation in
            let output = generate(audio: audio, generationParameters: parameters)
            continuation.yield(.result(output))
            continuation.finish()
        }
    }

    private func decode(
        _ audio: MLXArray,
        maxTokens: Int,
        language: String
    ) -> (text: String, promptTokens: Int, generationTokens: Int) {
        guard let tokenizer = model.tokenizer, maxTokens > 0 else {
            return ("", 0, 0)
        }

        let (features, mask, audioTokens) = model.preprocessAudio(audio)
        let inputIds = model.buildPrompt(numAudioTokens: audioTokens, language: language)
        let promptCount = inputIds.dim(1)
        let cache = model.makeCache()

        var logits = model(
            inputIds: inputIds,
            inputFeatures: features,
            featureAttentionMask: mask,
            cache: cache
        )
        eval(logits)

        var tokens: [Int] = []
        for _ in 0..<maxTokens {
            if isCancelled { break }
            let next = logits[0..., -1, 0...].argMax(axis: -1).item(Int.self)
            if eosTokenIds.contains(next) { break }

            tokens.append(next)
            logits = model(
                inputIds: MLXArray([Int32(next)]).expandedDimensions(axis: 0),
                cache: cache
            )
            eval(logits)
        }

        let text = tokenizer.decode(tokens: tokens).trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, promptCount, tokens.count)
    }
}
