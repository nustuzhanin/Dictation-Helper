//
//  HistoryStore.swift
//  dictation helper
//
//  Versioned, encrypted on-disk history in Application Support. Legacy
//  UserDefaults history is migrated once without changing entry identities,
//  dates, text or line breaks; the legacy value is removed only after the
//  encrypted file has been written, reopened and verified.
//

import Combine
import CryptoKit
import Foundation
import Security

nonisolated protocol HistoryKeyProviding: Sendable {
    func readKey() throws -> Data?
    func writeKey(_ data: Data) throws
    func deleteKey() throws
}

nonisolated enum HistoryStoreError: LocalizedError, Equatable {
    case keyUnavailable
    case invalidKey
    case corruptFile
    case legacyDecodeFailed
    case verificationFailed
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .keyUnavailable:
            return "The history encryption key is unavailable in Keychain."
        case .invalidKey:
            return "The stored history encryption key is invalid."
        case .corruptFile:
            return "The encrypted dictation history file is damaged."
        case .legacyDecodeFailed:
            return "The previous dictation history could not be decoded."
        case .verificationFailed:
            return "The dictation history could not be verified after writing."
        case .writeFailed:
            return "The dictation history could not be saved."
        }
    }
}

/// Keychain-backed key without iCloud synchronization. The item is created once
/// per profile and stays local to this device.
nonisolated final class KeychainHistoryKeyProvider: HistoryKeyProviding, @unchecked Sendable {
    private let service = "com.dictationhelper.history"
    private let account = "encryption-key-v1"

    func readKey() throws -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw HistoryStoreError.keyUnavailable }
        guard let data = result as? Data else { throw HistoryStoreError.invalidKey }
        return data
    }

    func writeKey(_ data: Data) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw HistoryStoreError.keyUnavailable }

        var addQuery = query
        for (key, value) in attributes { addQuery[key] = value }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw HistoryStoreError.keyUnavailable }
    }

    func deleteKey() throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw HistoryStoreError.keyUnavailable
        }
    }
}

