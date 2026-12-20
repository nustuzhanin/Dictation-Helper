//
//  SegmentRotationTimingTests.swift
//  dictation helperTests
//
//  Risk map R2: rotation waits for a pause, but never past the hard deadline.
//

import AVFoundation
import Foundation
import os
import Testing
@testable import Dictation_Helper

@Suite("Segment rotation timing")
struct SegmentRotationTimingTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test("Chunk length is clamped to 4...40 seconds")
    func chunkIsClamped() {
        #expect(SegmentRotationTiming(segmentSeconds: 1, startedAt: start).chunkSeconds == 4)
        #expect(SegmentRotationTiming(segmentSeconds: 5, startedAt: start).chunkSeconds == 5)
        #expect(SegmentRotationTiming(segmentSeconds: 100, startedAt: start).chunkSeconds == 40)
    }

    @Test("Grace never exceeds eight seconds or pushes the total past forty")
    func graceIsBounded() {
        for seconds in [4.0, 5, 20, 25, 30, 35, 40] {
            let timing = SegmentRotationTiming(segmentSeconds: seconds, startedAt: start)

            #expect(timing.graceSeconds >= 0)
            #expect(timing.graceSeconds <= 8)
            #expect(timing.chunkSeconds + timing.graceSeconds <= 40)
            #expect(abs(timing.chunkDeadline.timeIntervalSince(start) - timing.chunkSeconds) < 0.000_001)
            #expect(abs(timing.hardDeadline.timeIntervalSince(start) - (timing.chunkSeconds + timing.graceSeconds)) < 0.000_001)
        }
    }

    @Test("Documented boundaries keep their expected grace")
    func boundaryValues() {
        func grace(_ seconds: Double) -> TimeInterval {
            SegmentRotationTiming(segmentSeconds: seconds, startedAt: start).graceSeconds
        }

        #expect(abs(grace(5) - 3) < 0.000_001)
        #expect(abs(grace(20) - 8) < 0.000_001)
        #expect(abs(grace(35) - 5) < 0.000_001)
        #expect(abs(grace(40) - 0) < 0.000_001)
    }
}

@Suite("Recording audio sink")
struct RecordingAudioSinkTests {
    @Test("Buffered frames replay in order at the segment seam")
    func replayedFramesKeepOrder() throws {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16_000,
                channels: 1,
                interleaved: false
            )
        )
        let sink = RecordingController.AudioSink()
        var received: [AVAudioFrameCount] = []

        sink.attach { buffer, _ in received.append(buffer.frameLength) }
        sink.append(try makeBuffer(format: format, frames: 10))
        #expect(received == [10])

        sink.beginBuffering()
        sink.append(try makeBuffer(format: format, frames: 20))
        sink.append(try makeBuffer(format: format, frames: 30))
        #expect(received == [10])

        sink.switchTo { buffer, _ in received.append(buffer.frameLength) }
        #expect(received == [10, 20, 30])

        sink.append(try makeBuffer(format: format, frames: 40))
        #expect(received == [10, 20, 30, 40])

        sink.detach()
    }

    @Test("Buffered audio overflow fires once and never silently drops a frame")
    func bufferedOverflowIsReported() throws {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16_000,
                channels: 1,
                interleaved: false
            )
        )
        let sink = RecordingController.AudioSink()
        let overflowCount = OSAllocatedUnfairLock(initialState: 0)
        sink.setOverflowHandler {
            overflowCount.withLock { $0 += 1 }
        }
        sink.attach { _, _ in }
        sink.beginBuffering()

        for _ in 0..<15 {
            sink.append(try makeBuffer(format: format, frames: 16_000))
        }
        #expect(overflowCount.withLock { $0 } == 0)

        // The 16th second exceeds the 15-second hard budget.
        sink.append(try makeBuffer(format: format, frames: 16_000))
        sink.append(try makeBuffer(format: format, frames: 16_000))
        #expect(overflowCount.withLock { $0 } == 1)
        sink.detach()
    }

    private func makeBuffer(
        format: AVAudioFormat,
        frames: AVAudioFrameCount
    ) throws -> AVAudioPCMBuffer {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames

        if let channel = buffer.floatChannelData?[0] {
            for frame in 0..<Int(frames) {
                channel[frame] = Float(frame) / Float(max(frames, 1))
            }
        }

        return buffer
    }
}
