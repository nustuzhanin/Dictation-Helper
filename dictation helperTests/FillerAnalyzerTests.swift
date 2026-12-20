//
//  FillerAnalyzerTests.swift
//  dictation helperTests
//
//  Contract tests for the rule-based filler detector behind the speech
//  hygiene feature. No UI, no persistence, no clock.
//

import Foundation
import Testing
@testable import Dictation_Helper

@Suite("Filler analyzer")
struct FillerAnalyzerTests {
    private let analyzer = FillerAnalyzer()

    @Test("Russian filler words are counted")
    func russianWords() {
        let analysis = analyzer.analyze("Ну, типа, короче, я закончил")

        #expect(analysis.wordCount == 5)
        #expect(analysis.fillerCount == 3)
        #expect(analysis.counts["ну"] == 1)
        #expect(analysis.counts["типа"] == 1)
        #expect(analysis.counts["короче"] == 1)
    }

    @Test("Phrases win over their individual words and are counted once")
    func longestPhraseMatch() {
        let analysis = analyzer.analyze("Ну вот, как бы, в общем, всё готово")

        #expect(analysis.fillerCount == 3)
        #expect(analysis.counts["ну вот"] == 1)
        #expect(analysis.counts["как бы"] == 1)
        #expect(analysis.counts["в общем"] == 1)
        #expect(analysis.counts["ну"] == nil)
        #expect(analysis.counts["вот"] == nil)
    }

    @Test("English fillers and phrases are counted")
    func englishFillers() {
        let analysis = analyzer.analyze("So, you know, it is basically fine")

        #expect(analysis.counts["so"] == 1)
        #expect(analysis.counts["you know"] == 1)
        #expect(analysis.counts["basically"] == 1)
        #expect(analysis.counts["you"] == nil)
        #expect(analysis.fillerCount == 3)
    }

    @Test("Long phrases up to six words are matched as one entry")
    func longPhraseMatch() {
        let analysis = analyzer.analyze("At the end of the day, it is fine")

        #expect(analysis.counts["at the end of the day"] == 1)
        #expect(analysis.counts["at"] == nil)
        #expect(analysis.counts["the"] == nil)
        #expect(analysis.fillerCount == 1)
    }

    @Test("Matching ignores case, punctuation and ё")
    func normalization() {
        let analysis = analyzer.analyze("ВОТ... Типа — «короче»! Ещё раз")

        #expect(analysis.counts["вот"] == 1)
        #expect(analysis.counts["типа"] == 1)
        #expect(analysis.counts["короче"] == 1)
        #expect(analysis.counts["еще"] == nil)
        #expect(analysis.wordCount == 5)
    }

    @Test("Ordinary words are not treated as fillers")
    func avoidsFalsePositives() {
        let analysis = analyzer.analyze("Слово и дело, факт и смысл")

        #expect(analysis.fillerCount == 0)
        #expect(analysis.counts.isEmpty)
        #expect(analysis.wordCount == 6)
    }

    @Test("Rate is normalized per 100 words")
    func ratePerHundredWords() {
        let analysis = analyzer.analyze(
            "ну вот один два три четыре пять шесть семь восемь"
        )

        #expect(analysis.wordCount == 10)
        #expect(analysis.fillerCount == 1)
        #expect(abs(analysis.ratePer100Words - 10) < 0.0001)
    }

    @Test("Empty text produces an empty analysis")
    func emptyText() {
        let analysis = analyzer.analyze("   \n")

        #expect(analysis.wordCount == 0)
        #expect(analysis.fillerCount == 0)
        #expect(analysis.ratePer100Words == 0)
        #expect(analysis.sortedCounts.isEmpty)
    }

    @Test("Highlight ranges point at the original words, including phrases and punctuation")
    func highlightRanges() {
        let text = "Ну, вот — короче! Ещё раз"
        let ranges = analyzer.highlightRanges(in: text)

        #expect(text == "Ну, вот — короче! Ещё раз")
        #expect(highlightedSubstrings(in: text, ranges: ranges) == ["Ну, вот", "короче"])
    }

    @Test("Highlight ranges keep UTF-16 offsets across emoji and newlines")
    func highlightRangesUnicode() {
        let text = "🙂  Ну, вот\nкороче"
        let ranges = analyzer.highlightRanges(in: text)

        #expect(highlightedSubstrings(in: text, ranges: ranges) == ["Ну, вот", "короче"])
    }

    @Test("Custom lexicon replaces the curated dictionary")
    func customLexicon() {
        let custom = FillerAnalyzer(lexicon: ["слово"], maxPhraseLength: 2)
        let analysis = custom.analyze("Ну вот слово и слово")

        #expect(analysis.fillerCount == 2)
        #expect(analysis.counts["слово"] == 2)
        #expect(analysis.counts["ну"] == nil)
    }
}
