//
//  MLXRecordingSessionTests.swift
//  dictation helperTests
//
//  Risk map R6: the MLX path must forward audio in order, resume the tail on
//  finish, and stay quiet after cancel or a decoding failure. A fake model
//  keeps the test free of MLX, a microphone, and a downloaded model.
//

import AVFoundation
import Foundation
import os
import Testing
@testable import Dictation_Helper

@Suite("MLX recording session", .serialized)
struct MLXRecordingSessionTests {

    @Test("Audio is forwarded to one stream and partials grow cumulatively")
    func forwardsAudioAndPartials() async throws {
        let stream = FakeMLXStream(deltas: ["hello ", "world"], finishResult: "!")
        let model = FakeMLXModel(stream: stream)
        let partials = PartialCollector()

        let session = try makeSession(model: model, partials: partials)
        session.append(try makeBuffer(sampleRate: 16_000, frames: 160))
        session.append(try makeBuffer(sampleRate: 16_000, frames: 160))

        let transcript = try await session.finish()

        #expect(transcript == "hello world!")
        #expect(model.makeStreamCalls == 1)
        #expect(stream.appendedFrameCounts == [160, 160])
        #expect(partials.values == ["hello ", "hello world"])
        #expect(stream.wasFinished)
    }

    @Test("A session without audio finishes empty and never opens a stream")
    func emptySessionFinishesEmpty() async throws {
        let model = FakeMLXModel(stream: FakeMLXStream())
        let session = try makeSession(model: model)

        let transcript = try await session.finish()

        #expect(transcript == "")
        #expect(model.makeStreamCalls == 0)
    }

    @Test("Zero-length buffers are ignored")
    func emptyBuffersAreIgnored() async throws {
        let model = FakeMLXModel(stream: FakeMLXStream(deltas: ["x"]))
        let session = try makeSession(model: model)
        let format = try makeFormat(sampleRate: 16_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16))
        buffer.frameLength = 0

        session.append(buffer)
        _ = try await session.finish()

