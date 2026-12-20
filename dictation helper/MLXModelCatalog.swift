//
//  MLXModelCatalog.swift
//  dictation helper
//

import Foundation
import GigaAMNative

/// How audio is fed to an MLX model.
nonisolated enum MLXModelMode: String, Codable, Sendable {
    /// True incremental decoding: partial text appears while the user speaks.
    case streaming
    /// Batch/segmented decoding: text appears when the recording chunk ends.
    case segmented

    var isStreaming: Bool { self == .streaming }
}

/// The architecture family of an MLX model. It decides which loader is used
/// and how the apply should describe the model in the UI.
nonisolated enum MLXModelFamily: String, Codable, Sendable {
    case apple
    case gigaAM
    case parakeet
    case qwen3ASR
    /// Detected but not supported by the current build. Kept so the library can
    /// explain the limitation instead of downloading gigabytes for nothing.
    case unsupported

    var mode: MLXModelMode { self == .gigaAM ? .streaming : .segmented }
}

/// Everything the app needs to show, download and load an ASR model.
///
/// Curated models keep a pinned `revision`, so a download is reproducible and
/// never silently follows `main`. Custom Hugging Face repositories receive a
/// pinned revision once the manifest is resolved.
nonisolated struct MLXModelDescriptor: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let repositoryID: String?
    let revision: String?
    let displayName: String
    let family: MLXModelFamily
    let approximateBytes: Int64?
    /// ISO-639-1 codes the model is known to support. Empty means "unknown".
    let supportedLanguages: [String]
    let license: String
    let isCurated: Bool

    var isApple: Bool { family == .apple }
    var isMLX: Bool { family != .apple }
    var mode: MLXModelMode { family.mode }
    var isSupported: Bool { family != .unsupported }
    /// Qwen3-ASR takes an explicit language hint. Other MLX models infer the
    /// language themselves or support a single language.
    var supportsLanguageSelection: Bool { family == .qwen3ASR }
}

