import CryptoKit
import Foundation

/// Where the pinned GigaAM snapshot was found. Both paths may be present at the
/// same time; only the application-owned local copy is ever deleted by the app.
public struct GigaAMInstallation: Equatable, Sendable {
    public let localDirectory: URL?
    public let externalDirectory: URL?

    public init(localDirectory: URL?, externalDirectory: URL?) {
        self.localDirectory = localDirectory
        self.externalDirectory = externalDirectory
    }

    public var hasAnyCopy: Bool {
        localDirectory != nil || externalDirectory != nil
    }
}

public enum GigaAMModelStoreError: LocalizedError {
    case unsafeInstallationPath

    public var errorDescription: String? {
        switch self {
        case .unsafeInstallationPath:
            return "The GigaAM model folder contains an unexpected symbolic link and was not changed."
        }
    }
}

public struct ModelProgress: Sendable {
    public let downloadedBytes: Int64
    public let totalBytes: Int64
}

/// A pinned snapshot makes downloads reproducible and prevents mixing model revisions.
public enum GigaAMModelStore {
    public static let repositoryID = "vanch007/GigaAM-v4-MLX"
    public static let revision = "2cd1375c1fe022f3f80eb3408b90b8d9405c7515"
    // Exact sizes of the pinned snapshot, not estimates from HTTP redirects.
    private static let files: [(name: String, size: Int64)] = [
        ("config.json", 2_826), ("e2e_tokenizer.model", 14_686),
        ("model.safetensors", 486_276_070), ("LICENSE", 1_061)
    ]
    // SHA-256 of the pinned snapshot. The two large files use the LFS oids; the
    // small files were hashed once from the pinned revision.
    private static let fileHashes: [String: String] = [
        "config.json": "05bc09964ee47e29c1e926ef01d70978e3d686d102f1ca0324067bead88682ca",
        "e2e_tokenizer.model": "f547bcb38e071694ef1ddb25d9d40c86b4ab88cd0b16ab9fd52f27dd52c48e39",
        "model.safetensors": "2c38690c38edbd9dfc2190f1a2dacdcfbea2a692078457fc145a6034c031840a",
        "LICENSE": "d02ed0afc408cb4ed5eb34b233096ad8c3db8b6751cd9385276a6725dbf92925"
    ]
    private static let localModelsSubpath = "DictationHelper/Models/GigaAM-v4"

    /// Verifies the pinned manifest (sizes and SHA-256) before returning a
    /// cached snapshot. The quick size-only listing remains available through
    /// `installedDirectory()` for the library UI.
    public static func prepare(
        onProgress: @escaping @Sendable (ModelProgress) -> Void,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        applicationSupport: URL? = nil,
        allowExternal: Bool = true
    ) async throws -> URL {
        // Serialize production download/verification and deletion for the
        // pinned snapshot. The second caller waits and reuses the verified cache.
        await prepareGate.acquire()
        do {
            try Task.checkCancellation()

            let installation = installation(
                homeDirectory: homeDirectory,
                environment: environment,
                applicationSupport: applicationSupport
            )

            // A complete external Hugging Face cache is used only after every
            // file passes the pinned SHA-256 manifest. A corrupt external copy
            // is left untouched; the repaired copy is built in our own folder.
            if allowExternal, let external = installation.externalDirectory,
               await verifyDirectory(external, files: files, sha256: fileHashes) {
                await prepareGate.release()
                return external
            }

            try Task.checkCancellation()
            guard let support = applicationSupport ?? defaultApplicationSupport(create: true) else {
                throw GigaAMError.download("cannot locate Application Support")
            }
            let directory = support.appendingPathComponent(
                "\(localModelsSubpath)/\(revision)",
                isDirectory: true
            )
            let result = try await prepare(
                in: directory,
                files: files,
                sha256: fileHashes,
                remoteURL: remoteURL,
                onProgress: onProgress
            )
            await prepareGate.release()
            return result
        } catch {
            await prepareGate.release()
            throw error
        }
    }

    private static let prepareGate = PrepareGate()

    /// Quick, size-only lookup for the model library. Loading uses `prepare`
    /// which validates the pinned hashes before exposing weights to MLX.
    public static func installedDirectory() -> URL? {
        let installation = installation()
        return installation.localDirectory ?? installation.externalDirectory
    }

