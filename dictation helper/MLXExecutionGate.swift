//
//  MLXExecutionGate.swift
//  dictation helper
//

import Foundation

/// Serializes every MLX runtime operation in the process: weight loading,
/// inference and `Memory.clearCache()`.
///
/// `mlx-swift` (and the C++ runtime below it) is not safe to drive from two
/// threads at once: weight loading, lazy graph evaluation, stream state and
/// device selection (including the legacy process-wide default device) share
/// global runtime state. Loading a model while another one is decoding can
/// produce crashes or wrong results.
///
/// The gate is a plain semaphore rather than an actor because the inference path
/// is synchronous and runs on `MLXRecordingSession.queue`, while the loaders are
/// async. Both wait on the same permit, so they can never overlap.
nonisolated final class MLXExecutionGate: @unchecked Sendable {
    static let shared = MLXExecutionGate()

    private let semaphore = DispatchSemaphore(value: 1)
    /// Dedicated queue for async waiters, so suspended loaders never block a
    /// Swift concurrency worker thread.
    private let waitQueue = DispatchQueue(label: "dictation.mlx.gate", qos: .userInitiated)

    private init() {}

    /// Waits for the gate without blocking a cooperative thread.
    func acquire() async {
        await withCheckedContinuation { continuation in
            waitQueue.async {
                self.semaphore.wait()
                continuation.resume()
            }
        }
    }

    /// Blocking variant for the synchronous inference queue.
    func acquireBlocking() {
        semaphore.wait()
    }

    func release() {
        semaphore.signal()
    }

    /// Runs a synchronous MLX operation under the gate.
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        acquireBlocking()
        defer { release() }
        return try body()
    }

    /// Runs an async MLX operation under the gate. Every exit path releases it.
    func withAsyncLock<T>(_ body: () async throws -> T) async throws -> T {
        await acquire()
        do {
            let value = try await body()
            release()
            return value
        } catch {
            release()
            throw error
        }
    }
}
