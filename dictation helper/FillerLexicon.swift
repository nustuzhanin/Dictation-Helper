//
//  FillerLexicon.swift
//  dictation helper
//

import Foundation

/// Curated Russian/English filler words and phrases. Entries are already
/// normalized (lowercase, `ё → е`) and contain phrases as space-separated words.
/// Phrases are matched before single words by `FillerAnalyzer`.
nonisolated enum FillerLexicon {
    static let entries: [String] = [
        // Russian words
        "ну", "вот", "типа", "короче", "значит", "просто", "блин",
        "ээ", "эм", "мм", "ага", "вообще", "собственно", "походу", "ваще",
        "как-бы",
        // Russian phrases
        "как бы", "в общем", "в принципе", "так сказать", "то есть",
        "это самое", "как говорится", "вроде бы", "по идее", "на самом деле",
        "короче говоря", "собственно говоря", "так вот", "ну вот",
        // English words
        "um", "uh", "er", "ah", "like", "basically", "actually", "literally",
        "so", "right", "okay", "well",
        // English phrases
        "you know", "i mean", "sort of", "kind of", "you see",
        "to be honest", "at the end of the day",
    ]

    static let entrySet = Set(entries)
    static let maxPhraseLength = 6

    /// Normalizes filler text for matching. Punctuation is left for the
    /// analyzer's tokenizer; whitespace is collapsed.
    static func normalize(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
