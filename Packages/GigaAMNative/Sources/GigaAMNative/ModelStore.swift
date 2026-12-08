import Foundation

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

    public static func prepare(
        onProgress: @escaping @Sendable (ModelProgress) -> Void
    ) async throws -> URL {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        // Reuse an existing Hugging Face snapshot, including offline, without invoking Python.
        let environment = ProcessInfo.processInfo.environment
        let hfHome = environment["HF_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".cache/huggingface")
        let hub = environment["HF_HUB_CACHE"].map { URL(fileURLWithPath: $0) }
            ?? hfHome.appendingPathComponent("hub")
        let existing = hub.appendingPathComponent("models--vanch007--GigaAM-v4-MLX/snapshots/\(revision)")
        if isComplete(existing) { return existing }

        let support = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                      appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("DictationHelper/Models/GigaAM-v4/\(revision)")
        return try await prepare(in: directory, files: files, remoteURL: remoteURL, onProgress: onProgress)
    }

    /// The production entry point fixes the repository, manifest, and cache paths.
    /// Tests exercise the same preparation code against loopback HTTP and a fresh
    /// temporary directory, without touching the user's installed models.
    static func prepare(
        in directory: URL,
        files: [(name: String, size: Int64)],
        remoteURL: @Sendable (String) -> URL,
        onProgress: @escaping @Sendable (ModelProgress) -> Void
    ) async throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        if isComplete(directory, files: files) { return directory }

        let total = files.reduce(Int64(0)) { $0 + $1.size }
        var completed: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let destination = directory.appendingPathComponent(file.name)
            if fileSize(destination) != file.size {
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

    private static func isComplete(
        _ directory: URL, files: [(name: String, size: Int64)] = GigaAMModelStore.files
    ) -> Bool {
        files.allSatisfy { fileSize(directory.appendingPathComponent($0.name)) == $0.size }
    }
}
