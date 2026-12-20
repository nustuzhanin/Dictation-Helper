//
//  MLXModelCatalogTests.swift
//  dictation helperTests
//

import Foundation
import Testing
@testable import Dictation_Helper

@Suite("MLX model catalog")
struct MLXModelCatalogTests {
    @Test("Accepts owner/repo and repository links")
    func parsesRepositoryForms() {
        let expected = "Reson8/Rumble-2-Flash"
        let inputs = [
            "Reson8/Rumble-2-Flash",
            "https://huggingface.co/Reson8/Rumble-2-Flash",
            "https://huggingface.co/Reson8/Rumble-2-Flash/",
            "https://huggingface.co/Reson8/Rumble-2-Flash?tab=files",
            "https://huggingface.co/Reson8/Rumble-2-Flash/tree/main",
            "huggingface.co/Reson8/Rumble-2-Flash",
            "www.huggingface.co/Reson8/Rumble-2-Flash",
            "hf.co/Reson8/Rumble-2-Flash",
            "https://hf.co/Reson8/Rumble-2-Flash",
        ]

        for input in inputs {
            #expect(MLXModelCatalog.parseRepository(input) == expected, "Failed for \(input)")
        }
    }

    @Test("Rejects direct weight-file links and malformed input")
    func rejectsInvalidRepositories() {
        let inputs = [
            "",
            "Reson8",
            "https://huggingface.co/Reson8/Rumble-2-Flash/resolve/main/model.safetensors",
            "https://huggingface.co/Reson8/Rumble-2-Flash/blob/main/model.safetensors",
            "Reson8/Rumble-2-Flash/model.safetensors",
            "bad owner/repo",
            "owner/repo!",
            "https://huggingface.co/datasets/owner/repo",
            "https://huggingface.co/spaces/owner/repo",
            "https://huggingface.co.evil.com/owner/repo",
            "huggingface.co/datasets/owner/repo",
            "huggingface.co.evil.com/owner/repo",
            "hf.co.evil.com/owner/repo",
        ]

        for input in inputs {
            #expect(MLXModelCatalog.parseRepository(input) == nil, "Unexpectedly accepted \(input)")
        }
    }

    @Test("Detects families from config type or repository name")
    func detectsFamilies() {
        #expect(MLXModelCatalog.family(modelType: "qwen3_asr", repositoryID: "x/y") == .qwen3ASR)
        #expect(MLXModelCatalog.family(modelType: "parakeet_tdt", repositoryID: "x/y") == .parakeet)
        #expect(MLXModelCatalog.family(modelType: "nemo", repositoryID: "x/y") == .parakeet)
        #expect(MLXModelCatalog.family(modelType: "gigaam", repositoryID: "x/y") == .gigaAM)
        #expect(MLXModelCatalog.family(modelType: nil, repositoryID: "owner/Qwen3-ASR-0.6B") == .qwen3ASR)
        #expect(MLXModelCatalog.family(modelType: nil, repositoryID: "owner/parakeet-110m") == .parakeet)
        #expect(MLXModelCatalog.family(modelType: nil, repositoryID: "owner/unknown") == .unsupported)
    }

    @Test("Only GigaAM is promoted in the recommended list")
    func recommendedList() {
        #expect(MLXModelCatalog.recommended.map(\.id) == [MLXModelCatalog.gigaAMID])
        #expect(MLXModelCatalog.curatedModels.count == 3)
    }
}
