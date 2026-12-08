import Foundation
import XCTest
import os
@testable import GigaAMNative

/// This is an isolated test cache, not macOS App Sandbox. Only the remote HTTP
/// responses are simulated: preparation, download, validation, progress, and file
/// operations use production code. Fake weights are never passed to MLX inference.
final class ModelStoreSandboxTests: XCTestCase {
    private static let files: [(name: String, size: Int64)] = [
        ("config.json", 2_826), ("e2e_tokenizer.model", 14_686),
        ("model.safetensors", DownloadServer.modelSize), ("LICENSE", 1_061)
    ]

    private func directory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("dictation-store-tests-\(UUID().uuidString)")
    }

    func testFreshInstallReportsVisiblePercentagesBeforeWeightsAreCached() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        let cache = directory()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: cache)
        }
        let intermediate = expectation(description: "A visible percentage while weights are still downloading")
        let values = OSAllocatedUnfairLock(initialState: [Int64]())
        let sawIntermediate = OSAllocatedUnfairLock(initialState: false)
        let total = Self.files.reduce(Int64(0)) { $0 + $1.size }
        let modelURL = cache.appendingPathComponent("model.safetensors")
        let prepared = try await GigaAMModelStore.prepare(in: cache, files: Self.files,
                                                         remoteURL: { base.appendingPathComponent($0) }) { progress in
            XCTAssertEqual(progress.totalBytes, total)
            values.withLock { $0.append(progress.downloadedBytes) }
            let percent = Int((Double(progress.downloadedBytes) / Double(total) * 100).rounded())
            if (1...99).contains(percent), !FileManager.default.fileExists(atPath: modelURL.path) {
                sawIntermediate.withLock { seen in
                    if !seen {
                        seen = true
                        intermediate.fulfill()
                    }
                }
            }
        }
        await fulfillment(of: [intermediate], timeout: 1)
        XCTAssertEqual(prepared, cache)
        let counts = values.withLock { $0 }
        XCTAssertGreaterThan(counts.count, Self.files.count, "File-completion updates alone are not sufficient")
        XCTAssertEqual(counts, counts.sorted())
        XCTAssertEqual(counts.last, total)
        XCTAssertTrue(sawIntermediate.withLock { $0 })
        for file in Self.files {
            XCTAssertEqual(try Data(contentsOf: cache.appendingPathComponent(file.name)).count, Int(file.size))
        }
        XCTAssertEqual(server.requestPaths, Self.files.map { "/" + $0.name })
        let percentages = Set(counts.map { Int((Double($0) / Double(total) * 100).rounded()) }).sorted()
        print("Isolated fresh install: \(percentages)%; all files validated in a temporary cache")
    }

    func testPreparedCacheDoesNotResolveAnyNetworkURL() async throws {
        let cache = directory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for file in Self.files {
            try Data(repeating: 120, count: Int(file.size)).write(to: cache.appendingPathComponent(file.name))
        }
        let prepared = try await GigaAMModelStore.prepare(in: cache, files: Self.files, remoteURL: { _ in
            XCTFail("A prepared cache must not even resolve a download URL")
            return URL(string: "http://127.0.0.1:1/unused")!
        }) { _ in
            XCTFail("A cache hit must not pretend to download anything")
        }
        XCTAssertEqual(prepared, cache)
    }

    func testPartialCacheReusesCompleteFilesAndReplacesCorruptWeights() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        let cache = directory()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: cache)
        }
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for file in Self.files.prefix(2) {
            try Data(repeating: 120, count: Int(file.size)).write(to: cache.appendingPathComponent(file.name))
        }
        try Data("broken".utf8).write(to: cache.appendingPathComponent("model.safetensors"))
        _ = try await GigaAMModelStore.prepare(in: cache, files: Self.files,
                                              remoteURL: { base.appendingPathComponent($0) }) { _ in }
        XCTAssertEqual(server.requestPaths, ["/model.safetensors", "/LICENSE"])
        XCTAssertEqual(try Data(contentsOf: cache.appendingPathComponent("model.safetensors")).count,
                       Int(DownloadServer.modelSize))
    }

    func testWrongSizeIsRejectedAndNeverCached() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        let cache = directory()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: cache)
        }
        do {
            _ = try await GigaAMModelStore.prepare(in: cache,
                                                  files: [("model.safetensors", DownloadServer.modelSize + 1)],
                                                  remoteURL: { base.appendingPathComponent($0) }) { _ in }
            XCTFail("Expected a model size validation error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("incomplete model.safetensors"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.appendingPathComponent("model.safetensors").path))
    }

    func testHTTPErrorIsRejectedAndNeverCached() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        let cache = directory()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: cache)
        }
        do {
            _ = try await GigaAMModelStore.prepare(in: cache, files: [("model.safetensors", 1)],
                                                  remoteURL: { _ in base.appendingPathComponent("error") }) { _ in }
            XCTFail("Expected HTTP response validation to fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("HTTP error fetching model.safetensors"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.appendingPathComponent("model.safetensors").path))
    }

    func testCancellationLeavesNoWeightsAndRetryReusesSmallFiles() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        let cache = directory()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: cache)
        }
        let started = expectation(description: "Weight download started after the small files")
        let seen = OSAllocatedUnfairLock(initialState: false)
        let smallFiles = Self.files.prefix(2).reduce(Int64(0)) { $0 + $1.size }
        let files = Self.files
        let transfer = Task { @Sendable [cache, base, started, seen, smallFiles, files] in
            try await GigaAMModelStore.prepare(in: cache, files: files,
                                               remoteURL: { base.appendingPathComponent($0) }) { progress in
                if progress.downloadedBytes > smallFiles {
                    seen.withLock { value in
                        if !value {
                            value = true
                            started.fulfill()
                        }
                    }
                }
            }
        }
        await fulfillment(of: [started], timeout: 10)
        transfer.cancel()
        do {
            _ = try await transfer.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.appendingPathComponent("model.safetensors").path))
        _ = try await GigaAMModelStore.prepare(in: cache, files: Self.files,
                                              remoteURL: { base.appendingPathComponent($0) }) { _ in }
        XCTAssertEqual(server.requestPaths.filter { $0 == "/config.json" }.count, 1)
        XCTAssertEqual(server.requestPaths.filter { $0 == "/e2e_tokenizer.model" }.count, 1)
        XCTAssertEqual(server.requestPaths.filter { $0 == "/model.safetensors" }.count, 2)
        XCTAssertEqual(try Data(contentsOf: cache.appendingPathComponent("model.safetensors")).count,
                       Int(DownloadServer.modelSize))
    }
}
