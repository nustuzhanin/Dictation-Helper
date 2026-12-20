import AVFoundation
import Foundation
import os

/// Shared reservation budget for PCM queued behind the single MLX audio queue.
/// A lease is reserved before copying a tap buffer and released on every exit
/// path (decoded, cancelled, failed, overflow). 15 seconds of input audio or
/// 16 MiB of pending PCM, whichever comes first, is the hard ceiling.
nonisolated final class PCMQueueBudget: @unchecked Sendable {
    static let shared = PCMQueueBudget()
    static let maxSeconds = 15.0
    static let maxBytes = 16 * 1024 * 1024

    struct Lease: Sendable, Equatable {
        let seconds: Double
        let bytes: Int
    }

    struct Metrics: Equatable, Sendable {
        let reservedSeconds: Double
        let reservedBytes: Int
        let peakSeconds: Double
        let peakBytes: Int
        let overflowEvents: Int
        let maxLagSeconds: Double
    }

    private let lock = NSLock()
    private var reservedSeconds = 0.0
    private var reservedBytes = 0
    private var peakSeconds = 0.0
    private var peakBytes = 0
    private var overflowEvents = 0
    private var maxLagSeconds = 0.0

    private init() {}

    func reserve(seconds: Double, bytes: Int) -> Lease? {
        guard seconds.isFinite, seconds > 0, bytes > 0 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let nextSeconds = reservedSeconds + seconds
        let nextBytes = reservedBytes + bytes
        guard nextSeconds <= Self.maxSeconds + 1e-9,
              nextBytes <= Self.maxBytes else {
            return nil
        }
        reservedSeconds = nextSeconds
        reservedBytes = nextBytes
        peakSeconds = max(peakSeconds, nextSeconds)
        peakBytes = max(peakBytes, nextBytes)
        return Lease(seconds: seconds, bytes: bytes)
    }

    func release(_ lease: Lease) {
        lock.lock()
        reservedSeconds = max(0, reservedSeconds - lease.seconds)
        reservedBytes = max(0, reservedBytes - lease.bytes)
        if reservedSeconds < 1e-9 { reservedSeconds = 0 }
        lock.unlock()
    }

    func recordOverflow() {
        lock.lock()
        overflowEvents += 1
        lock.unlock()
    }

    func recordLag(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        lock.lock()
        maxLagSeconds = max(maxLagSeconds, seconds)
        lock.unlock()
    }

    var metrics: Metrics {
        lock.lock()
        defer { lock.unlock() }
        return Metrics(
            reservedSeconds: reservedSeconds,
            reservedBytes: reservedBytes,
            peakSeconds: peakSeconds,
            peakBytes: peakBytes,
            overflowEvents: overflowEvents,
            maxLagSeconds: maxLagSeconds
        )
    }
}

