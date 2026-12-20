//
//  MLXModelLibrary.swift
//  dictation helper
//

import Combine
import Foundation
import GigaAMNative

/// Owns the installed-model list and active downloads. Views observe it
/// directly; `DictationModel` mirrors the installed list for selection logic.
@MainActor
final class MLXModelLibrary: ObservableObject {
    enum DownloadState {
        case downloading(MLXModelDownloadProgress)
        case failed(Error)

        var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }
    }

    @Published private(set) var installed: [InstalledMLXModel] = []
    @Published private(set) var downloads: [String: DownloadState] = [:]
    /// Descriptors for every tracked download, including custom repositories that
    /// are not part of the curated list. Needed so the library can show progress
    /// for a model that is not curated and not installed yet.
    @Published private(set) var pendingDownloads: [String: MLXModelDescriptor] = [:]
    @Published private(set) var gigaAMInstallation: GigaAMInstallation?
    @Published private(set) var busyModelIDs: Set<String> = []
    @Published private(set) var lastOperationError: Error?

    enum GigaAMOrigin: Equatable {
        case local
        case external
        case both
    }

    private var tasks: [String: Task<Void, Never>] = [:]
    private var removalTasks: [String: Task<Void, Never>] = [:]
    /// Monotonic per-model attempt counter, used to ignore results from a
    /// cancelled download that finishes after a retry has already started.
    private var downloadGenerations: [String: Int] = [:]

    private let defaults: UserDefaults
    private let scansGigaAM: Bool
    private let gigaAMInstallationProvider: () -> GigaAMInstallation
    private let deleteGigaAMLocal: () async throws -> Bool

    static let gigaAMExternalDisconnectedKey = "gigaAMExternalDisconnected"

    init(
        defaults: UserDefaults = .standard,
        gigaAMInstallation: @escaping () -> GigaAMInstallation = { GigaAMModelStore.installation() },
        deleteGigaAMLocal: @escaping () async throws -> Bool = {
            try await GigaAMModelStore.deleteLocalInstallation()
        }
    ) {
        self.defaults = defaults
        self.scansGigaAM = true
        self.gigaAMInstallationProvider = gigaAMInstallation
        self.deleteGigaAMLocal = deleteGigaAMLocal
        refresh()
    }

    /// Test seam: uses the provided installed models without scanning the
    /// real model directory. Production always uses `init()`.
    init(installedOverride: [InstalledMLXModel]) {
        self.defaults = .standard
        self.scansGigaAM = false
        self.gigaAMInstallationProvider = {
            GigaAMInstallation(localDirectory: nil, externalDirectory: nil)
        }
        self.deleteGigaAMLocal = { false }
        installed = installedOverride.sorted(by: Self.installOrder)
    }

    // MARK: - GigaAM provenance

    var isGigaAMExternalDisconnected: Bool {
        scansGigaAM && defaults.bool(forKey: Self.gigaAMExternalDisconnectedKey)
    }

    /// The effective origin of the installed GigaAM entry (after applying the
    /// persisted external disconnect preference).
    var gigaAMOrigin: GigaAMOrigin? {
        guard scansGigaAM, let installation = gigaAMInstallation else { return nil }
        let hasLocal = installation.localDirectory != nil
        let hasExternal = installation.externalDirectory != nil && !isGigaAMExternalDisconnected
        switch (hasLocal, hasExternal) {
        case (true, true): return .both
        case (true, false): return .local
        case (false, true): return .external
        case (false, false): return nil
        }
    }

    /// True when both an app-owned copy and an external cache are present,
    /// regardless of the external disconnect preference. The delete
    /// confirmation uses this to explain that only the local copy is removed.
    var hasBothGigaAMCopies: Bool {
        guard scansGigaAM, let installation = gigaAMInstallation else { return false }
        return installation.localDirectory != nil && installation.externalDirectory != nil
    }

    var canReconnectGigaAM: Bool {
        guard scansGigaAM, let installation = gigaAMInstallation else { return false }
        return installation.externalDirectory != nil
            && isGigaAMExternalDisconnected
            && installation.localDirectory == nil
    }

    func disconnectGigaAMExternal() {
        guard scansGigaAM else { return }
        defaults.set(true, forKey: Self.gigaAMExternalDisconnectedKey)
        refresh()
    }

    func reconnectGigaAMExternal() {
        guard scansGigaAM else { return }
        defaults.set(false, forKey: Self.gigaAMExternalDisconnectedKey)
        refresh()
    }

    func clearLastOperationError() {
        lastOperationError = nil
    }

    var installedDescriptors: [MLXModelDescriptor] {
        installed.map(\.descriptor)
    }

    /// Curated repositories that are not downloaded yet.
    var recommended: [MLXModelDescriptor] {
        MLXModelCatalog.recommended.filter { !isInstalled($0) }
    }

    /// Custom repositories with a download in progress or a pending failure.
    var activeCustomDownloads: [MLXModelDescriptor] {
        pendingDownloads.values
            .filter { MLXModelCatalog.curated(id: $0.id) == nil && !isInstalled($0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    func isInstalled(_ descriptor: MLXModelDescriptor) -> Bool {
        installed.contains { $0.descriptor.id == descriptor.id }
    }

    /// Resolves any stored selection to a descriptor. Curated models are always
    /// known; downloaded custom models come from the registry.
    func descriptor(for id: String) -> MLXModelDescriptor {
        if id == MLXModelCatalog.appleID { return .apple }
        if let curated = MLXModelCatalog.curated(id: id) { return curated }
        if let model = installed.first(where: { $0.descriptor.id == id }) {
            return model.descriptor
        }
        return .apple
    }

    func installedSize(for descriptor: MLXModelDescriptor) -> Int64? {
        installed.first { $0.descriptor.id == descriptor.id }?.installedBytes
    }

    func refresh() {
        var models = MLXModelStore.installedModels()
        if scansGigaAM {
            let installation = gigaAMInstallationProvider()
            gigaAMInstallation = installation
            let externalEnabled = installation.externalDirectory != nil
                && !defaults.bool(forKey: Self.gigaAMExternalDisconnectedKey)
            let effective = installation.localDirectory
                ?? (externalEnabled ? installation.externalDirectory : nil)
            if let directory = effective,
               !models.contains(where: { $0.descriptor.id == MLXModelCatalog.gigaAMID }) {
                models.append(InstalledMLXModel(
                    descriptor: .gigaAM,
                    installedRevision: GigaAMModelStore.revision,
                    installedBytes: Self.directorySize(directory),
                    installedAt: .distantPast
                ))
            }
        }
        installed = models.sorted(by: Self.installOrder)
    }

    // MARK: - Downloads

    func download(_ descriptor: MLXModelDescriptor) {
        guard descriptor.isMLX, descriptor.repositoryID != nil else { return }
        guard downloads[descriptor.id]?.isDownloading != true else { return }

        // A cancelled task can finish after the user starts a retry (up to a
        // whole GigaAM download later, while it waits on the prepare gate).
        // Tag each attempt so stale completions/progress cannot clear or
        // overwrite the newer download's state.
        let generation = (downloadGenerations[descriptor.id] ?? 0) + 1
        downloadGenerations[descriptor.id] = generation

        downloads[descriptor.id] = .downloading(MLXModelDownloadProgress(
            completedBytes: 0,
            totalBytes: descriptor.approximateBytes ?? 0,
            currentFile: ""
        ))
        pendingDownloads[descriptor.id] = descriptor

        // If a previous attempt for this model is still winding down (a cancelled
        // task can be inside a file move or waiting on the GigaAM gate), let it
        // finish before touching the same directory again.
        let allowExternal = !isGigaAMExternalDisconnected
        let previous = tasks[descriptor.id]
        let removal = removalTasks[descriptor.id]
        tasks[descriptor.id] = Task { [weak self] in
            _ = await removal?.value
            _ = await previous?.value
            let (progressStream, progressContinuation) = AsyncStream<MLXModelDownloadProgress>.makeStream(
                bufferingPolicy: .bufferingNewest(1)
            )
            let progressTask = Task { @MainActor [weak self] in
                for await progress in progressStream {
                    guard let self else { return }
                    self.publish(descriptor.id, generation: generation, progress: progress)
                }
            }
            var outcome: Result<Void, Error> = .success(())
            do {
                try Task.checkCancellation()
                if descriptor.family == .gigaAM {
                    _ = try await GigaAMModelStore.prepare(onProgress: { progress in
                        progressContinuation.yield(MLXModelDownloadProgress(
                            completedBytes: progress.downloadedBytes,
                            totalBytes: progress.totalBytes,
                            currentFile: "model.safetensors"
                        ))
                    }, allowExternal: allowExternal)
                } else {
                    _ = try await MLXModelStore.download(descriptor: descriptor) { progress in
                        progressContinuation.yield(progress)
                    }
                }
            } catch {
                outcome = .failure(error)
            }
            progressContinuation.finish()
            await progressTask.value
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch outcome {
                case .success:
                    self.finishDownload(descriptor.id, generation: generation)
                case .failure(let error) where error is CancellationError:
                    self.clearDownload(descriptor.id, generation: generation)
                case .failure(let error):
                    self.failDownload(descriptor.id, generation: generation, error: error)
                }
            }
        }
    }

    func cancelDownload(_ descriptor: MLXModelDescriptor) {
        tasks[descriptor.id]?.cancel()
        // Keep the task handle: a retry awaits it before touching the same
        // directory. Its own cleanup is generation-guarded and will not clear a
        // newer attempt.
        downloads[descriptor.id] = nil
        pendingDownloads[descriptor.id] = nil
        downloadGenerations[descriptor.id] = (downloadGenerations[descriptor.id] ?? 0) + 1
        // A download may have completed just before cancellation; refresh so an
        // installed model is not hidden until the next unrelated library action.
        refresh()
    }

    func dismissFailure(_ descriptor: MLXModelDescriptor) {
        if case .some(.failed) = downloads[descriptor.id] {
            downloads[descriptor.id] = nil
            pendingDownloads[descriptor.id] = nil
        }
    }

    /// Cancels an in-flight download, waits for it to wind down and only then
    /// removes the model. Success/error is published after the filesystem
    /// operation actually finishes; a newer download chains after the removal.
    func delete(_ descriptor: MLXModelDescriptor) async {
        guard descriptor.isMLX else { return }
        let id = descriptor.id

        tasks[id]?.cancel()
        let existingDownload = tasks[id]
        let deletionGeneration = (downloadGenerations[id] ?? 0) + 1
        downloadGenerations[id] = deletionGeneration
        downloads[id] = nil
        pendingDownloads[id] = nil
        lastOperationError = nil
        busyModelIDs.insert(id)

        let removal = Task { @MainActor [weak self] in
            _ = await existingDownload?.value
            guard let self else { return }
            do {
                if descriptor.family == .gigaAM {
                    // The store serializes deletion with GigaAM prepare/install
                    // through the same gate, so a reinstall waits for removal.
                    _ = try await self.deleteGigaAMLocal()
                } else {
                    try await Task.detached(priority: .userInitiated) {
                        try MLXModelStore.delete(descriptor)
                    }.value
                }
                if self.downloadGenerations[id] == deletionGeneration {
                    self.tasks[id] = nil
                    self.downloads[id] = nil
                    self.pendingDownloads[id] = nil
                }
            } catch {
                self.lastOperationError = error
            }
            self.removalTasks[id] = nil
            self.busyModelIDs.remove(id)
            self.refresh()
        }
        removalTasks[id] = removal
        await removal.value
    }

    private func publish(_ id: String, generation: Int, progress: MLXModelDownloadProgress) {
        guard downloadGenerations[id] == generation,
              downloads[id]?.isDownloading == true else { return }
        downloads[id] = .downloading(progress)
    }

    private func finishDownload(_ id: String, generation: Int) {
        guard downloadGenerations[id] == generation else { return }
        tasks[id] = nil
        downloads[id] = nil
        pendingDownloads[id] = nil
        refresh()
    }

    private func clearDownload(_ id: String, generation: Int) {
        guard downloadGenerations[id] == generation else { return }
        tasks[id] = nil
        downloads[id] = nil
        pendingDownloads[id] = nil
    }

    private func failDownload(_ id: String, generation: Int, error: Error) {
        guard downloadGenerations[id] == generation else { return }
        tasks[id] = nil
        downloads[id] = .failed(error)
    }

    // MARK: - Helpers

    private static func installOrder(_ lhs: InstalledMLXModel, _ rhs: InstalledMLXModel) -> Bool {
        if lhs.descriptor.id == MLXModelCatalog.gigaAMID { return true }
        if rhs.descriptor.id == MLXModelCatalog.gigaAMID { return false }
        return lhs.installedAt > rhs.installedAt
    }

    private static func directorySize(_ directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }
}
