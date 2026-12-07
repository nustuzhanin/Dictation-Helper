//
//  DictationHistory.swift
//  dictation helper
//

import Combine
import Foundation

struct DictationEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let text: String
    let createdAt: Date

    init(id: UUID = UUID(), text: String, createdAt: Date = .now) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
    }
}

@MainActor
final class DictationHistory: ObservableObject {
    @Published private(set) var entries: [DictationEntry] = []

    private let defaults: UserDefaults
    private let storageKey: String
    private let limit = 10

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "dictationHistory"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        load()
    }

    func add(_ text: String) {
        let clean = HistorySearch.plain(text)
        guard !clean.isEmpty else {
            return
        }

        entries.insert(DictationEntry(text: clean), at: 0)
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
        save()
    }

    func remove(_ entry: DictationEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode([DictationEntry].self, from: data) else {
            entries = []
            return
        }

        entries = Array(saved.prefix(limit))
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else {
            return
        }
        defaults.set(data, forKey: storageKey)
    }
}

struct HistoryPreview {
    let text: String
    let highlight: Range<String.Index>?
}

enum HistorySearch {
    /// Collapses whitespace and normalizes Unicode the same way the design does
    /// before matching or showing a row.
    static func plain(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func terms(for query: String) -> [String] {
        folded(plain(query))
            .split(separator: " ", omittingEmptySubsequences: true)
            .map(String.init)
    }

    static func matches(_ text: String, terms: [String]) -> Bool {
        guard !terms.isEmpty else {
            return true
        }

        let foldedText = folded(plain(text))
        return terms.allSatisfy { foldedText.contains($0) }
    }

    /// Builds the one-line row text. With a query, the first match is shown in
    /// context: up to 14 characters before it, prefixed with an ellipsis.
    static func preview(for text: String, terms: [String]) -> HistoryPreview {
        let clean = plain(text)
        guard !terms.isEmpty else {
            return HistoryPreview(text: clean, highlight: nil)
        }

        let (foldedText, characterMap) = foldedCharacters(clean)
        var hit: (offset: Int, length: Int)?

        for term in terms {
            guard let range = foldedText.range(of: term) else {
                continue
            }

            let offset = foldedText.distance(from: foldedText.startIndex, to: range.lowerBound)
            if hit == nil || offset < hit!.offset {
                hit = (offset, term.count)
            }
        }

        guard let hit, !characterMap.isEmpty else {
            return HistoryPreview(text: clean, highlight: nil)
        }

        let characters = Array(clean)
        let matchStart = characterMap[min(hit.offset, characterMap.count - 1)]
        let lastMatched = min(hit.offset + max(hit.length, 1) - 1, characterMap.count - 1)
        let matchEnd = min(characterMap[lastMatched] + 1, characters.count)

        var start = max(0, matchStart - 14)
        // Do not begin in the middle of a word when the match has enough
        // context before it.
        while start > 0, start < matchStart, !characters[start - 1].isWhitespace {
            start += 1
        }

        let prefix = start > 0 ? "…" : ""
        let visible = prefix + String(characters[start...])

        let highlightStart = visible.index(
            visible.startIndex,
            offsetBy: prefix.count + (matchStart - start)
        )
        let highlightEnd = visible.index(highlightStart, offsetBy: matchEnd - matchStart)
        return HistoryPreview(text: visible, highlight: highlightStart..<highlightEnd)
    }

    private static func folded(_ text: String) -> String {
        text.lowercased(with: Locale(identifier: "ru_RU"))
            .replacingOccurrences(of: "ё", with: "е")
    }

    /// Folds the text character by character and records the matching character
    /// offset in the original string, so a highlighted range stays correct even
    /// when lowercasing changes a character's width.
    private static func foldedCharacters(_ text: String) -> (String, [Int]) {
        var foldedText = ""
        var characterMap: [Int] = []

        for (offset, character) in text.enumerated() {
            var lowered = String(character)
                .lowercased(with: Locale(identifier: "ru_RU"))
                .replacingOccurrences(of: "ё", with: "е")
            if lowered.isEmpty {
                lowered = String(character)
            }

            foldedText += lowered
            for _ in lowered.indices {
                characterMap.append(offset)
            }
        }

        return (foldedText, characterMap)
    }
}
