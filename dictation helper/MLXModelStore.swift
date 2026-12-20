//
//  MLXModelStore.swift
//  dictation helper
//

import CryptoKit
import Foundation

/// A single file entry from the Hugging Face repository tree.
nonisolated struct HFManifestFile: Sendable, Hashable {
    let path: String
    let size: Int64
    /// SHA-256 of the file content (LFS oid), when the repository stores it as LFS.
    let sha256: String?
}

nonisolated struct HFManifest: Sendable {
    let revision: String
    let files: [HFManifestFile]

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

nonisolated struct MLXModelDownloadProgress: Sendable {
    let completedBytes: Int64
    let totalBytes: Int64
    let currentFile: String

    var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(completedBytes) / Double(totalBytes)))
    }
}

/// A downloaded model, persisted so the library survives relaunches.
nonisolated struct InstalledMLXModel: Codable, Identifiable, Sendable, Hashable {
    let descriptor: MLXModelDescriptor
    let installedRevision: String
    let installedBytes: Int64
    let installedAt: Date

    var id: String { descriptor.id }
}

/// The result of validating a Hugging Face repository before downloading it.
nonisolated struct MLXModelInspection: Sendable {
    let descriptor: MLXModelDescriptor
    let manifest: HFManifest
}

nonisolated enum MLXModelStoreError: LocalizedError {
    case invalidRepository
    case invalidResponse
    case httpError(Int)
    case missingConfig
    case unsupportedArchitecture(String?)
    case transformersLayout
    case unsafePath(String)
    case configTooLarge(Int64)
    case directoryCollision(String)
    case incompleteFile(String)
    case checksumMismatch(String)
    case notInstalled
    case metalUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidRepository:
            return "Enter a repository as owner/repo."
        case .invalidResponse:
            return "The Hugging Face server returned an unreadable response."
        case .httpError(let code):
            return "Hugging Face returned HTTP \(code)."
        case .missingConfig:
            return "The repository has no config.json, so it is not a model."
        case .unsupportedArchitecture(let type):
            return type.map { "This model architecture (\($0)) is not supported." }
                ?? "This model architecture is not supported."
        case .transformersLayout:
            return "This repository uses the PyTorch/transformers layout and can't run on the on-device MLX engine. Use an MLX conversion of this model instead (for example a repository tagged mlx-audio)."
        case .unsafePath(let path):
            return "The repository contains an unsafe file path: \(path)."
        case .configTooLarge(let bytes):
            return "The repository's config.json is too large (\(bytes) bytes)."
        case .directoryCollision(let repositoryID):
            return "This repository would share a cache directory with \(repositoryID). Choose a different repository."
        case .incompleteFile(let name):
            return "The downloaded file \(name) is incomplete."
        case .checksumMismatch(let name):
            return "The downloaded file \(name) failed its checksum."
        case .notInstalled:
            return "The model is not installed."
        case .metalUnavailable:
            return "Metal is not available on this Mac, so local MLX models can't run. Apple Speech can still be used."
        }
    }
}