/// Owns the resampler and decoder for one recording segment. The tap passes
/// copies of its buffers here so inference never blocks the microphone thread.
nonisolated final class MLXRecordingSession: @unchecked Sendable {
    // Owned audio copies are handed to the serial queue. Live tap buffers are
    // copied first; buffers replayed from AudioSink are already private copies.
    private struct AudioBuffer: @unchecked Sendable {
        let pcm: AVAudioPCMBuffer
    }

    private static let queue = DispatchQueue(label: "dictation.mlx.audio", qos: .userInitiated)
    private static let modelSampleRate = 16_000.0

    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private let failureLock = NSLock()
    private var failure: Error?
    private let overflowLock = NSLock()
    private var overflowReported = false
    private let model: any MLXSpeechModel
    private let modelFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private let onPartial: @Sendable (String) -> Void
    private let onFailure: @Sendable (Error) -> Void
    // The following state is accessed only on the serial audio queue.
    private var stream: (any MLXSpeechStream)?
    private var transcript = ""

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

    func append(_ buffer: AVAudioPCMBuffer, ownsBuffer: Bool = false) {
        guard buffer.frameLength > 0 else { return }
        guard !isCancelled, currentFailure() == nil else { return }

        let sampleRate = buffer.format.sampleRate
        let seconds = sampleRate > 0 ? Double(buffer.frameLength) / sampleRate : 0
        let bytes = RecordingController.AudioSink.byteSize(of: buffer)
        guard let lease = PCMQueueBudget.shared.reserve(seconds: seconds, bytes: bytes) else {
            reportOverflow()
            return
        }

        guard !isCancelled, currentFailure() == nil else {
            PCMQueueBudget.shared.release(lease)
            return
        }

        // Buffers replayed from AudioSink are already private copies, so only
        // live tap buffers need a defensive copy here.
        let pcm: AVAudioPCMBuffer
        if ownsBuffer {
            pcm = buffer
        } else if let copy = RecordingController.AudioSink.copy(buffer) {
            pcm = copy
        } else {
            PCMQueueBudget.shared.release(lease)
            Self.queue.async { self.reportFailure(RecordingError.audioConversionFailed) }
            return
        }

        let audio = AudioBuffer(pcm: pcm)
        let enqueuedAt = ProcessInfo.processInfo.systemUptime
        Self.queue.async {
            defer { PCMQueueBudget.shared.release(lease) }
            PCMQueueBudget.shared.recordLag(ProcessInfo.processInfo.systemUptime - enqueuedAt)
            guard !self.isCancelled, self.currentFailure() == nil else { return }
            do {
                let changed = try MLXExecutionGate.shared.withLock {
                    try self.decode(self.resample(audio))
                }
                guard !self.isCancelled, self.currentFailure() == nil else { return }
                if changed {
                    self.onPartial(self.transcript)
                }
            } catch {
                self.reportFailure(error)
            }
        }
    }

    /// Returns the text accumulated since the last flush without finishing the
    /// stream. Streaming models use this on segment rotation so their encoder
    /// and RNN-T state survive the seam.
    func flush() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async {
                guard !self.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let failure = self.currentFailure() {
                    continuation.resume(throwing: failure)
                    return
                }
                let text = self.transcript
                self.transcript = ""
                self.stream?.resetText()
                continuation.resume(returning: text)
            }
        }
    }

    func finish() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async {
                defer { self.stream = nil }
                do {
                    let transcript = try MLXExecutionGate.shared.withLock { () -> String in
                        guard !self.isCancelled else { throw CancellationError() }
                        if let failure = self.currentFailure() { throw failure }

                        _ = try self.decode(self.resample(nil))
                        guard !self.isCancelled else { throw CancellationError() }
                        if let failure = self.currentFailure() { throw failure }
                        let text = try self.stream?.finish() ?? ""
                        guard !self.isCancelled else { throw CancellationError() }
                        self.transcript += text
                        return self.transcript
                    }
                    continuation.resume(returning: transcript)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func cancel() {
        cancelled.withLock { $0 = true }
        // Signal generation immediately; enqueuing this behind `finish()` would
        // wait for a whole segment to finish decoding first.
        model.cancelGeneration()
        Self.queue.async {
            MLXExecutionGate.shared.withLock {
                self.stream?.cancel()
                self.stream = nil
            }
        }
    }

    private var isCancelled: Bool { cancelled.withLock { $0 } }

    private func currentFailure() -> Error? {
        failureLock.lock()
        defer { failureLock.unlock() }
        return failure
    }

    private func reportOverflow() {
        overflowLock.lock()
        let shouldReport = !overflowReported
        if shouldReport { overflowReported = true }
        overflowLock.unlock()
        guard shouldReport else { return }
        PCMQueueBudget.shared.recordOverflow()
        reportFailure(RecordingError.audioQueueOverflow)
    }

    private func reportFailure(_ error: Error) {
        failureLock.lock()
        let canReport = !isCancelled && failure == nil
        if canReport {
            failure = error
        }
        failureLock.unlock()
        guard canReport else { return }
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
