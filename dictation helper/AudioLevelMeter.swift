//
//  AudioLevelMeter.swift
//  dictation helper
//
//  One RMS meter on the existing microphone tap, shared by both recognition
//  engines. The audio thread publishes a measurement through a lock-free
//  single-writer/single-reader seqlock; the UI reads the latest value and
//  smooths it with monotonic time. No allocation, logging or SwiftUI work
//  happens on the audio thread.
//

import Accelerate
import AVFoundation
import Foundation
import QuartzCore
import Synchronization

nonisolated struct AudioLevelMeasurement: Equatable, Sendable {
    let rms: Float
    let timestamp: Double
}

nonisolated protocol AudioLevelMetering: AnyObject, Sendable {
    func ingest(_ buffer: AVAudioPCMBuffer)
}

nonisolated protocol AudioLevelReading: AnyObject, Sendable {
    func latestMeasurement() -> AudioLevelMeasurement?
}

nonisolated final class AudioLevelMeter: AudioLevelMetering, AudioLevelReading, @unchecked Sendable {
    // Seqlock state: even sequence means a complete sample, odd means a write
    // is in progress. The reader retries instead of blocking either thread.
    private let sequence = Atomic<UInt64>(0)
    private let rmsBits = Atomic<UInt32>(0)
    private let timestampBits = Atomic<UInt64>(0)

    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard let rms = Self.rootMeanSquare(of: buffer) else { return }
        publish(rms: rms, timestamp: CACurrentMediaTime())
    }

    func latestMeasurement() -> AudioLevelMeasurement? {
        for _ in 0..<8 {
            let start = sequence.load(ordering: .acquiring)
            if start & 1 == 1 { continue }
            let rms = Float(bitPattern: rmsBits.load(ordering: .relaxed))
            let timestamp = Double(bitPattern: timestampBits.load(ordering: .relaxed))
            let end = sequence.load(ordering: .acquiring)
            if start == end {
                return AudioLevelMeasurement(rms: rms, timestamp: timestamp)
            }
        }
        return nil
    }

    private func publish(rms: Float, timestamp: Double) {
        let start = sequence.load(ordering: .relaxed)
        sequence.store(start &+ 1, ordering: .relaxed)
        rmsBits.store(rms.bitPattern, ordering: .relaxed)
        timestampBits.store(timestamp.bitPattern, ordering: .relaxed)
        sequence.store(start &+ 2, ordering: .releasing)
    }

    /// Root mean square over all channels: average channel powers first, take
    /// the square root once. Supports the float PCM formats the input tap can
    /// provide, including interleaved buffers, and uses the actual frame and
    /// byte lengths rather than the capacity.
    nonisolated static func rootMeanSquare(of buffer: AVAudioPCMBuffer) -> Float? {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0, buffer.format.commonFormat == .pcmFormatFloat32 else {
            return nil
        }

        let buffers = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: buffer.mutableAudioBufferList)
        )
        guard !buffers.isEmpty else { return nil }

        var powerSum: Float = 0
        var countedChannels = 0

        if buffer.format.isInterleaved {
            guard let data = buffers[0].mData?.assumingMemoryBound(to: Float.self) else {
                return nil
            }
            let availableFrames = Int(buffers[0].mDataByteSize) / (MemoryLayout<Float>.size * channels)
            let sampleCount = min(frames, availableFrames)
            guard sampleCount > 0 else { return nil }
            for channel in 0..<channels {
                var channelRMS: Float = 0
                vDSP_rmsqv(
                    data.advanced(by: channel),
                    vDSP_Stride(channels),
                    &channelRMS,
                    vDSP_Length(sampleCount)
                )
                powerSum += channelRMS * channelRMS
                countedChannels += 1
            }
        } else {
            for channel in 0..<min(channels, buffers.count) {
                guard let data = buffers[channel].mData?.assumingMemoryBound(to: Float.self) else {
                    continue
                }
                let availableFrames = Int(buffers[channel].mDataByteSize) / MemoryLayout<Float>.size
                let sampleCount = min(frames, availableFrames)
                guard sampleCount > 0 else { continue }
                var channelRMS: Float = 0
                vDSP_rmsqv(data, 1, &channelRMS, vDSP_Length(sampleCount))
                powerSum += channelRMS * channelRMS
                countedChannels += 1
            }
        }

        guard countedChannels > 0 else { return nil }
        let rms = sqrt(max(powerSum / Float(countedChannels), 0))
        return rms.isFinite ? rms : nil
    }
}

/// Pure level mapping and smoothing used on the drawing side.
///
/// dBFS is mapped linearly from [-55, -15] to [0, 1]. Rising levels use a
/// fast 35 ms time constant and falling levels a relaxed 180 ms one. If no
/// fresh audio sample has arrived for 150 ms the target is silence, so a
/// stopped tap fades out without a jump.
nonisolated struct AudioLevelSmoother: Sendable {
    static let floorDB: Float = -55
    static let ceilingDB: Float = -15
    static let rangeDB: Float = 40
    static let attackSeconds: Double = 0.035
    static let releaseSeconds: Double = 0.180
    static let silenceTimeout: Double = 0.150

    private(set) var level: Float = 0
    private var lastUpdateTime: Double?

    mutating func reset() {
        level = 0
        lastUpdateTime = nil
    }

    static func normalizedTarget(rms: Float) -> Float {
        let clamped = max(rms, 0.000_001)
        let dbfs = 20 * log10f(clamped)
        return min(max((dbfs - floorDB) / rangeDB, 0), 1)
    }

    /// Returns the smoothed level for the current frame time.
    @discardableResult
    mutating func update(
        measurement: AudioLevelMeasurement?,
        now: Double,
        notBefore: Double? = nil
    ) -> Float {
        let fresh: AudioLevelMeasurement?
        if let measurement,
           measurement.timestamp >= (notBefore ?? -Double.infinity) - 0.05,
           now - measurement.timestamp <= Self.silenceTimeout,
           measurement.timestamp - now <= 0.05 {
            fresh = measurement
        } else {
            fresh = nil
        }
        return update(rms: fresh?.rms, now: now)
    }

    @discardableResult
    mutating func update(rms: Float?, now: Double) -> Float {
        let target = rms.map(Self.normalizedTarget) ?? 0
        let dt: Double
        if let lastUpdateTime {
            dt = min(max(now - lastUpdateTime, 0), 0.25)
        } else {
            dt = 0
        }
        lastUpdateTime = max(lastUpdateTime ?? now, now)

        let tau = target > level ? Self.attackSeconds : Self.releaseSeconds
        let alpha = 1 - exp(-dt / tau)
        level += (target - level) * Float(alpha)
        if target == 0, level < 0.0005 {
            level = 0
        }
        return min(max(level, 0), 1)
    }

    @discardableResult
    mutating func update(measurement: AudioLevelMeasurement?, at now: Double) -> Float {
        update(measurement: measurement, now: now, notBefore: nil)
    }
}