    /// Reports both possible locations separately so callers can distinguish an
    /// app-owned copy, an external Hugging Face cache, or both.
    public static func installation(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        applicationSupport: URL? = nil
    ) -> GigaAMInstallation {
        let hfHome = environment["HF_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? homeDirectory.appendingPathComponent(".cache/huggingface", isDirectory: true)
        let hub = environment["HF_HUB_CACHE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? hfHome.appendingPathComponent("hub", isDirectory: true)
        let external = hub
            .appendingPathComponent("models--vanch007--GigaAM-v4-MLX", isDirectory: true)
            .appendingPathComponent("snapshots", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)

        let support = applicationSupport ?? defaultApplicationSupport(create: false)
        let local = support?.appendingPathComponent(
            "\(localModelsSubpath)/\(revision)",
            isDirectory: true
        )

        return GigaAMInstallation(
            localDirectory: local.flatMap { isComplete($0) ? $0 : nil },
            externalDirectory: isComplete(external) ? external : nil
        )
    }

    /// Deletes only the pinned revision inside the application-owned Models
    /// folder. External Hugging Face caches, shared blobs and symlinked paths
    /// are never touched.
    @discardableResult
    public static func deleteLocalInstallation(applicationSupport: URL? = nil) async throws -> Bool {
        await prepareGate.acquire()
        do {
            let removed = try deleteLocalInstallationSync(applicationSupport: applicationSupport)
            await prepareGate.release()
            return removed
        } catch {
            await prepareGate.release()
            throw error
        }
    }

    /// Synchronous core used by tests and the async gate above.
    @discardableResult
    public static func deleteLocalInstallationSync(applicationSupport: URL? = nil) throws -> Bool {
        guard let support = applicationSupport ?? defaultApplicationSupport(create: false) else {
            return false
        }
        let manager = FileManager.default
        let resolvedSupport = support.resolvingSymlinksInPath().standardizedFileURL
        let components = ["DictationHelper", "Models", "GigaAM-v4", revision]
        var current = resolvedSupport
        for (index, component) in components.enumerated() {
            current.appendPathComponent(component, isDirectory: true)
            guard manager.fileExists(atPath: current.path) else { return false }
            let attributes = try manager.attributesOfItem(atPath: current.path)
            if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                throw GigaAMModelStoreError.unsafeInstallationPath
            }
            if index < components.count - 1 {
                guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                    throw GigaAMModelStoreError.unsafeInstallationPath
                }
            }
        }
        let target = current
        let expected = resolvedSupport
            .appendingPathComponent("\(localModelsSubpath)/\(revision)", isDirectory: true)
            .standardizedFileURL
        guard target.standardizedFileURL.path == expected.path else {
            throw GigaAMModelStoreError.unsafeInstallationPath
        }
        let attributes = try manager.attributesOfItem(atPath: target.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw GigaAMModelStoreError.unsafeInstallationPath
        }
        let resolvedTarget = target.resolvingSymlinksInPath().standardizedFileURL
        let resolvedRoot = resolvedSupport
            .appendingPathComponent(localModelsSubpath, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard resolvedTarget.path.hasPrefix(resolvedRoot.path + "/") else {
            throw GigaAMModelStoreError.unsafeInstallationPath
        }
        try manager.removeItem(at: target)
        return true
    }

    private static func defaultApplicationSupport(create: Bool) -> URL? {
        try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: create
        )
    }

    // MARK: - Manifest verification

    private struct FileStamp: Equatable, Sendable {
        let inode: UInt64
        let size: Int64
        let modified: TimeInterval
        let path: String
    }

    private struct DirectorySnapshot: Equatable, Sendable {
        let entries: [String]
        let files: [String: FileStamp]
    }

    private actor VerificationCache {
        private var snapshots: [String: DirectorySnapshot] = [:]

        func isVerified(_ snapshot: DirectorySnapshot, for key: String) -> Bool {
            snapshots[key] == snapshot
        }

        func store(_ snapshot: DirectorySnapshot, for key: String) {
            snapshots[key] = snapshot
        }
    }

    private static let verificationCache = VerificationCache()

    private static func manifestSignature(
        files: [(name: String, size: Int64)],
        sha256: [String: String]
    ) -> String {
        files.map { "\($0.name):\($0.size):\(sha256[$0.name] ?? "-")" }
            .sorted()
            .joined(separator: "|")
    }

    private static func verificationKey(
        directory: URL,
        files: [(name: String, size: Int64)],
        sha256: [String: String]
    ) -> String {
        "\(revision)|\(manifestSignature(files: files, sha256: sha256))|\(directory.standardizedFileURL.path)"
    }