        #expect(model.makeStreamCalls == 0)
    }

    @Test("Cancel stops callbacks and fails the pending finish")
    func cancelStopsDelivery() async throws {
        let stream = FakeMLXStream(deltas: ["first", "second"])
        let model = FakeMLXModel(stream: stream)
        let partials = PartialCollector()
        let session = try makeSession(model: model, partials: partials)

        // Let the first chunk create the stream and deliver its partial result.
        session.append(try makeBuffer(sampleRate: 16_000, frames: 160))
        for _ in 0..<200 where partials.values.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(partials.values == ["first"])

        session.cancel()
        session.append(try makeBuffer(sampleRate: 16_000, frames: 160))
        try await Task.sleep(for: .milliseconds(50))

        do {
            _ = try await session.finish()
            Issue.record("Cancel should fail finish")
        } catch is CancellationError {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(partials.values == ["first"])
        #expect(stream.wasCancelled)
    }

    @Test("A decoding error is reported once and fails finish")
    func decodingFailurePropagates() async throws {
        let stream = FakeMLXStream(appendError: DecodeFailure())
        let model = FakeMLXModel(stream: stream)
        let failures = FailureCollector()
        let session = try makeSession(model: model, failures: failures)

        session.append(try makeBuffer(sampleRate: 16_000, frames: 160))

        do {
            _ = try await session.finish()
            Issue.record("A decode failure should fail finish")
        } catch let error as DecodeFailure {
            #expect(error == DecodeFailure())
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(failures.count == 1)
    }

    @Test("48 kHz input is resampled to the model's 16 kHz")
    func resamplesInput() async throws {
        let stream = FakeMLXStream(deltas: ["ok"])
        let model = FakeMLXModel(stream: stream)
        let session = try makeSession(model: model, inputSampleRate: 48_000)

        session.append(try makeBuffer(sampleRate: 48_000, frames: 4_800))
        _ = try await session.finish()

        let total = stream.appendedFrameCounts.reduce(0, +)
        #expect(total >= 1_500 && total <= 1_700, "Resampled \(total) frames instead of about 1,600")
    }

    // A blocked decoder must not block the main actor or a cooperative worker.
    private func waitForDecoder(_ started: DispatchSemaphore) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: started.wait(timeout: .now() + 5) == .success)
            }
        }
    }

    @Test("Pending audio beyond the shared budget overflows once and releases every reservation")
    func budgetOverflowStopsSession() async throws {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let stream = FakeMLXStream(deltas: [])
        stream.onAppend = {
            started.signal()
            release.wait()
        }
        let model = FakeMLXModel(stream: stream)
        let failures = FailureCollector()
        let session = try makeSession(model: model, failures: failures)
        let overflowBefore = PCMQueueBudget.shared.metrics.overflowEvents

        // First second starts decoding and blocks on the barrier.
        session.append(try makeBuffer(sampleRate: 16_000, frames: 16_000))
        #expect(await waitForDecoder(started))

        // 14 more seconds fit exactly in the 15-second budget.
        for _ in 0..<14 {
            session.append(try makeBuffer(sampleRate: 16_000, frames: 16_000))
        }
        #expect(failures.count == 0)
        #expect(PCMQueueBudget.shared.metrics.reservedSeconds > 14.9)

        // The 16th second is refused immediately without touching the decoder.
        session.append(try makeBuffer(sampleRate: 16_000, frames: 16_000))
        session.append(try makeBuffer(sampleRate: 16_000, frames: 16_000))
        #expect(failures.count == 1)
        #expect(PCMQueueBudget.shared.metrics.overflowEvents == overflowBefore + 1)

        let finish = Task { try await session.finish() }
        release.signal()
        do {
            _ = try await finish.value
            Issue.record("Overflow must not produce a successful truncated transcript")
        } catch let error as RecordingError {
            if case .audioQueueOverflow = error {
                // Expected.
            } else {
                Issue.record("Unexpected error: \(error)")
            }
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let metrics = PCMQueueBudget.shared.metrics
        #expect(metrics.reservedSeconds == 0)
        #expect(metrics.reservedBytes == 0)
    }

    @Test("Cancel releases queued reservations and never returns a transcript")
    func cancelReleasesReservations() async throws {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let stream = FakeMLXStream(deltas: [])
        stream.onAppend = {
            started.signal()
            release.wait()
        }
        let session = try makeSession(model: FakeMLXModel(stream: stream))

        session.append(try makeBuffer(sampleRate: 16_000, frames: 16_000))
        #expect(await waitForDecoder(started))
        for _ in 0..<5 {
            session.append(try makeBuffer(sampleRate: 16_000, frames: 16_000))
        }
        #expect(PCMQueueBudget.shared.metrics.reservedSeconds > 5.9)

        session.cancel()
        let finish = Task { try await session.finish() }
        release.signal()
        do {
            _ = try await finish.value
            Issue.record("Cancelled session must not finish successfully")
        } catch is CancellationError {
            // Expected.
        }

        #expect(PCMQueueBudget.shared.metrics.reservedSeconds == 0)
        #expect(PCMQueueBudget.shared.metrics.reservedBytes == 0)
    }

    @Test("16 and 48 kHz mono and stereo audio stays within budget and preserves frames")
    func formatsStayWithinBudget() async throws {
        for sampleRate in [16_000.0, 48_000.0] {
            for channels in [AVAudioChannelCount(1), 2] {
                let stream = FakeMLXStream(deltas: [])
                let model = FakeMLXModel(stream: stream)
                let session = try MLXRecordingSession(
                    model: model,
                    inputFormat: try makeFormat(sampleRate: sampleRate, channels: channels),
                    onPartial: { _ in },
                    onFailure: { _ in }
                )
                let frames = AVAudioFrameCount(sampleRate / 10)
                for _ in 0..<5 {
                    session.append(try makeBuffer(sampleRate: sampleRate, channels: channels, frames: frames))
                }
                _ = try await session.finish()
                let total = stream.appendedFrameCounts.reduce(0, +)
                // 0.5 seconds of input becomes about 8,000 frames at 16 kHz mono.
                #expect(total >= 7_000 && total <= 9_000, "\(sampleRate) Hz / \(channels) ch -> \(total)")
                #expect(PCMQueueBudget.shared.metrics.reservedSeconds == 0)
                #expect(PCMQueueBudget.shared.metrics.reservedBytes == 0)
            }
        }
    }

    // MARK: - Helpers

    private func makeSession(
        model: FakeMLXModel,
        inputSampleRate: Double = 16_000,
        partials: PartialCollector = PartialCollector(),
        failures: FailureCollector = FailureCollector()
    ) throws -> MLXRecordingSession {
        try MLXRecordingSession(
            model: model,
            inputFormat: makeFormat(sampleRate: inputSampleRate),
            onPartial: { partials.append($0) },
            onFailure: { failures.append($0) }
        )
    }

    private func makeFormat(sampleRate: Double, channels: AVAudioChannelCount = 1) throws -> AVAudioFormat {
        try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: channels,
                interleaved: false
            )
        )
    }

    private func makeBuffer(
        sampleRate: Double,
        channels: AVAudioChannelCount = 1,
        frames: AVAudioFrameCount
    ) throws -> AVAudioPCMBuffer {
        let format = try makeFormat(sampleRate: sampleRate, channels: channels)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames

        if let data = buffer.floatChannelData {
            for channelIndex in 0..<Int(channels) {
                let channel = data[channelIndex]
                for frame in 0..<Int(frames) {
                    channel[frame] = Float(frame % 8) / 8
                }
            }
        }

        return buffer
    }
}

