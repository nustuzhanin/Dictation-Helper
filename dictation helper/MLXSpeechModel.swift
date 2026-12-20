//
//  MLXSpeechModel.swift
//  dictation helper
//

import Foundation
import Metal

/// Availability of a usable Metal device. Injected before any MLX/Memory
/// initialization so unsupported machines get a normal error instead of a crash.
nonisolated protocol MetalAvailabilityProviding: Sendable {
    var isAvailable: Bool { get }
}

nonisolated enum MetalAvailabilityCheck {
    /// Both conditions are required before any MLX/Memory initialization.
    static func isAvailable(deviceCount: Int, hasDefaultDevice: Bool) -> Bool {
        deviceCount > 0 && hasDefaultDevice
    }
}

nonisolated struct SystemMetalAvailability: MetalAvailabilityProviding {
    var isAvailable: Bool {
        MetalAvailabilityCheck.isAvailable(
            deviceCount: MTLCopyAllDevices().count,
            hasDefaultDevice: MTLCreateSystemDefaultDevice() != nil
        )
    }
}

/// Describes a selected local model and loads the right adapter for it.
nonisolated struct MLXModelConfiguration: Sendable {
    let descriptor: MLXModelDescriptor
    let cacheRoot: URL
    let localeIdentifier: String
    let metalAvailability: any MetalAvailabilityProviding
    let allowExternalGigaAM: Bool

    var language: String? {
        MLXModelLanguage.name(for: localeIdentifier, descriptor: descriptor)
    }

    nonisolated func load(
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> any MLXSpeechModel {
        guard metalAvailability.isAvailable else {
            throw MLXModelStoreError.metalUnavailable
        }
        switch descriptor.family {
        case .gigaAM:
            return try await NativeMLXSpeechModel.load(language: language, metalAvailability: metalAvailability, allowExternal: allowExternalGigaAM, onProgress: onProgress)
        case .parakeet, .qwen3ASR:
            return try await MLXAudioSpeechModel.load(configuration: self, onProgress: onProgress)
        case .apple, .unsupported:
            throw MLXModelStoreError.unsupportedArchitecture(descriptor.family.rawValue)
        }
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
    /// Updates the language hint used by the next segment. Models that infer the
    /// language themselves ignore it.
    func updateLanguage(_ language: String?)
    /// Asks an in-flight generation to stop as soon as possible.
    func cancelGeneration()
}

extension MLXSpeechModel {
    nonisolated func updateLanguage(_ language: String?) {}
    nonisolated func cancelGeneration() {}
}

nonisolated protocol MLXSpeechStream {
    /// Both methods return only the new text since the previous call.
    func append(_ samples: [Float]) throws -> String
    func finish() throws -> String
    func cancel()
    /// Clears the text accumulated by a streaming model without finishing it.
    func resetText()
}

extension MLXSpeechStream {
    nonisolated func resetText() {}
}
