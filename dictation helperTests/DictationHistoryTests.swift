//
//  DictationHistoryTests.swift
//  dictation helperTests
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Dictation history")
struct DictationHistoryTests {
    private final class Fixture {
        let defaultsSuite: String
        let defaults: UserDefaults
        let directory: URL
        let keyProvider: InMemoryHistoryKeyProvider

        init(key: Data? = nil) {
            defaultsSuite = "DictationHelperTests.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: defaultsSuite)!
            defaults.removePersistentDomain(forName: defaultsSuite)
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("dictation-history-\(UUID().uuidString)", isDirectory: true)
            keyProvider = InMemoryHistoryKeyProvider(key: key)
        }

        deinit {
            defaults.removePersistentDomain(forName: defaultsSuite)
            try? FileManager.default.removeItem(at: directory)
        }

        func makeStore(limit: Int = 100, enabled: Bool = true) -> HistoryStore {
            HistoryStore(
                defaults: defaults,
                directory: directory,
                keyProvider: keyProvider,
                limit: limit,
                isEnabled: enabled
            )
        }
    }

    @Test("Adding an entry trims outer whitespace and keeps original line breaks")
    func addPreservesInternalLineBreaks() {
        let fixture = Fixture()
        let history = fixture.makeStore()

        history.add("  hello\n\nworld ")

        #expect(history.entries.count == 1)
        #expect(history.entries.first?.text == "hello\n\nworld")
        #expect(HistorySearch.plain(history.entries.first?.text ?? "") == "hello world")
    }

    @Test("Blank entries are ignored")
    func blankEntriesAreIgnored() {
        let fixture = Fixture()
        let history = fixture.makeStore()

        history.add("   \n\t ")

        #expect(history.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: history.fileURL.path))
    }

    @Test("Newest entries come first")
    func newestFirst() {
        let fixture = Fixture()
        let history = fixture.makeStore()

        history.add("first")
        history.add("second")

        #expect(history.entries.map(\.text) == ["second", "first"])
    }

    @Test("History keeps more than ten entries; the menu shows the latest ten")
    func storeKeepsEntriesBeyondMenuLimit() {
        let fixture = Fixture()
        let history = fixture.makeStore()

        for index in 1...12 {
            history.add("entry \(index)")
        }

        #expect(history.entries.count == 12)
        #expect(history.entries.first?.text == "entry 12")
        #expect(history.entries.last?.text == "entry 1")
    }

    @Test("Entries persist encrypted across instances without plaintext leakage")
    func entriesPersistEncrypted() throws {
        let fixture = Fixture()
        let phrase = "Секретная контрольная фраза"
        let history = fixture.makeStore()
        history.add(phrase)

        let reloaded = fixture.makeStore()
        #expect(reloaded.entries.map(\.text) == [phrase])

        let raw = try Data(contentsOf: reloaded.fileURL)
        #expect(raw.prefix(4) == Data("DHH1".utf8))
        #expect(!String(decoding: raw, as: UTF8.self).contains("Секретная"))
        #expect(try fixture.keyProvider.readKey()?.count == 32)
    }

    @Test("Removing an entry persists the change")
    func removePersists() throws {
        let fixture = Fixture()
        let history = fixture.makeStore()
        history.add("keep me")
        history.add("remove me")

        let removed = try #require(history.entries.first)
        history.remove(removed)

        #expect(history.entries.map(\.text) == ["keep me"])
        #expect(fixture.makeStore().entries.map(\.text) == ["keep me"])
    }