/// Deterministic key provider for isolated tests. Production never uses it.
nonisolated final class InMemoryHistoryKeyProvider: HistoryKeyProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var storedKey: Data?
    var readError: Error?
    var writeError: Error?

    init(key: Data? = nil) {
        self.storedKey = key
    }

    func readKey() throws -> Data? {
        if let readError { throw readError }
        return lock.withLock { storedKey }
    }

    func writeKey(_ data: Data) throws {
        if let writeError { throw writeError }
        lock.withLock { storedKey = data }
    }

    func deleteKey() throws {
        lock.withLock { storedKey = nil }
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [DictationEntry] = []
    @Published private(set) var lastError: Error?
    @Published private(set) var migrationError: Error?

    static let allowedLimits = [10, 30, 100]
    static let fileName = "history.v1.enc"
    private static let magic = Data("DHH1".utf8)

    private struct Payload: Codable {
        let version: Int
        let entries: [DictationEntry]
    }

    let directory: URL
    let legacyDefaults: UserDefaults
    let legacyStorageKey: String
    private let keyProvider: any HistoryKeyProviding
    private let ioQueue = DispatchQueue(label: "com.dictationhelper.history.io")
    private var generation = 0
    /// Set when an existing encrypted file/key cannot be read. Mutations refuse
    /// to overwrite that file until the user explicitly clears history or the
    /// storage becomes readable again.
    private var loadFailure: Error?

    private(set) var limit: Int
    private(set) var isEnabled: Bool

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "dictationHistory",
        directory: URL? = nil,
        keyProvider: any HistoryKeyProviding = KeychainHistoryKeyProvider(),
        limit: Int = 100,
        isEnabled: Bool = true
    ) {
        self.legacyDefaults = defaults
        self.legacyStorageKey = storageKey
        self.directory = directory ?? Self.defaultDirectory()
        self.keyProvider = keyProvider
        self.limit = max(1, limit)
        self.isEnabled = isEnabled
        load()
    }

    private static func defaultDirectory() -> URL {
        let manager = FileManager.default
        if let support = try? manager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) {
            return support.appendingPathComponent("DictationHelper/History", isDirectory: true)
        }
        return manager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DictationHelper/History", isDirectory: true)
    }

    // MARK: - Public mutations

    enum SaveResult {
        case saved, disabled, failed
    }

    /// Stores the original text (outer whitespace trimmed, internal line
    /// breaks preserved). Newest entries come first; equal timestamps place
    /// the newly added entry first and remain stable. Disabled history ignores
    /// every write path, including trial and partial-error saves.
    @discardableResult
    func add(_ text: String, createdAt: Date = .now) -> SaveResult {
        guard isEnabled else { return .disabled }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return .failed }

        let entry = DictationEntry(text: clean, createdAt: createdAt)
        var updated = entries
        let index = updated.firstIndex { $0.createdAt < createdAt } ?? updated.count
        updated.insert(entry, at: index)
        if updated.count > limit {
            updated.removeLast(updated.count - limit)
        }
        return commit(updated) ? .saved : .failed
    }

    func remove(_ entry: DictationEntry) {
        remove(id: entry.id)
    }

    func remove(id: UUID) {
        guard entries.contains(where: { $0.id == id }) else { return }
        var updated = entries
        updated.removeAll { $0.id == id }
        commit(updated)
    }

    /// Replaces the in-memory history with a sorted snapshot. Used by UI test
    /// seeding and migration helpers.
    func replace(with entries: [DictationEntry]) {
        let updated = Array(Self.sorted(entries).prefix(limit))
        commit(updated)
    }

    /// Applies a new retention limit (10/30/100) and trims older entries.
    @discardableResult
    func updateLimit(_ newLimit: Int) -> Bool {
        let normalized = max(1, newLimit)
        guard normalized != limit || entries.count > normalized else { return true }
        if let loadFailure {
            lastError = loadFailure
            return false
        }
        let updated = Array(entries.prefix(normalized))
        if updated != entries, !commit(updated) { return false }
        limit = normalized
        return true
    }

    /// Turning history off stops new saves but keeps existing entries until an
    /// explicit clear.
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
    }

    /// Keep the last verified entries visible and retryable until storage
    /// confirms the empty snapshot. A failed clear must not hide old entries.
    @discardableResult
    func clearAll() -> Bool {
        generation &+= 1
        do {
            try persist([])
            entries = []
            legacyDefaults.removeObject(forKey: legacyStorageKey)
            migrationError = nil
            lastError = nil
            loadFailure = nil
            return true
        } catch {
            lastError = error
            return false
        }
    }

    func dismissLastError() {
        lastError = nil
    }

    // MARK: - Loading and migration

    private func load() {
        let manager = FileManager.default
        let fileExists = manager.fileExists(atPath: fileURL.path)

        if fileExists {
            do {
                let decoded = try readEntriesFromDisk(requireExistingKey: true)
                entries = Array(Self.sorted(decoded).prefix(limit))
                lastError = nil
                // If a legacy value survived a crash between verified replace
                // and removal, the verified encrypted file is authoritative.
                if let legacy = legacyDefaults.data(forKey: legacyStorageKey),
                   (try? JSONDecoder().decode([DictationEntry].self, from: legacy)) != nil {
                    legacyDefaults.removeObject(forKey: legacyStorageKey)
                }
                return
            } catch {
                entries = []
                lastError = error
                loadFailure = error
                // Never overwrite a corrupt history file with an empty array.
                return
            }
        }

        guard let legacyData = legacyDefaults.data(forKey: legacyStorageKey) else {
            entries = []
            lastError = nil
            return
        }

        let decoded: [DictationEntry]
        do {
            decoded = try JSONDecoder().decode([DictationEntry].self, from: legacyData)
        } catch {
            entries = []
            migrationError = HistoryStoreError.legacyDecodeFailed
            lastError = HistoryStoreError.legacyDecodeFailed
            return
        }

        let migrated = Array(Self.sorted(decoded).prefix(limit))
        entries = migrated

        do {
            try persist(migrated)
            // Reopen the final path once more after persistence before deleting
            // the old source value.
            let verified = try readEntriesFromDisk(requireExistingKey: true)
            guard verified == migrated else {
                throw HistoryStoreError.verificationFailed
            }
            legacyDefaults.removeObject(forKey: legacyStorageKey)
            migrationError = nil
            lastError = nil
        } catch {
            // Leave the legacy value intact so the next launch can retry.
            migrationError = error
            lastError = error
        }
    }

    // MARK: - File format

    private func encryptionKey(createIfMissing: Bool) throws -> SymmetricKey {
        if let data = try keyProvider.readKey() {
            guard data.count == 32 else { throw HistoryStoreError.invalidKey }
            return SymmetricKey(data: data)
        }
        guard createIfMissing else { throw HistoryStoreError.keyUnavailable }
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw HistoryStoreError.keyUnavailable }
        let data = Data(bytes)
        try keyProvider.writeKey(data)
        return SymmetricKey(data: data)
    }

    private func encryptedData(_ entries: [DictationEntry], key: SymmetricKey) throws -> Data {
        let encoder = JSONEncoder()
        let payload = Payload(version: 1, entries: entries)
        let json = try encoder.encode(payload)
        let sealed = try AES.GCM.seal(json, using: key)
        guard let combined = sealed.combined else { throw HistoryStoreError.writeFailed }
        var file = Self.magic
        file.append(combined)
        return file
    }

    private func decryptEntries(_ data: Data, key: SymmetricKey) throws -> [DictationEntry] {
        guard data.count > Self.magic.count,
              data.prefix(Self.magic.count) == Self.magic else {
            throw HistoryStoreError.corruptFile
        }
        let combined = data.dropFirst(Self.magic.count)
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let json = try AES.GCM.open(box, using: key)
            let payload = try JSONDecoder().decode(Payload.self, from: json)
            guard payload.version == 1 else { throw HistoryStoreError.corruptFile }
            return payload.entries
        } catch let error as HistoryStoreError {
            throw error
        } catch {
            throw HistoryStoreError.corruptFile
        }
    }

    private func readEntriesFromDisk(requireExistingKey: Bool) throws -> [DictationEntry] {
        let data = try Data(contentsOf: fileURL)
        let key = try encryptionKey(createIfMissing: !requireExistingKey)
        return try decryptEntries(data, key: key)
    }

    /// Writes through a temporary file, decrypts it back for exact comparison,
    /// atomically replaces the final path and reopens the final file.
    private func persist(_ entries: [DictationEntry]) throws {
        let validation = generation
        do {
            try ioQueue.sync {
                let manager = FileManager.default
                try manager.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                let fileExists = manager.fileExists(atPath: fileURL.path)
                let key = try encryptionKey(createIfMissing: !fileExists)
                let data = try encryptedData(entries, key: key)

                let temporary = directory.appendingPathComponent(".\(Self.fileName).\(UUID().uuidString).tmp")
                defer { try? manager.removeItem(at: temporary) }
                try data.write(to: temporary, options: .atomic)
                try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)

                let temporaryCheck = try decryptEntries(Data(contentsOf: temporary), key: key)
                guard temporaryCheck == entries else {
                    throw HistoryStoreError.verificationFailed
                }

                if fileExists {
                    _ = try manager.replaceItemAt(fileURL, withItemAt: temporary)
                } else {
                    try manager.moveItem(at: temporary, to: fileURL)
                }
                try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)

                let finalCheck = try decryptEntries(Data(contentsOf: fileURL), key: key)
                guard finalCheck == entries else {
                    throw HistoryStoreError.verificationFailed
                }
                guard validation == self.generation || entries.isEmpty else {
                    throw CancellationError()
                }
            }
        } catch is CancellationError {
            throw HistoryStoreError.writeFailed
        } catch let error as HistoryStoreError {
            throw error
        } catch {
            throw HistoryStoreError.writeFailed
        }
    }

    @discardableResult
    private func commit(_ updated: [DictationEntry]) -> Bool {
        if let loadFailure {
            lastError = loadFailure
            return false
        }
        do {
            try persist(updated)
            entries = updated
            lastError = nil
            return true
        } catch {
            lastError = error
            return false
        }
    }

    private static func sorted(_ entries: [DictationEntry]) -> [DictationEntry] {
        entries.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.createdAt != rhs.element.createdAt {
                    return lhs.element.createdAt > rhs.element.createdAt
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

typealias DictationHistory = HistoryStore
