//
//  HistorySearchTests.swift
//  dictation helperTests
//

import Testing
@testable import Dictation_Helper

@Suite("History search")
struct HistorySearchTests {
    @Test("plain collapses whitespace and trims")
    func plainCollapsesWhitespace() {
        #expect(HistorySearch.plain("  hello\n\nworld\t ") == "hello world")
    }

    @Test("plain normalizes precomposed Unicode")
    func plainNormalizesUnicode() {
        #expect(HistorySearch.plain("e\u{301}") == "é")
    }

    @Test("terms are folded, lowercased, and split")
    func termsAreFolded() {
        #expect(HistorySearch.terms(for: "  Ёлка   ПРИВЕТ ") == ["елка", "привет"])
        #expect(HistorySearch.terms(for: "   ") == [])
    }

    @Test("matches requires every term and ignores case and ё")
    func matchesAllTerms() {
        #expect(HistorySearch.matches("Пойдём в парк", terms: ["пойдем", "парк"]))
        #expect(HistorySearch.matches("Пойдём в парк", terms: ["пойдем", "лес"]) == false)
        #expect(HistorySearch.matches("anything", terms: []))
    }

    @Test("preview returns cleaned text without a query")
    func previewWithoutQuery() {
        let preview = HistorySearch.preview(for: "  hello\nworld ", terms: [])

        #expect(preview.text == "hello world")
        #expect(preview.highlight == nil)
    }

    @Test("preview shows the match with context and an ellipsis")
    func previewShowsContext() {
        let preview = HistorySearch.preview(
            for: "one two three four five six seven target end",
            terms: ["target"]
        )

        #expect(preview.text == "…six seven target end")

        let highlight = try? #require(preview.highlight)
        #expect(highlight.map { String(preview.text[$0]) } == "target")
    }

    @Test("preview keeps the highlight on the original spelling")
    func previewKeepsOriginalSpelling() {
        let preview = HistorySearch.preview(for: "Пойдём домой", terms: ["пойдем"])

        let highlight = try? #require(preview.highlight)
        #expect(highlight.map { String(preview.text[$0]) } == "Пойдём")
    }

    @Test("preview highlights the earliest matching term")
    func previewUsesEarliestTerm() {
        let preview = HistorySearch.preview(
            for: "alpha beta gamma",
            terms: ["gamma", "beta"]
        )

        let highlight = try? #require(preview.highlight)
        #expect(highlight.map { String(preview.text[$0]) } == "beta")
    }

    @Test("preview does not start in the middle of a word")
    func previewDoesNotSplitWords() {
        let preview = HistorySearch.preview(
            for: "supercalifragilisticexpialidocious target",
            terms: ["target"]
        )

        #expect(preview.text == "…target")
    }

    @Test("preview falls back to plain text when nothing matches")
    func previewWithoutMatch() {
        let preview = HistorySearch.preview(for: "hello world", terms: ["zzz"])

        #expect(preview.text == "hello world")
        #expect(preview.highlight == nil)
    }
}