    @Test("Legacy history migrates for 0, 1, 10, 12 and 100 entries over two launches")
    func legacyMigrationCounts() throws {
        for count in [0, 1, 10, 12, 100] {
            let fixture = Fixture()
            let base = Date(timeIntervalSince1970: 1_000)
            let stored = (0..<count).map { index in
                DictationEntry(
                    id: UUID(),
                    text: "stored \(index)",
                    createdAt: base.addingTimeInterval(Double(index) * 60)
                )
            }
            fixture.defaults.set(try JSONEncoder().encode(stored), forKey: "dictationHistory")

            let migrated = fixture.makeStore()
            #expect(migrated.entries.count == count)
            #expect(migrated.migrationError == nil)
            #expect(fixture.defaults.data(forKey: "dictationHistory") == nil)
            #expect(FileManager.default.fileExists(atPath: migrated.fileURL.path))

            let reloaded = fixture.makeStore()
            #expect(reloaded.entries.count == count)
            #expect(reloaded.migrationError == nil)
            if count > 0 {
                // Every identifier, date, text and sorted order survives exactly.
                let expected = Array(stored.reversed())
                #expect(reloaded.entries.map(\.id) == expected.map(\.id))
                #expect(reloaded.entries.map(\.createdAt) == expected.map(\.createdAt))
                #expect(reloaded.entries.map(\.text) == expected.map(\.text))
            }
        }
    }

    @Test("Equal legacy timestamps keep their original order")
    func equalDateOrderPreserved() throws {
        let fixture = Fixture()
        let date = Date(timeIntervalSince1970: 2_000)
        let stored = ["first", "second", "third"].map {
            DictationEntry(text: $0, createdAt: date)
        }
        fixture.defaults.set(try JSONEncoder().encode(stored), forKey: "dictationHistory")

        let migrated = fixture.makeStore()
        #expect(migrated.entries.map(\.text) == ["first", "second", "third"])
        #expect(fixture.makeStore().entries.map(\.text) == ["first", "second", "third"])
    }

    @Test("Corrupted legacy history is reported and left untouched")
    func corruptedLegacyIsReported() {
        let fixture = Fixture()
        let broken = Data("not json".utf8)
        fixture.defaults.set(broken, forKey: "dictationHistory")

        let history = fixture.makeStore()

        #expect(history.entries.isEmpty)
        #expect(history.migrationError as? HistoryStoreError == .legacyDecodeFailed)
        #expect(fixture.defaults.data(forKey: "dictationHistory") == broken)
        #expect(!FileManager.default.fileExists(atPath: history.fileURL.path))
    }

    @Test("Key failure leaves the legacy source and retries without duplicates")
    func keyFailureRetriesMigration() throws {
        let fixture = Fixture()
        let stored = [DictationEntry(text: "keep me", createdAt: Date(timeIntervalSince1970: 5_000))]
        fixture.defaults.set(try JSONEncoder().encode(stored), forKey: "dictationHistory")
        fixture.keyProvider.readError = HistoryStoreError.keyUnavailable

        let failed = fixture.makeStore()
        #expect(failed.migrationError != nil)
        #expect(fixture.defaults.data(forKey: "dictationHistory") != nil)
        #expect(!FileManager.default.fileExists(atPath: failed.fileURL.path))

        fixture.keyProvider.readError = nil
        let retried = fixture.makeStore()
        #expect(retried.migrationError == nil)
        #expect(retried.entries.map(\.text) == ["keep me"])
        #expect(fixture.defaults.data(forKey: "dictationHistory") == nil)
        #expect(fixture.makeStore().entries.map(\.text) == ["keep me"])
    }

    @Test("Filesystem failure during migration preserves the legacy data")
    func diskFailureLeavesLegacy() throws {
        let fixture = Fixture()
        let stored = [DictationEntry(text: "survives", createdAt: Date(timeIntervalSince1970: 6_000))]
        fixture.defaults.set(try JSONEncoder().encode(stored), forKey: "dictationHistory")
        // Make the target directory path a regular file so writing fails.
        try Data("blocked".utf8).write(to: fixture.directory)

        let history = fixture.makeStore()
        #expect(history.migrationError != nil)
        #expect(history.entries.map(\.text) == ["survives"])
        #expect(fixture.defaults.data(forKey: "dictationHistory") != nil)
    }