/// The built-in, human-curated set plus helpers for user-added repositories.
nonisolated enum MLXModelCatalog {
    static let appleID = "apple"
    static let gigaAMID = "gigaam-v4"
    static let parakeet110ID = "parakeet-110m"
    static let qwen3ID = "qwen3-asr-0.6b"

    static let apple = MLXModelDescriptor(
        id: appleID,
        repositoryID: nil,
        revision: nil,
        displayName: "Apple",
        family: .apple,
        approximateBytes: nil,
        supportedLanguages: [],
        license: "",
        isCurated: true
    )

    static let gigaAM = MLXModelDescriptor(
        id: gigaAMID,
        repositoryID: GigaAMModelStore.repositoryID,
        revision: GigaAMModelStore.revision,
        displayName: "GigaAM v4",
        family: .gigaAM,
        approximateBytes: 486_294_643,
        supportedLanguages: ["ru", "en"],
        license: "MIT",
        isCurated: true
    )

    static let parakeet110 = MLXModelDescriptor(
        id: parakeet110ID,
        repositoryID: "mlx-community/parakeet-tdt_ctc-110m",
        revision: "d62547387c356a1ab6bb3d85d98b2103f655282e",
        displayName: "Parakeet 110M",
        family: .parakeet,
        approximateBytes: 458_900_000,
        supportedLanguages: ["en"],
        license: "CC-BY-4.0",
        isCurated: true
    )

    static let qwen3 = MLXModelDescriptor(
        id: qwen3ID,
        repositoryID: "mlx-community/Qwen3-ASR-0.6B-4bit",
        revision: "313d850181767edf09f00a9c289becca70e58cd0",
        displayName: "Qwen3-ASR 0.6B",
        family: .qwen3ASR,
        approximateBytes: 712_700_000,
        supportedLanguages: ["ru", "en"],
        license: "Apache-2.0",
        isCurated: true
    )

    /// Built-in descriptors the app knows how to install and load. Some are
    /// supported but not promoted, so they are kept here separately from the
    /// recommended list.
    static let curatedModels: [MLXModelDescriptor] = [gigaAM, parakeet110, qwen3]

    /// Repositories promoted in the model library's "Recommended" section.
    /// GigaAM is included so users who never installed it can still find it.
    static let recommended: [MLXModelDescriptor] = [gigaAM]

    static func curated(id: String) -> MLXModelDescriptor? {
        curatedModels.first { $0.id == id }
    }

    static func curated(repositoryID: String) -> MLXModelDescriptor? {
        curatedModels.first {
            $0.repositoryID?.caseInsensitiveCompare(repositoryID) == .orderedSame
        }
    }

    static func customID(repositoryID: String) -> String {
        "hf:" + repositoryID.lowercased()
    }

    /// Accepts `owner/repo`, `https://huggingface.co/owner/repo` and
    /// `https://huggingface.co/owner/repo/tree/<revision>`. A direct file URL
    /// (`/resolve/...`) is rejected: the app needs the whole repository.
    static func parseRepository(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // A direct weight-file link is never a repository.
        guard !text.lowercased().contains(".safetensors") else { return nil }

        // Hugging Face uses these first path components for non-repository pages.
        let reserved: Set<String> = [
            "datasets", "spaces", "models", "papers", "collections",
            "organizations", "settings", "join",
        ]

        if let url = URL(string: text), let host = url.host?.lowercased(),
           host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host == "hf.co" {
            let components = url.pathComponents.filter { !$0.isEmpty && $0 != "/" }
            if components.contains(where: { ["resolve", "blob", "raw"].contains($0) }) {
                return nil
            }
            guard components.count >= 2,
                  !reserved.contains(components[0].lowercased()) else { return nil }
            return validated(owner: components[0], repository: components[1])
        }

        if text.lowercased().hasPrefix("hf.co/") {
            text = String(text.dropFirst("hf.co/".count))
        }

        if text.lowercased().hasPrefix("www.huggingface.co/") {
            text = String(text.dropFirst("www.huggingface.co/".count))
        }

        if text.lowercased().hasPrefix("huggingface.co/") {
            text = String(text.dropFirst("huggingface.co/".count))
        }

        // A host-like first segment (e.g. huggingface.co.evil.com/owner/repo)
        // must not be mistaken for an owner name.
        if text.lowercased().contains("huggingface.co") || text.lowercased().contains("hf.co") {
            return nil
        }

        let parts = text.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2,
              !reserved.contains(String(parts[0]).lowercased()) else { return nil }
        return validated(owner: String(parts[0]), repository: String(parts[1]))
    }

    private static func validated(owner: String, repository: String) -> String? {
        let allowed = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"
        )
        guard !owner.isEmpty, !repository.isEmpty,
              owner.unicodeScalars.allSatisfy(allowed.contains),
              repository.unicodeScalars.allSatisfy(allowed.contains),
              !repository.lowercased().hasSuffix(".safetensors") else {
            return nil
        }
        return "\(owner)/\(repository)"
    }

    /// Heuristic used for repositories that are not curated. The model config is
    /// the primary source; the repository name is only a fallback.
    static func family(modelType: String?, repositoryID: String) -> MLXModelFamily {
        if let modelType {
            let type = modelType.lowercased()
            if type.contains("qwen3") && type.contains("asr") { return .qwen3ASR }
            if type.contains("parakeet") || type.contains("nemo") { return .parakeet }
            if type.contains("gigaam") { return .gigaAM }
        }

        let repo = repositoryID.lowercased()
        if repo.contains("gigaam") { return .gigaAM }
        if repo.contains("parakeet") { return .parakeet }
        if repo.contains("qwen3-asr") || repo.contains("qwen3_asr") { return .qwen3ASR }
        return .unsupported
    }
}

extension MLXModelDescriptor {
    /// Aliases so call sites can write `.apple` / `.gigaAM` in a descriptor context.
    static let apple = MLXModelCatalog.apple
    static let gigaAM = MLXModelCatalog.gigaAM
}
