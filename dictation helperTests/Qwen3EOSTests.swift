//
//  Qwen3EOSTests.swift
//  dictation helperTests
//

import Foundation
import Testing
@testable import Dictation_Helper

@Suite("Qwen3 EOS parsing")
struct Qwen3EOSTests {
    @Test("Reads an array of EOS ids")
    func readsArray() {
        let data = Data(#"{"eos_token_id":[99562,99564]}"#.utf8)
        #expect(MLXAudioSpeechModel.eosTokenIds(from: data) == [99562, 99564])
    }

    @Test("Reads a single EOS id")
    func readsSingleValue() {
        let data = Data(#"{"eos_token_id":151645}"#.utf8)
        #expect(MLXAudioSpeechModel.eosTokenIds(from: data) == [151645])
    }

    @Test("Returns nil when the field is absent or empty")
    func missingFieldReturnsNil() {
        #expect(MLXAudioSpeechModel.eosTokenIds(from: Data("{}".utf8)) == nil)
        #expect(MLXAudioSpeechModel.eosTokenIds(from: Data(#"{"eos_token_id":[]}"#.utf8)) == nil)
        #expect(MLXAudioSpeechModel.eosTokenIds(from: Data("not json".utf8)) == nil)
    }

    @Test("generation_config wins over config")
    func generationConfigTakesPrecedence() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try Data(#"{"eos_token_id":[99562,99564]}"#.utf8)
            .write(to: directory.appendingPathComponent("generation_config.json"))
        try Data(#"{"eos_token_id":[1]}"#.utf8)
            .write(to: directory.appendingPathComponent("config.json"))

        #expect(MLXAudioSpeechModel.qwen3EOSTokenIds(in: directory) == [99562, 99564])
    }

    @Test("Invalid generation_config falls through to config")
    func invalidGenerationConfigFallsBack() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try Data("{}".utf8)
            .write(to: directory.appendingPathComponent("generation_config.json"))
        try Data(#"{"eos_token_id":[7,8]}"#.utf8)
            .write(to: directory.appendingPathComponent("config.json"))

        #expect(MLXAudioSpeechModel.qwen3EOSTokenIds(in: directory) == [7, 8])
    }

    @Test("Falls back to the official Qwen3 ids")
    func fallsBackToOfficialIDs() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(MLXAudioSpeechModel.qwen3EOSTokenIds(in: directory) == [151645, 151643])
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Qwen3EOSTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