/// Downloads, validates and tracks MLX ASR models.
///
/// Files are placed exactly where `mlx-audio-swift` expects them:
/// `<cacheRoot>/mlx-audio/<owner>_<repo>`. The app then loads models with
/// `HubCache(cacheDirectory: cacheRoot)` and never hits the network again.
nonisolated enum MLXModelStore {
    /// The root passed to `HubCache`, so mlx-audio-swift finds our files.
    static var cacheRoot: URL {
        applicationSupportRoot
            .appendingPathComponent("DictationHelper/Models/MLXAudioCache", isDirectory: true)
    }

    static var registryURL: URL {
        applicationSupportRoot
            .appendingPathComponent("DictationHelper/Models/MLXModels.json")
    }

    static var applicationSupportRoot: URL {
        (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    static func modelDirectory(repositoryID: String) -> URL {
        let folder = repositoryID.replacingOccurrences(of: "/", with: "_")
        return cacheRoot
            .appendingPathComponent("mlx-audio", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
    }

    /// The MLX cache layout (`owner/repo` -> `owner_repo`) is not injective and
    /// is fixed by the third-party loader. Refuse a download whose directory
    /// already belongs to another model, so a crafted repository cannot
    /// overwrite (poison) an installed model's files.
    private static func ensureDirectoryIsNotShared(repositoryID: String, directory: URL) throws {
        let target = directory.lastPathComponent
        var descriptors = MLXModelCatalog.curatedModels
        descriptors += installedModels().map(\.descriptor)
        let conflict = descriptors.first { descriptor in
            guard let other = descriptor.repositoryID,
                  other.caseInsensitiveCompare(repositoryID) != .orderedSame else {
                return false
            }
            return folderNamesMatch(
                modelDirectory(repositoryID: other).lastPathComponent,
                target,
                directory: directory
            )
        }
        if let conflict, let other = conflict.repositoryID {
            throw MLXModelStoreError.directoryCollision(other)
        }
    }

    /// APFS is case-insensitive by default, so `Owner/Repo` and `owner/repo`
    /// resolve to the same directory even though the strings differ.
    private static func folderNamesMatch(_ lhs: String, _ rhs: String, directory: URL) -> Bool {
        let caseSensitive = (try? directory.deletingLastPathComponent().resourceValues(
            forKeys: [.volumeSupportsCaseSensitiveNamesKey]
        ).volumeSupportsCaseSensitiveNames) ?? false
        return lhs.compare(rhs, options: caseSensitive ? [] : [.caseInsensitive]) == .orderedSame
    }

    // MARK: - In-flight directory claims

    private static let directoryClaimLock = NSLock()
    private static var directoryClaims: [String: (repositoryID: String, count: Int)] = [:]

    /// Reserves a model directory for the duration of a download so two
    /// colliding repositories cannot write it concurrently.
    private static func claimDirectory(_ key: String, repositoryID: String) throws {
        directoryClaimLock.lock()
        defer { directoryClaimLock.unlock() }
        if var claim = directoryClaims[key] {
            guard claim.repositoryID.caseInsensitiveCompare(repositoryID) == .orderedSame else {
                throw MLXModelStoreError.directoryCollision(claim.repositoryID)
            }
            claim.count += 1
            directoryClaims[key] = claim
            return
        }
        directoryClaims[key] = (repositoryID, 1)
    }

    private static func releaseDirectoryClaim(_ key: String, repositoryID: String) {
        directoryClaimLock.lock()
        defer { directoryClaimLock.unlock() }
        guard var claim = directoryClaims[key],
              claim.repositoryID.caseInsensitiveCompare(repositoryID) == .orderedSame else {
            return
        }
        claim.count -= 1
        if claim.count <= 0 {
            directoryClaims[key] = nil
        } else {
            directoryClaims[key] = claim
        }
    }

    static func isInstalled(_ descriptor: MLXModelDescriptor) -> Bool {
        guard descriptor.isMLX, let repositoryID = descriptor.repositoryID else { return false }
        return installedModels().contains { $0.descriptor.id == descriptor.id }
            || directoryLooksComplete(modelDirectory(repositoryID: repositoryID))
    }

    // MARK: - Installed registry

    /// Serializes read-modify-write access to `MLXModels.json`. Downloads finish
    /// their `register` call off the main actor while the library refreshes or
    /// deletes from `@MainActor`, so the file must not be rewritten concurrently.
    private static let registryLock = NSLock()

    static func installedModels() -> [InstalledMLXModel] {
        registryLock.lock()
        defer { registryLock.unlock() }
        return installedModelsLocked()
    }

    private static func installedModelsLocked() -> [InstalledMLXModel] {
        guard let data = try? Data(contentsOf: registryURL),
              let models = try? decoder.decode([InstalledMLXModel].self, from: data) else {
            return []
        }

        let existing = models.filter { model in
            guard let repositoryID = model.descriptor.repositoryID else { return false }
            return directoryLooksComplete(modelDirectory(repositoryID: repositoryID))
        }
        if existing.count != models.count {
            try? saveLocked(existing)
        }
        return existing.sorted { $0.installedAt > $1.installedAt }
    }

    static func installedBytes() -> Int64 {
        installedModels().reduce(0) { $0 + $1.installedBytes }
    }

    static func register(_ model: InstalledMLXModel) throws {
        registryLock.lock()
        defer { registryLock.unlock() }
        var models = installedModelsLocked().filter { $0.descriptor.id != model.descriptor.id }
        models.append(model)
        try saveLocked(models)
    }

    static func delete(_ descriptor: MLXModelDescriptor) throws {
        guard let repositoryID = descriptor.repositoryID else { throw MLXModelStoreError.notInstalled }
        let directory = modelDirectory(repositoryID: repositoryID)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }

        registryLock.lock()
        defer { registryLock.unlock() }
        var models = installedModelsLocked().filter { $0.descriptor.id != descriptor.id }
        if let curated = MLXModelCatalog.curated(id: descriptor.id) {
            models.removeAll { $0.descriptor.id == curated.id }
        }
        try saveLocked(models)
    }

    // MARK: - Hugging Face inspection

    /// Resolves the repository revision, reads its file manifest and detects the
    /// architecture from `config.json`. Nothing but `config.json` and the tree
    /// listing are downloaded here.
    static func inspect(repositoryID: String) async throws -> MLXModelInspection {
        let info = try await modelInfo(repositoryID: repositoryID, revision: "main")
        let revision = info.sha
        let files = try await manifestFiles(repositoryID: repositoryID, revision: revision)

        guard let configFile = files.first(where: { $0.path == "config.json" }) else {
            throw MLXModelStoreError.missingConfig
        }
        // `config.json` is loaded into memory; refuse an absurd manifest entry
        // instead of risking an out-of-memory crash from an untrusted repo.
        let maxConfigBytes: Int64 = 2 * 1024 * 1024
        guard configFile.size <= maxConfigBytes else {
            throw MLXModelStoreError.configTooLarge(configFile.size)
        }

        let configJSON = try await fetchData(
            from: resolveURL(repositoryID: repositoryID, revision: revision, path: "config.json")
        )
        let modelType = Self.modelType(from: configJSON)
        let family = MLXModelCatalog.family(modelType: modelType, repositoryID: repositoryID)

        // GigaAM custom repositories are not supported: the app pins a single
        // vetted GigaAM snapshot, and other "gigaam" repos would silently load
        // different weights. Curated GigaAM is downloaded from its own store.
        guard family != .unsupported, family != .gigaAM else {
            throw MLXModelStoreError.unsupportedArchitecture(modelType)
        }

        // Fine-tuned Qwen3-ASR repositories are often published in the original
        // PyTorch/transformers layout, which the MLX runtime cannot load. Fetching
        // the safetensors header is cheap and saves a multi-gigabyte download that
        // would only fail at load time.
        if family == .qwen3ASR,
           await usesTransformersLayout(repositoryID: repositoryID, revision: revision, files: files) {
            throw MLXModelStoreError.transformersLayout
        }

        let manifest = HFManifest(revision: revision, files: files)
        let displayName = repositoryID.split(separator: "/").last.map(String.init) ?? repositoryID
        let descriptor = MLXModelDescriptor(
            id: MLXModelCatalog.customID(repositoryID: repositoryID),
            repositoryID: repositoryID,
            revision: revision,
            displayName: displayName,
            family: family,
            approximateBytes: manifest.totalBytes,
            supportedLanguages: [],
            license: "",
            isCurated: false
        )
        return MLXModelInspection(descriptor: descriptor, manifest: manifest)
    }

    // MARK: - Download

    @discardableResult
    static func download(
        descriptor: MLXModelDescriptor,
        onProgress: @escaping @Sendable (MLXModelDownloadProgress) -> Void
    ) async throws -> InstalledMLXModel {
        guard let repositoryID = descriptor.repositoryID,
              let revision = descriptor.revision else {
            throw MLXModelStoreError.invalidRepository
        }

        let manifest = HFManifest(
            revision: revision,
            files: try await manifestFiles(repositoryID: repositoryID, revision: revision)
        )
        guard let configFile = manifest.files.first(where: { $0.path == "config.json" }) else {
            throw MLXModelStoreError.missingConfig
        }
        let maxConfigBytes: Int64 = 2 * 1024 * 1024
        guard configFile.size <= maxConfigBytes else {
            throw MLXModelStoreError.configTooLarge(configFile.size)
        }

        let directory = modelDirectory(repositoryID: repositoryID)
        let claimKey = directory.lastPathComponent.lowercased()
        try claimDirectory(claimKey, repositoryID: repositoryID)
        defer { releaseDirectoryClaim(claimKey, repositoryID: repositoryID) }
        try ensureDirectoryIsNotShared(repositoryID: repositoryID, directory: directory)
        // Validate the whole manifest before writing anything, so a malicious
        // entry cannot leave a partially downloaded model directory behind.
        let destinations = try manifest.files.map {
            try safeDestination(in: directory, relativePath: $0.path)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let total = manifest.totalBytes
        var completed: Int64 = 0
        // Reusing files without re-hashing is safe only when the registry already
        // recorded this exact pinned revision.
        let installedRevision = installedModels()
            .first { $0.descriptor.id == descriptor.id }?
            .installedRevision
        let trustsExistingFiles = installedRevision == revision

        for (file, destination) in zip(manifest.files, destinations) {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            if fileSize(destination) == file.size,
               existingFileIsValid(destination, file: file, trustedRevision: trustsExistingFiles) {
                completed += file.size
                onProgress(MLXModelDownloadProgress(
                    completedBytes: completed,
                    totalBytes: total,
                    currentFile: file.path
                ))
                continue
            }

            let base = completed
            let url = resolveURL(repositoryID: repositoryID, revision: revision, path: file.path)
            let (temporary, response) = try await MLXModelDownloader.download(from: url) { bytes in
                onProgress(MLXModelDownloadProgress(
                    completedBytes: base + min(bytes, file.size),
                    totalBytes: total,
                    currentFile: file.path
                ))
            }
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Task.checkCancellation()
            try validate(response, file: file.path)

            guard fileSize(temporary) == file.size else {
                throw MLXModelStoreError.incompleteFile(file.path)
            }
            if let expected = file.sha256, try sha256Hex(of: temporary) != expected {
                throw MLXModelStoreError.checksumMismatch(file.path)
            }

            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }

            completed += file.size
            onProgress(MLXModelDownloadProgress(
                completedBytes: completed,
                totalBytes: total,
                currentFile: file.path
            ))
        }

        let installed = InstalledMLXModel(
            descriptor: descriptor,
            installedRevision: revision,
            installedBytes: total,
            installedAt: Date()
        )
        try register(installed)
        return installed
    }

    // MARK: - Manifest

    static func fetchManifest(repositoryID: String, revision: String?) async throws -> HFManifest {
        let resolvedRevision: String
        if let revision {
            resolvedRevision = revision
        } else {
            resolvedRevision = try await modelInfo(repositoryID: repositoryID, revision: "main").sha
        }
        return HFManifest(
            revision: resolvedRevision,
            files: try await manifestFiles(repositoryID: repositoryID, revision: resolvedRevision)
        )
    }

    private struct ModelInfo: Decodable {
        let sha: String
    }

    private static func modelInfo(repositoryID: String, revision: String) async throws -> ModelInfo {
        var request = URLRequest(url: URL(string: "https://huggingface.co/api/models/\(repositoryID)/revision/\(revision)")!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, file: "model info")
        return try decoder.decode(ModelInfo.self, from: data)
    }

    private struct TreeEntry: Decodable {
        struct LFS: Decodable {
            let oid: String?
        }
        let type: String
        let path: String
        let size: Int64?
        let lfs: LFS?
    }

    private static func manifestFiles(repositoryID: String, revision: String) async throws -> [HFManifestFile] {
        let url = URL(string: "https://huggingface.co/api/models/\(repositoryID)/tree/\(revision)?recursive=1&expand=true")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, file: "tree")
        let entries = try decoder.decode([TreeEntry].self, from: data)

        return entries.compactMap { entry -> HFManifestFile? in
            guard entry.type == "file", isModelFile(entry.path) else { return nil }
            let size = entry.size ?? 0
            guard size > 0 else { return nil }
            return HFManifestFile(path: entry.path, size: size, sha256: entry.lfs?.oid)
        }
    }

    /// Only the files an ASR model needs. PyTorch, README and image assets are
    /// skipped even when the repository mixes formats.
    private static func isModelFile(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard !name.hasPrefix("."), !name.lowercased().hasSuffix(".md") else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        let allowed: Set<String> = [
            "json", "safetensors", "txt", "model", "vocab", "wav", "spm"
        ]
        return allowed.contains(ext)
    }

    /// Resolves a manifest path inside `directory`, rejecting absolute paths,
    /// `..`/`.` segments, hidden segments and anything that escapes the model
    /// directory. Hugging Face paths are untrusted input.
    /// Internal so tests can exercise the path-traversal guard directly.
    static func safeDestination(in directory: URL, relativePath: String) throws -> URL {
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty,
              !relativePath.hasPrefix("/"),
              components.allSatisfy({
                  !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".")
              }) else {
            throw MLXModelStoreError.unsafePath(relativePath)
        }

        let base = directory.standardizedFileURL
        let target = base.appendingPathComponent(relativePath).standardizedFileURL
        guard target.path.hasPrefix(base.path + "/") else {
            throw MLXModelStoreError.unsafePath(relativePath)
        }
        return target
    }

    private static func modelType(from configData: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: configData) as? [String: Any] else {
            return nil
        }
        if let type = object["model_type"] as? String { return type }
        if let type = object["architecture"] as? String { return type }
        if let types = object["architectures"] as? [String], let first = types.first { return first }
        return nil
    }

    /// Reads only the safetensors header (a HTTP range request) and checks whether
    /// the weights use the transformers layout (`model.audio_tower.*`,
    /// `model.language_model.*`, `model.multi_modal_projector.*`) instead of the
    /// flat layout produced by MLX conversions. Fails open: any network or parse
    /// problem returns `false` so a transient error never blocks a valid repo.
    private static func usesTransformersLayout(
        repositoryID: String,
        revision: String,
        files: [HFManifestFile]
    ) async -> Bool {
        guard files.contains(where: { $0.path == "model.safetensors" }) else { return false }

        let maxHeaderBytes = 4 * 1024 * 1024
        let url = resolveURL(repositoryID: repositoryID, revision: revision, path: "model.safetensors")
        var request = URLRequest(url: url)
        request.setValue("bytes=0-\(maxHeaderBytes - 1)", forHTTPHeaderField: "Range")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 206,
              data.count >= 8 else { return false }

        let headerLength = data.prefix(8).enumerated().reduce(UInt64(0)) {
            $0 | UInt64($1.element) << (8 * UInt64($1.offset))
        }
        guard headerLength > 0,
              headerLength <= UInt64(maxHeaderBytes),
              8 + Int(headerLength) <= data.count else { return false }

        let headerData = data.subdata(in: 8..<(8 + Int(headerLength)))
        guard let object = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any] else {
            return false
        }
        return object.keys.contains { key in
            key.hasPrefix("model.audio_tower")
                || key.hasPrefix("model.language_model")
                || key.hasPrefix("model.multi_modal_projector")
        }
    }

    // MARK: - Helpers

    private static func resolveURL(repositoryID: String, revision: String, path: String) -> URL {
        let encodedPath = path
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "https://huggingface.co/\(repositoryID)/resolve/\(revision)/\(encodedPath)")!
    }

    private static func fetchData(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        try validate(response, file: url.lastPathComponent)
        return data
    }

    private static func validate(_ response: URLResponse, file: String) throws {
        guard let response = response as? HTTPURLResponse else {
            throw MLXModelStoreError.invalidResponse
        }
        guard (200..<300).contains(response.statusCode) else {
            throw MLXModelStoreError.httpError(response.statusCode)
        }
    }

    private static func fileSize(_ url: URL) -> Int64? {
        let path = url.resolvingSymlinksInPath().path
        return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
    }

    private static func directoryLooksComplete(_ directory: URL) -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.appendingPathComponent("config.json").path) else {
            return false
        }
        guard let files = try? manager.contentsOfDirectory(atPath: directory.path) else { return false }
        return files.contains { $0.hasSuffix(".safetensors") }
    }

    /// Existing files are trusted only when the registry records the same pinned
    /// revision. Otherwise an LFS SHA-256 must match; files without a hash are
    /// re-downloaded because size alone cannot detect changed content.
    private static func existingFileIsValid(
        _ url: URL,
        file: HFManifestFile,
        trustedRevision: Bool
    ) -> Bool {
        if trustedRevision { return true }
        guard let expected = file.sha256 else { return false }
        return (try? sha256Hex(of: url)) == expected
    }

    private static func sha256Hex(of url: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw MLXModelStoreError.incompleteFile(url.lastPathComponent)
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

    /// Callers must hold `registryLock`.
    private static func saveLocked(_ models: [InstalledMLXModel]) throws {
        let url = registryURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try encoder.encode(models)
        try data.write(to: url, options: .atomic)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

/// A delegate-driven downloader, mirroring the proven GigaAM implementation:
/// URLSession's async convenience method suppresses progress callbacks.
nonisolated final class MLXModelDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let publish: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false
    private var finished = false

    private init(publish: @escaping @Sendable (Int64) -> Void) {
        self.publish = publish
    }

    static func download(
        from url: URL, onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws -> (URL, URLResponse) {
        let download = MLXModelDownloader(publish: onProgress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.start(url: url, continuation: continuation)
            }
        } onCancel: {
            download.cancel()
        }
    }

    private func start(url: URL, continuation: CheckedContinuation<(URL, URLResponse), Error>) {
        lock.lock()
        guard !cancelled else {
            finished = true
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: url)
        self.session = session
        self.task = task
        lock.unlock()
        task.resume()
    }

    private func cancel() {
        lock.lock()
        if !finished { cancelled = true }
        let task = task
        lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<(URL, URLResponse), Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            if case .success(let (url, _)) = result { try? FileManager.default.removeItem(at: url) }
            return
        }
        finished = true
        let cancelled = cancelled
        let continuation = continuation
        let session = session
        self.continuation = nil
        self.session = nil
        self.task = nil
        lock.unlock()

        session?.finishTasksAndInvalidate()
        if cancelled {
            if case .success(let (url, _)) = result { try? FileManager.default.removeItem(at: url) }
            continuation?.resume(throwing: CancellationError())
        } else {
            continuation?.resume(with: result)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let shouldPublish = lock.withLock { !cancelled && !finished }
        if shouldPublish { publish(totalBytesWritten) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let response = downloadTask.response else {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        do {
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("dictation-mlx-\(UUID().uuidString).download")
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success((destination, response)))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