    @Test("Missing key for an existing file never generates a replacement or overwrites it")
    func missingKeyForExistingFileIsRefused() throws {
        let fixture = Fixture()
        let originalKey = Data(repeating: 7, count: 32)
        try fixture.keyProvider.writeKey(originalKey)
        let history = fixture.makeStore()
        history.add("existing protected text")
        let originalFile = try Data(contentsOf: history.fileURL)
        _ = try fixture.keyProvider.deleteKey()

        let reloaded = fixture.makeStore()
        #expect(reloaded.entries.isEmpty)
        #expect(reloaded.lastError as? HistoryStoreError == .keyUnavailable)
        #expect(try fixture.keyProvider.readKey() == nil)
        #expect(try Data(contentsOf: reloaded.fileURL) == originalFile)
        reloaded.add("must not overwrite")
        #expect(reloaded.entries.isEmpty)
        #expect(try Data(contentsOf: reloaded.fileURL) == originalFile)
    }

    @Test("Corrupted encrypted file is never overwritten with an empty array")
    func corruptedEncryptedFileIsKept() throws {
        let fixture = Fixture()
        let history = fixture.makeStore()
        history.add("existing")
        let broken = Data("garbage".utf8)
        try broken.write(to: history.fileURL)

        let reloaded = fixture.makeStore()
        #expect(reloaded.entries.isEmpty)
        #expect(reloaded.lastError as? HistoryStoreError == .corruptFile)
        #expect(try Data(contentsOf: reloaded.fileURL) == broken)

        reloaded.add("new text")
        #expect(reloaded.entries.isEmpty)
        #expect(try Data(contentsOf: reloaded.fileURL) == broken)
    }

    @Test("Clear writes an encrypted empty history and survives restarts")
    func clearPersists() throws {
        let fixture = Fixture()
        let stored = [
            DictationEntry(text: "old one", createdAt: Date(timeIntervalSince1970: 10_000)),
            DictationEntry(text: "old two", createdAt: Date(timeIntervalSince1970: 11_000)),
        ]
        fixture.defaults.set(try JSONEncoder().encode(stored), forKey: "dictationHistory")
        let history = fixture.makeStore()
        #expect(history.entries.count == 2)

        #expect(history.clearAll())
        #expect(history.entries.isEmpty)
        #expect(fixture.defaults.data(forKey: "dictationHistory") == nil)
        #expect(fixture.makeStore().entries.isEmpty)
        #expect(fixture.makeStore().entries.isEmpty)
    }

    @Test("Disabling history keeps existing entries and ignores new writes")
    func disabledHistoryIgnoresWrites() {
        let fixture = Fixture()
        let history = fixture.makeStore(enabled: true)
        history.add("existing")
        history.setEnabled(false)
        history.add("new")
        #expect(history.entries.map(\.text) == ["existing"])
        #expect(fixture.makeStore().entries.map(\.text) == ["existing"])

        let disabled = fixture.makeStore(enabled: false)
        disabled.add("ignored")
        #expect(disabled.entries.map(\.text) == ["existing"])
    }

    @Test("Limit changes trim entries and persist")
    func limitChangePersists() {
        let fixture = Fixture()
        let history = fixture.makeStore(limit: 30)
        for index in 0..<12 {
            history.add("entry \(index)", createdAt: Date(timeIntervalSince1970: Double(index)))
        }
        #expect(history.entries.count == 12)
        #expect(history.updateLimit(10))
        #expect(history.entries.count == 10)
        #expect(fixture.makeStore(limit: 10).entries.count == 10)
    }

    @Test("Custom legacy keys are independent")
    func customStorageKeys() {
        let fixture = Fixture()
        let firstDir = fixture.directory.appendingPathComponent("first")
        let secondDir = fixture.directory.appendingPathComponent("second")
        let first = HistoryStore(defaults: fixture.defaults, storageKey: "first", directory: firstDir, keyProvider: fixture.keyProvider)
        let second = HistoryStore(defaults: fixture.defaults, storageKey: "second", directory: secondDir, keyProvider: fixture.keyProvider)

        first.add("only in first")

        #expect(first.entries.map(\.text) == ["only in first"])
        #expect(second.entries.isEmpty)
    }
}