    private static func stamp(of url: URL) -> FileStamp? {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: resolved.path),
              let type = attributes[.type] as? FileAttributeType,
              type == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value else {
            return nil
        }
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        return FileStamp(inode: inode, size: size, modified: modified, path: resolved.path)
    }

    private static func snapshot(
        of directory: URL,
        files: [(name: String, size: Int64)]
    ) -> DirectorySnapshot? {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(atPath: directory.path) else {
            return nil
        }
        var stamps: [String: FileStamp] = [:]
        for file in files {
            let url = directory.appendingPathComponent(file.name)
            guard let stamp = stamp(of: url), stamp.size == file.size else {
                return nil
            }
            stamps[file.name] = stamp
        }
        return DirectorySnapshot(entries: entries.sorted(), files: stamps)
    }

    /// Hashes the pinned files off the main actor, checks that the directory
    /// snapshot did not change during the pass, and caches successful results
    /// by revision, manifest, inode, size and modification time.
    static func verifyDirectory(
        _ directory: URL,
        files: [(name: String, size: Int64)],
        sha256: [String: String]
    ) async -> Bool {
        guard let before = snapshot(of: directory, files: files) else { return false }
        let key = verificationKey(directory: directory, files: files, sha256: sha256)
        if await verificationCache.isVerified(before, for: key) {
            return true
        }

        do {
            for file in files {
                try Task.checkCancellation()
                let url = directory.appendingPathComponent(file.name)
                if let expected = sha256[file.name] {
                    guard try sha256Hex(of: url) == expected else { return false }
                }
            }
        } catch {
            return false
        }

        guard let after = snapshot(of: directory, files: files), after == before else {
            return false
        }
        await verificationCache.store(after, for: key)
        return true
    }

    /// The production entry point fixes the repository, manifest, and cache paths.
    /// Tests exercise the same preparation code against loopback HTTP and a fresh
    /// temporary directory, without touching the user's installed models.
    static func prepare(
        in directory: URL,
        files: [(name: String, size: Int64)],
        sha256: [String: String] = [:],
        remoteURL: @Sendable (String) -> URL,
        onProgress: @escaping @Sendable (ModelProgress) -> Void
    ) async throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        if sha256.isEmpty {
            // Legacy/test caches without a pinned manifest can only be checked
            // by size. Production always supplies the pinned SHA-256 map.
            if isComplete(directory, files: files) { return directory }
        } else if await verifyDirectory(directory, files: files, sha256: sha256) {
            return directory
        }

        let total = files.reduce(Int64(0)) { $0 + $1.size }
        var completed: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let destination = directory.appendingPathComponent(file.name)
            let expectedHash = sha256[file.name]

            let existingIsValid: Bool
            if fileSize(destination) == file.size {
                if let expectedHash {
                    existingIsValid = (try? sha256Hex(of: destination)) == expectedHash
                } else {
                    existingIsValid = true
                }
            } else {
                existingIsValid = false
            }

            if !existingIsValid {
                let base = completed
                let (temporary, response) = try await ModelDownload.download(from: remoteURL(file.name)) { bytes in
                    onProgress(ModelProgress(downloadedBytes: base + bytes, totalBytes: total))
                }
                defer { try? manager.removeItem(at: temporary) }
                try Task.checkCancellation()
                try validate(response, file: file.name)
                if fileSize(temporary) != file.size {
                    throw GigaAMError.download("incomplete \(file.name)")
                }
                if let expectedHash, try sha256Hex(of: temporary) != expectedHash {
                    throw GigaAMError.download("checksum \(file.name)")
                }
                // A failed download never becomes a valid cache entry.
                if manager.fileExists(atPath: destination.path) {
                    _ = try manager.replaceItemAt(destination, withItemAt: temporary)
                } else {
                    try manager.moveItem(at: temporary, to: destination)
                }
            }
            completed += file.size
            onProgress(ModelProgress(downloadedBytes: completed, totalBytes: total))
        }
        if sha256.count == files.count,
           let final = snapshot(of: directory, files: files) {
            await verificationCache.store(
                final,
                for: verificationKey(directory: directory, files: files, sha256: sha256)
            )
        }
        return directory
    }

    private static func remoteURL(_ file: String) -> URL {
        URL(string: "https://huggingface.co/\(repositoryID)/resolve/\(revision)/\(file)")!
    }

    private static func validate(_ response: URLResponse, file: String) throws {
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw GigaAMError.download("HTTP error fetching \(file)")
        }
    }

    private static func fileSize(_ url: URL) -> Int64? {
        // Hugging Face snapshots are symlinks into the blob cache. Inspect the
        // target, not the length of the link, or offline reuse would always fail.
        let path = url.resolvingSymlinksInPath().path
        return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
    }

    private static func sha256Hex(of url: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw GigaAMError.download("cannot read \(url.lastPathComponent)")
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func isComplete(
        _ directory: URL, files: [(name: String, size: Int64)] = GigaAMModelStore.files
    ) -> Bool {
        files.allSatisfy { fileSize(directory.appendingPathComponent($0.name)) == $0.size }
    }
}

/// A tiny async mutex. Unlike a semaphore it suspends waiters without blocking
/// a thread, which matters because callers await it from Swift concurrency tasks.
private actor PrepareGate {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !locked {
            locked = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            locked = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
