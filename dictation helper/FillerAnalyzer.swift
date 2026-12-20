//
//  FillerAnalyzer.swift
//  dictation helper
//

import Foundation

nonisolated struct FillerWordCount: Equatable, Sendable, Identifiable {
    let word: String
    let count: Int

    var id: String { word }
}

nonisolated struct FillerAnalysis: Equatable, Sendable {
    let wordCount: Int
    let fillerCount: Int
    let counts: [String: Int]
    /// Unique filler entries in order of first appearance. Used as the stable
    /// tie-break for the statistics rating.
    let firstSeen: [String]

    init(
        wordCount: Int,
        fillerCount: Int,
        counts: [String: Int],
        firstSeen: [String]? = nil
    ) {
        self.wordCount = wordCount
        self.fillerCount = fillerCount
        self.counts = counts
        self.firstSeen = firstSeen ?? counts.keys.sorted()
    }

    var ratePer100Words: Double {
        guard wordCount > 0 else { return 0 }
        return Double(fillerCount) / Double(wordCount) * 100
    }

    var sortedCounts: [FillerWordCount] {
        counts
            .map { FillerWordCount(word: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.word < rhs.word
            }
    }
}

/// Rule-based analyzer for filler words and phrases. It is intentionally
/// context-light: false positives can be disabled by the user in a later
/// iteration. Text is never persisted by the analyzer.
nonisolated struct FillerAnalyzer: Sendable {
    let lexicon: Set<String>
    let maxPhraseLength: Int

    init(
        lexicon: Set<String> = FillerLexicon.entrySet,
        maxPhraseLength: Int = FillerLexicon.maxPhraseLength
    ) {
        self.lexicon = lexicon
        self.maxPhraseLength = maxPhraseLength
    }

    func analyze(_ text: String) -> FillerAnalysis {
        let normalized = FillerLexicon.normalize(text)
        let tokens = Self.tokens(in: normalized)
        var counts: [String: Int] = [:]
        var order: [String] = []
        var index = 0

        while index < tokens.count {
            var matchedLength = 0
            let longest = min(maxPhraseLength, tokens.count - index)
            if longest >= 2 {
                for length in stride(from: longest, through: 2, by: -1) {
                    let phrase = tokens[index..<(index + length)].joined(separator: " ")
                    if lexicon.contains(phrase) {
                        if counts[phrase] == nil { order.append(phrase) }
                        counts[phrase, default: 0] += 1
                        matchedLength = length
                        break
                    }
                }
            }

            if matchedLength > 0 {
                index += matchedLength
            } else if lexicon.contains(tokens[index]) {
                let word = tokens[index]
                if counts[word] == nil { order.append(word) }
                counts[word, default: 0] += 1
                index += 1
            } else {
                index += 1
            }
        }

        let fillerCount = counts.values.reduce(0, +)
        return FillerAnalysis(
            wordCount: tokens.count,
            fillerCount: fillerCount,
            counts: counts,
            firstSeen: order
        )
    }

    static func tokens(in text: String) -> [String] {
        locatedTokens(in: text).map(\.text)
    }

    /// UTF-16 ranges of the words and phrases this analyzer counts, pointing
    /// into the original text. Used to highlight the actual words red in the
    /// live overlay without normalizing the displayed transcript.
    func highlightRanges(in text: String) -> [TextHighlightRange] {
        let located = Self.locatedTokens(in: text)
        let tokens = located.map(\.text)
        var ranges: [TextHighlightRange] = []
        var index = 0

        while index < tokens.count {
            var matchedLength = 0
            let longest = min(maxPhraseLength, tokens.count - index)
            if longest >= 2 {
                for length in stride(from: longest, through: 2, by: -1) {
                    let phrase = tokens[index..<(index + length)].joined(separator: " ")
                    if lexicon.contains(phrase) {
                        matchedLength = length
                        break
                    }
                }
            }

            if matchedLength > 0 {
                let first = located[index].range
                let last = located[index + matchedLength - 1].range
                ranges.append(TextHighlightRange(
                    location: first.location,
                    length: last.upperBound - first.location
                ))
                index += matchedLength
            } else if lexicon.contains(tokens[index]) {
                ranges.append(located[index].range)
                index += 1
            } else {
                index += 1
            }
        }
        return ranges
    }

    private struct LocatedToken {
        let text: String
        let range: TextHighlightRange
    }

    private static func locatedTokens(in text: String) -> [LocatedToken] {
        guard let regex = try? NSRegularExpression(
            pattern: "[\\p{L}\\p{N}]+(?:[-'’][\\p{L}\\p{N}]+)*"
        ) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let nsText = text as NSString
        return regex.matches(in: text, range: range).map { match in
            let raw = nsText.substring(with: match.range)
            return LocatedToken(
                text: FillerLexicon.normalize(raw),
                range: TextHighlightRange(
                    location: match.range.location,
                    length: match.range.length
                )
            )
        }
    }
}
