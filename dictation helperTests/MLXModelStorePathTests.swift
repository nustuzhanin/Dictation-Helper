//
//  MLXModelStorePathTests.swift
//  dictation helperTests
//

import Foundation
import Testing
@testable import Dictation_Helper

@Suite("Model store paths")
struct MLXModelStorePathTests {
    @Test("Accepts nested and ordinary file names")
    func acceptsSafePaths() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        for path in ["config.json", "ctc/head.safetensors", "sub dir/file.json", "файл.json"] {
            let target = try MLXModelStore.safeDestination(in: base, relativePath: path)
            #expect(target.standardizedFileURL.path.hasPrefix(base.standardizedFileURL.path + "/"))
        }
    }

    @Test("Rejects traversal, absolute and hidden paths")
    func rejectsUnsafePaths() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let paths = [
            "",
            "../escape.json",
            "sub/../../escape.json",
            "/tmp/escape.json",
            "a/./b",
            "a//b",
            ".hidden/file.json",
            "sub/.hidden/file.json",
        ]

        for path in paths {
            #expect(isUnsafePath(path, base: base), "Expected unsafePath for \(path)")
        }
    }

    @Test("Percent-encoded names stay inside the model directory")
    func percentEncodedNamesAreLiteral() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let target = try MLXModelStore.safeDestination(in: base, relativePath: "%2e%2e/escape.json")
        #expect(target.standardizedFileURL.path.hasPrefix(base.standardizedFileURL.path + "/"))
    }

    private func isUnsafePath(_ path: String, base: URL) -> Bool {
        do {
            _ = try MLXModelStore.safeDestination(in: base, relativePath: path)
            return false
        } catch let error as MLXModelStoreError {
            if case .unsafePath = error { return true }
            return false
        } catch {
            return false
        }
    }

    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("DictationHelperTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
}
