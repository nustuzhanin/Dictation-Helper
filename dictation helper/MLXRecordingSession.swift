import AVFoundation
import Foundation
import os

/// Owns the resampler and decoder for one recording segment. The tap passes
/// copies of its buffers here so inference never blocks the microphone thread.
nonisolated final class MLXRecordingSession: @unchecked Sendable {
    // Only copies from the audio tap are transferred to the serial queue.
    private struct AudioBuffer: @unchecked Sendable {
        let pcm: AVAudioPCMBuffer
    }

    private static let queue = DispatchQueue(label: "dictation.mlx.audio", qos: .userInitiated)
    private static let modelSampleRate = 16_000.0

    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private let model: any MLXSpeechModel
    private let modelFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private let onPartial: @Sendable (String) -> Void
    private let onFailure: @Sendable (Error) -> Void
    // The following state is accessed only on the serial audio queue.
    private var stream: (any MLXSpeechStream)?
    private var transcript = ""
    private var failure: Error?

    init(
        model: any MLXSpeechModel,
        inputFormat: AVAudioFormat,
        onPartial: @escaping @Sendable (String) -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) throws {
        guard let modelFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.modelSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw RecordingError.audioConversionFailed
        }
        self.model = model
        self.modelFormat = modelFormat
        self.onPartial = onPartial
        self.onFailure = onFailure
        if inputFormat == modelFormat {
            converter = nil
        } else if let converter = AVAudioConverter(from: inputFormat, to: modelFormat) {
            self.converter = converter
        } else {
            throw RecordingError.audioConversionFailed
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        guard let copy = RecordingController.AudioSink.copy(buffer) else {
            Self.queue.async { self.reportFailure(RecordingError.audioConversionFailed) }
            return
        }

        let audio = AudioBuffer(pcm: copy)
        Self.queue.async {
            guard !self.isCancelled, self.failure == nil else { return }
            do {
                if try self.decode(self.resample(audio)) {
                    self.onPartial(self.transcript)
                }
            } catch {
                self.reportFailure(error)
            }
        }
    }

    func finish() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async {
                defer { self.stream = nil }
                do {
                    guard !self.isCancelled else { throw CancellationError() }
                    if let failure = self.failure { throw failure }

                    _ = try self.decode(self.resample(nil))
                    self.transcript += try self.stream?.finish() ?? ""
                    continuation.resume(returning: self.transcript)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func cancel() {
        cancelled.withLock { $0 = true }
        Self.queue.async {
            self.stream?.cancel()
            self.stream = nil
        }
    }

    private var isCancelled: Bool { cancelled.withLock { $0 } }

    private func reportFailure(_ error: Error) {
        guard !isCancelled, failure == nil else { return }
        failure = error
        onFailure(error)
    }

    private func decode(_ samples: [Float]) throws -> Bool {
        guard !samples.isEmpty else { return false }
        if stream == nil {
            stream = try model.makeStream()
        }
        guard let delta = try stream?.append(samples), !delta.isEmpty else { return false }
        transcript += delta
        return true
    }

    private func resample(_ audio: AudioBuffer?) throws -> [Float] {
        let input = audio?.pcm
        guard let converter else {
            guard let input, let channel = input.floatChannelData?[0] else { return [] }
            return Array(UnsafeBufferPointer(start: channel, count: Int(input.frameLength)))
        }

        let capacity: AVAudioFrameCount
        if let input {
            let ratio = modelFormat.sampleRate / input.format.sampleRate
            capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * ratio)) + 128
        } else {
            capacity = 4_096
        }
        guard let output = AVAudioPCMBuffer(pcmFormat: modelFormat, frameCapacity: capacity) else {
            throw RecordingError.audioConversionFailed
        }

        let suppliedInput = OSAllocatedUnfairLock(initialState: false)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            guard let audio else {
                inputStatus.pointee = .endOfStream
                return nil
            }
            let isFirstRequest = suppliedInput.withLock { supplied in
                let isFirstRequest = !supplied
                supplied = true
                return isFirstRequest
            }
            inputStatus.pointee = isFirstRequest ? .haveData : .noDataNow
            return isFirstRequest ? audio.pcm : nil
        }

        if let error { throw error }
        guard status != .error, let channel = output.floatChannelData?[0] else {
            throw RecordingError.audioConversionFailed
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }
}
