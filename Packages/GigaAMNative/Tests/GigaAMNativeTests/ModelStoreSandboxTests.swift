import CryptoKit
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

    private static let pinnedSizes: [(String, Int64)] = [
        ("config.json", 2_826), ("e2e_tokenizer.model", 14_686),
        ("model.safetensors", 486_276_070), ("LICENSE", 1_061)
    ]

    private func createSparsePinnedSnapshot(at directory: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, size) in Self.pinnedSizes {
            let url = directory.appendingPathComponent(name)
            manager.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(size))
            try handle.close()
        }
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

    // MARK: - MOD-02 verification and MOD-01 safe deletion

    private static func hash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testSameLengthCorruptionIsRejectedRepairedAndCached() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        let cache = directory()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: cache)
        }
        let payload = Data(repeating: 120, count: 2_826)
        let expected = [("config.json", Int64(payload.count))]
        let hashes = ["config.json": Self.hash(of: payload)]
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var corrupt = payload
        corrupt[10] = 7
        try corrupt.write(to: cache.appendingPathComponent("config.json"))

        // The corrupted same-size file must never be trusted by size alone.
        let repaired = try await GigaAMModelStore.prepare(
            in: cache,
            files: expected,
            sha256: hashes,
            remoteURL: { base.appendingPathComponent($0) }
        ) { _ in }
        XCTAssertEqual(repaired, cache)
        XCTAssertEqual(try Data(contentsOf: cache.appendingPathComponent("config.json")), payload)
        XCTAssertEqual(server.requestPaths, ["/config.json"])

        // The verified revision/manifest/stamp is cached: a second prepare
        // neither hashes again through network nor requests any file.
        _ = try await GigaAMModelStore.prepare(
            in: cache,
            files: expected,
            sha256: hashes,
            remoteURL: { _ in
                XCTFail("A verified cache hit must not resolve a network URL")
                return URL(string: "http://127.0.0.1:1/unused")!
            }
        ) { _ in }

        // Modifying one byte with the same length invalidates the stamp cache.
        corrupt[20] = 9
        let file = cache.appendingPathComponent("config.json")
        try corrupt.write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)],
            ofItemAtPath: file.path
        )
        _ = try await GigaAMModelStore.prepare(
            in: cache,
            files: expected,
            sha256: hashes,
            remoteURL: { base.appendingPathComponent($0) }
        ) { _ in }
        XCTAssertEqual(server.requestPaths, ["/config.json", "/config.json"])
        XCTAssertEqual(try Data(contentsOf: file), payload)
    }

    func testCorruptExternalLookupIsReadOnlyAndVerificationIsOffMainThreadFriendly() async throws {
        let external = directory()
        defer { try? FileManager.default.removeItem(at: external) }
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let payload = Data(repeating: 120, count: 2_826)
        var corrupt = payload
        corrupt[0] = 66
        let file = external.appendingPathComponent("config.json")
        try corrupt.write(to: file)
        let files = [("config.json", Int64(payload.count))]
        let hashes = ["config.json": Self.hash(of: payload)]

        let valid = await GigaAMModelStore.verifyDirectory(external, files: files, sha256: hashes)
        XCTAssertFalse(valid)
        XCTAssertEqual(try Data(contentsOf: file), corrupt, "Verification must never modify an external cache")

        // Repair is allowed only in a separate local directory.
        let server = try DownloadServer()
        let base = try await server.start()
        let local = directory()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: local)
        }
        _ = try await GigaAMModelStore.prepare(
            in: local,
            files: files,
            sha256: hashes,
            remoteURL: { base.appendingPathComponent($0) }
        ) { _ in }
        XCTAssertEqual(try Data(contentsOf: local.appendingPathComponent("config.json")), payload)
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
    }

    func testDeleteLocalInstallationNeverTouchesExternalCache() async throws {
        let root = directory()
        let support = root.appendingPathComponent("Support")
        let hfHome = root.appendingPathComponent("HF")
        let localModels = support.appendingPathComponent("DictationHelper/Models/GigaAM-v4")
        let local = localModels.appendingPathComponent(GigaAMModelStore.revision)
        let hub = hfHome.appendingPathComponent("hub/models--vanch007--GigaAM-v4-MLX/snapshots")
        let external = hub.appendingPathComponent(GigaAMModelStore.revision)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        try createSparsePinnedSnapshot(at: local)
        try createSparsePinnedSnapshot(at: external)
        let externalMarker = external.appendingPathComponent("marker")
        try Data("external".utf8).write(to: externalMarker)

        let environment = ["HF_HOME": hfHome.path]
        let installation = GigaAMModelStore.installation(
            homeDirectory: root,
            environment: environment,
            applicationSupport: support
        )
        XCTAssertNotNil(installation.localDirectory)
        XCTAssertNotNil(installation.externalDirectory)

        let removed = try await GigaAMModelStore.deleteLocalInstallation(applicationSupport: support)
        XCTAssertTrue(removed)
        XCTAssertFalse(manager.fileExists(atPath: local.path))
        XCTAssertEqual(try Data(contentsOf: externalMarker), Data("external".utf8))
        let after = GigaAMModelStore.installation(
            homeDirectory: root,
            environment: environment,
            applicationSupport: support
        )
        XCTAssertNil(after.localDirectory)
        XCTAssertNotNil(after.externalDirectory)
        let secondDelete = try await GigaAMModelStore.deleteLocalInstallation(applicationSupport: support)
        XCTAssertFalse(secondDelete)
    }

    func testDeleteLocalRefusesSymlinkEscapingOwnRoot() async throws {
        let root = directory()
        let support = root.appendingPathComponent("Support")
        let localModels = support.appendingPathComponent("DictationHelper/Models/GigaAM-v4")
        let outside = root.appendingPathComponent("Outside")
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: localModels, withIntermediateDirectories: true)
        try manager.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: outside.appendingPathComponent("precious"))
        let link = localModels.appendingPathComponent(GigaAMModelStore.revision)
        try manager.createSymbolicLink(at: link, withDestinationURL: outside)

        do {
            _ = try await GigaAMModelStore.deleteLocalInstallation(applicationSupport: support)
            XCTFail("A symlinked model directory must be refused")
        } catch let error as GigaAMModelStoreError {
            XCTAssertEqual(error, .unsafeInstallationPath)
        }
        XCTAssertTrue(manager.fileExists(atPath: outside.appendingPathComponent("precious").path))
    }

    func testInstallationFindsSparseSizedCopiesWithoutDeletingExternal() throws {
        let root = directory()
        let support = root.appendingPathComponent("Support")
        let hf = root.appendingPathComponent("HF")
        let local = support.appendingPathComponent("DictationHelper/Models/GigaAM-v4/\(GigaAMModelStore.revision)")
        let external = hf.appendingPathComponent("hub/models--vanch007--GigaAM-v4-MLX/snapshots/\(GigaAMModelStore.revision)")
        defer { try? FileManager.default.removeItem(at: root) }
        try createSparsePinnedSnapshot(at: local)
        try createSparsePinnedSnapshot(at: external)
        let installation = GigaAMModelStore.installation(
            homeDirectory: root,
            environment: ["HF_HOME": hf.path],
            applicationSupport: support
        )
        XCTAssertEqual(installation.localDirectory?.resolvingSymlinksInPath().path, local.resolvingSymlinksInPath().path)
        XCTAssertEqual(installation.externalDirectory?.resolvingSymlinksInPath().path, external.resolvingSymlinksInPath().path)
        XCTAssertTrue(installation.hasAnyCopy)
    }

}