// MARK: - Fakes

private nonisolated struct DecodeFailure: Error, Equatable {}

private nonisolated final class FakeMLXModel: MLXSpeechModel, @unchecked Sendable {
    let isAvailable = true

    private let stream: FakeMLXStream
    private let makeStreamCount = OSAllocatedUnfairLock(initialState: 0)

    init(stream: FakeMLXStream) {
        self.stream = stream
    }

    var makeStreamCalls: Int {
        makeStreamCount.withLock { $0 }
    }

    func makeStream() throws -> any MLXSpeechStream {
        makeStreamCount.withLock { $0 += 1 }
        return stream
    }
}

private nonisolated final class FakeMLXStream: MLXSpeechStream, @unchecked Sendable {
    private struct State {
        var appended: [[Float]] = []
        var wasFinished = false
        var wasCancelled = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let deltas: [String]
    private let appendError: Error?
    let finishResult: String
    var onAppend: (() -> Void)?

    init(
        deltas: [String] = [],
        appendError: Error? = nil,
        finishResult: String = ""
    ) {
        self.deltas = deltas
        self.appendError = appendError
        self.finishResult = finishResult
    }

    var appendedFrameCounts: [Int] {
        state.withLock { $0.appended.map(\.count) }
    }

    var wasFinished: Bool {
        state.withLock { $0.wasFinished }
    }

    var wasCancelled: Bool {
        state.withLock { $0.wasCancelled }
    }

    func append(_ samples: [Float]) throws -> String {
        onAppend?()
        if let appendError {
            throw appendError
        }

        let index = state.withLock { state -> Int in
            state.appended.append(samples)
            return state.appended.count - 1
        }
        return index < deltas.count ? deltas[index] : ""
    }

    func finish() throws -> String {
        state.withLock { $0.wasFinished = true }
        return finishResult
    }

    func cancel() {
        state.withLock { $0.wasCancelled = true }
    }
}

private nonisolated final class PartialCollector: @unchecked Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [String]())

    var values: [String] {
        storage.withLock { $0 }
    }

    func append(_ value: String) {
        storage.withLock { $0.append(value) }
    }
}

private nonisolated final class FailureCollector: @unchecked Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [Error]())

    var count: Int {
        storage.withLock { $0.count }
    }

    func append(_ error: Error) {
        storage.withLock { $0.append(error) }
    }
}
