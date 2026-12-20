//
//  OverlayCachingTests.swift
//  dictation helperTests
//
//  UI-02: after geometry settles, per-frame snapshots never re-measure text.
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Overlay transcript cache")
struct OverlayCachingTests {
    @Test("600 animation frames after geometry reuse the cached suffix with zero measurements")
    func animationFramesDoNotMeasure() {
        var state = DictationOverlayState()
        var count = 0
        let measure: (String) -> CGFloat = { text in
            count += 1
            return CGFloat(text.count) * 9
        }
        let id = UUID()
        state.start(id: id, at: 100, measure: measure)
        let long = String(repeating: "Длинная фраза для проверки кэша ", count: 5)
        let changed = state.updateText(id: id, revision: 1, rawText: long, at: 100.02, measure: measure)
        #expect(changed)
        let measurementsAfterUpdate = count
        #expect(measurementsAfterUpdate > 0)

        var last: OverlaySnapshot?
        for frame in 0..<600 {
            let now = 100.03 + Double(frame) / 60.0
            let snapshot = state.snapshot(at: now, level: 0.3, measure: measure)
            if let last {
                #expect(snapshot.displayedText == last.displayedText)
                #expect(snapshot.renderText == last.renderText)
            }
            last = snapshot
        }

        #expect(count == measurementsAfterUpdate)
        let final = state.snapshot(at: 120, level: 0.3, measure: measure)
        #expect(!final.renderText.isEmpty)
        #expect(long.replacingOccurrences(of: "\n", with: " ").contains(final.renderText))
    }

    @Test("Measurements happen only when the hypothesis or its parameters change")
    func onlyHypothesisChangesMeasure() {
        var state = DictationOverlayState()
        var count = 0
        let measure: (String) -> CGFloat = { text in
            count += 1
            return CGFloat(text.count) * 10
        }
        let id = UUID()
        state.start(id: id, at: 100, measure: measure)
        _ = state.updateText(id: id, revision: 1, rawText: "Первый вариант", at: 100.02, measure: measure)
        let first = count
        _ = state.snapshot(at: 100.5, level: 0, measure: measure)
        _ = state.snapshot(at: 100.75, level: 0, measure: measure)
        #expect(count == first)

        // Correcting the last word is a new hypothesis and re-measures once.
        _ = state.updateText(id: id, revision: 2, rawText: "Первый вариантик", at: 101.0, measure: measure)
        let second = count
        #expect(second > first)
        _ = state.snapshot(at: 101.3, level: 0, measure: measure)
        _ = state.snapshot(at: 101.6, level: 0, measure: measure)
        #expect(count == second)

        // Shrinking text and repeating a word both invalidate the slice.
        _ = state.updateText(id: id, revision: 3, rawText: "Первый", at: 102.0, measure: measure)
        let third = count
        _ = state.updateText(id: id, revision: 4, rawText: "Первый Первый", at: 102.5, measure: measure)
        #expect(count > third)
    }

    @Test("Grapheme-safe suffix handles emoji, accents, RU, EN and line breaks")
    func graphemeSafeSuffix() {
        var state = DictationOverlayState()
        let id = UUID()
        state.start(id: id, at: 0)
        let family = "👨‍👩‍👧‍👦"
        let text = "EN text\n" + String(repeating: family, count: 24) + " ёлка\nПривет"
        _ = state.updateText(id: id, revision: 1, rawText: text, at: 0.02)
        let snapshot = state.snapshot(at: 0.5, level: 0)

        #expect(snapshot.displayedText.contains("\n") == false)
        #expect(snapshot.displayedText.hasPrefix("EN text "))
        #expect(!snapshot.renderText.isEmpty)
        #expect(snapshot.displayedText.hasSuffix(snapshot.renderText))
        #expect(!snapshot.renderText.contains("\u{FFFD}"))
        // The rendered suffix must be a sequence of valid Characters (no split
        // inside a family emoji or combining sequence).
        let lastScalar = snapshot.renderText.unicodeScalars.last
        #expect(lastScalar?.properties.isEmojiPresentation == true || snapshot.renderText.hasSuffix("Привет"))
    }

    @Test("Error status text is re-measured when the interface language changes")
    func errorTextLanguageChange() {
        var state = DictationOverlayState()
        var count = 0
        let measure: (String) -> CGFloat = { text in
            count += 1
            return CGFloat(text.count) * 8
        }
        let id = UUID()
        state.start(id: id, at: 0, measure: measure)
        _ = state.updateText(id: id, revision: 1, rawText: "Текст", at: 0.1, measure: measure)
        _ = state.fail(id: id, at: 0.2, title: "Ошибка", measure: measure)
        let afterFailure = count
        _ = state.snapshot(at: 0.3, level: 0, measure: measure)
        _ = state.snapshot(at: 0.4, level: 0, measure: measure)
        #expect(count == afterFailure)

        state.updateFailureTitle("Error", measure: measure)
        #expect(count > afterFailure)
        let snapshot = state.snapshot(at: 0.4, level: 0, measure: measure)
        #expect(snapshot.displayedText == "Error")
    }
}
