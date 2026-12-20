//
//  AudioLevelMeterTests.swift
//  dictation helperTests
//
//  Unit tests for the shared RMS meter and the pure level mapping/smoothing.
//  Synthetic buffers only: no microphone, no TCC, no real time.
//

import AVFoundation
import Foundation
import Testing
@testable import Dictation_Helper

@Suite("Audio level meter")
struct AudioLevelMeterTests {
    @Test("RMS uses the actual frames of a float buffer")
    func monoRMS() throws {
        let buffer = try makeMonoBuffer(samples: [Float](repeating: 0.5, count: 480))
        let rms = try #require(AudioLevelMeter.rootMeanSquare(of: buffer))
        #expect(abs(rms - 0.5) < 0.0001)
    }

    @Test("Stereo channel powers are averaged before taking the root")
    func stereoRMSAveragesPowers() throws {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48_000,
                channels: 2,
                interleaved: false
            )
        )
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        buffer.frameLength = 480
        let channels = try #require(buffer.floatChannelData)
        for frame in 0..<480 {
            channels[0][frame] = 0.6
            channels[1][frame] = 0
        }

        let rms = try #require(AudioLevelMeter.rootMeanSquare(of: buffer))
        // sqrt((0.6^2 + 0^2) / 2) = 0.424264...
        #expect(abs(rms - sqrtf(0.18)) < 0.0001)
    }

    @Test("Interleaved float buffers are read with the channel stride")
    func interleavedRMS() throws {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48_000,
                channels: 2,
                interleaved: true
            )
        )
        let frames: AVAudioFrameCount = 240
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let list = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: buffer.mutableAudioBufferList)
        )
        let data = try #require(list[0].mData?.assumingMemoryBound(to: Float.self))
        for frame in 0..<Int(frames) {
            data[frame * 2] = 0.3
            data[frame * 2 + 1] = 0.4
        }

        let rms = try #require(AudioLevelMeter.rootMeanSquare(of: buffer))
        // sqrt((0.3^2 + 0.4^2) / 2) = 0.353553...
        #expect(abs(rms - sqrtf(0.125)) < 0.0001)
    }

    @Test("Zero-length and empty buffers produce no measurement")
    func emptyBufferIsIgnored() throws {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48_000,
                channels: 1,
                interleaved: false
            )
        )
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32))
        buffer.frameLength = 0
        #expect(AudioLevelMeter.rootMeanSquare(of: buffer) == nil)
    }

    @Test("The meter publishes the latest RMS with a timestamp")
    func meterPublishesMeasurement() throws {
        let meter = AudioLevelMeter()
        let buffer = try makeMonoBuffer(samples: [Float](repeating: 0.25, count: 256))

        meter.ingest(buffer)

        let measurement = try #require(meter.latestMeasurement())
        #expect(abs(measurement.rms - 0.25) < 0.0001)
        #expect(measurement.timestamp > 0)
    }

    @Test("dBFS maps linearly from -55...-15 to 0...1")
    func normalizationThresholds() {
        let floor = rms(forDecibels: -55)
        let middle = rms(forDecibels: -35)
        let ceiling = rms(forDecibels: -15)

        #expect(abs(AudioLevelSmoother.normalizedTarget(rms: floor) - 0) < 0.001)
        #expect(abs(AudioLevelSmoother.normalizedTarget(rms: middle) - 0.5) < 0.001)
        #expect(abs(AudioLevelSmoother.normalizedTarget(rms: ceiling) - 1) < 0.001)
        #expect(AudioLevelSmoother.normalizedTarget(rms: 0) == 0)
        #expect(AudioLevelSmoother.normalizedTarget(rms: 0.000_01) == 0)
        #expect(AudioLevelSmoother.normalizedTarget(rms: 0.5) == 1)
    }

    @Test("Attack reaches half amplitude within 100 ms at 30 and 60 fps")
    func attackMeetsLatency() {
        for fps in [30.0, 60.0] {
            var smoother = AudioLevelSmoother()
            let start = 10.0
            let dt = 1.0 / fps
            let frames = Int((0.100 * fps).rounded(.down))
            var level: Float = 0
            for frame in 0...frames {
                let now = start + Double(frame) * dt
                level = smoother.update(
                    rms: rms(forDecibels: -15),
                    now: now
                )
            }
            #expect(level > 0.5, "fps \(fps): level after 100 ms was \(level)")
            let firstFrame = smoother.update(rms: rms(forDecibels: -15), now: start + dt)
            #expect(firstFrame > 0)
        }
    }

    @Test("Release stays under 10 percent after 500 ms of silence")
    func releaseDecays() {
        for fps in [30.0, 60.0] {
            var smoother = AudioLevelSmoother()
            let start = 20.0
            let dt = 1.0 / fps
            var now = start
            for _ in 0..<Int(0.120 * fps) {
                now += dt
                _ = smoother.update(rms: rms(forDecibels: -15), now: now)
            }
            let held = smoother.level
            #expect(held > 0.5)

            for _ in 0..<Int(0.500 * fps) {
                now += dt
                _ = smoother.update(rms: nil, now: now)
            }
            #expect(smoother.level < 0.1, "fps \(fps): level after 500 ms silence was \(smoother.level)")
        }
    }

    @Test("Falling levels use the slower release time constant")
    func attackAndReleaseDiffer() {
        var rising = AudioLevelSmoother()
        var falling = AudioLevelSmoother()
        var now = 5.0
        let dt = 1.0 / 60.0

        for _ in 0..<6 {
            now += dt
            _ = rising.update(rms: rms(forDecibels: -35), now: now)
        }

        // Bring one smoother to 1.0 first, then drop its target to 0.5.
        for _ in 0..<120 {
            now += dt
            _ = falling.update(rms: rms(forDecibels: -15), now: now)
        }
        let full = falling.level
        for _ in 0..<6 {
            now += dt
            _ = falling.update(rms: rms(forDecibels: -35), now: now)
        }
        let drop = full - falling.level
        let rise = rising.level
        #expect(rise > drop)
    }

    @Test("A measurement older than 150 ms is treated as silence")
    func staleMeasurementFades() {
        var fresh = AudioLevelSmoother()
        var stale = AudioLevelSmoother()
        let sampleTime = 30.0
        let rmsValue = rms(forDecibels: -15)

        var now = sampleTime
        for _ in 0..<18 {
            _ = fresh.update(rms: rmsValue, now: now)
            _ = stale.update(rms: rmsValue, now: now)
            now += 1.0 / 60.0
        }

        // fresh keeps receiving samples; stale keeps using the same timestamp.
        for _ in 0..<60 {
            now += 1.0 / 60.0
            let freshMeasurement = AudioLevelMeasurement(rms: rmsValue, timestamp: now)
            let staleMeasurement = AudioLevelMeasurement(rms: rmsValue, timestamp: sampleTime)
            _ = fresh.update(measurement: freshMeasurement, now: now)
            _ = stale.update(measurement: staleMeasurement, now: now)
        }
        #expect(fresh.level > 0.9)
        #expect(stale.level < 0.1)

        // During the 150 ms grace window the old sample is still accepted.
        var grace = AudioLevelSmoother()
        var graceNow = sampleTime
        for frame in 0..<9 {
            graceNow = sampleTime + Double(frame) / 60.0
            let measurement = AudioLevelMeasurement(rms: rmsValue, timestamp: sampleTime)
            _ = grace.update(measurement: measurement, now: graceNow)
        }
        #expect(graceNow - sampleTime <= AudioLevelSmoother.silenceTimeout)
        #expect(grace.level > 0.8)
    }

    @Test("Measurements from before the session start are ignored")
    func measurementBeforeSessionIsIgnored() {
        var smoother = AudioLevelSmoother()
        let sessionStart = 40.0
        let old = AudioLevelMeasurement(rms: rms(forDecibels: -15), timestamp: 39.0)
        for frame in 1...30 {
            let now = sessionStart + Double(frame) / 60.0
            _ = smoother.update(measurement: old, now: now, notBefore: sessionStart)
        }
        #expect(smoother.level == 0)
    }

    @Test("Reset clears smoothing state for a new session")
    func resetClearsState() {
        var smoother = AudioLevelSmoother()
        _ = smoother.update(rms: rms(forDecibels: -15), now: 1.0)
        _ = smoother.update(rms: rms(forDecibels: -15), now: 1.2)
        #expect(smoother.level > 0.5)
        smoother.reset()
        #expect(smoother.level == 0)
        // First frame after reset has no elapsed dt, so it does not jump.
        let first = smoother.update(rms: rms(forDecibels: -15), now: 2.0)
        #expect(first == 0)
    }

    private func rms(forDecibels decibels: Float) -> Float {
        powf(10, decibels / 20)
    }

    private func makeMonoBuffer(samples: [Float]) throws -> AVAudioPCMBuffer {
        let format = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48_000,
                channels: 1,
                interleaved: false
            )
        )
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        )
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let channel = try #require(buffer.floatChannelData?[0])
        for (index, sample) in samples.enumerated() {
            channel[index] = sample
        }
        return buffer
    }
}
