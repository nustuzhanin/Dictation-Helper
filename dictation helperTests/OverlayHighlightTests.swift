//
//  OverlayHighlightTests.swift
//  dictation helperTests
//
//  Red word highlighting in the text capsule: sanitizer range mapping,
//  scroll-slice rebasing, and rendering without highlighting the orb.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Overlay word highlights")
struct OverlayHighlightTests {
    @Test("Sanitizer maps UTF-16 ranges through tabs, CRLF, trimming and emoji")
    func sanitizeMapsRanges() {
        let raw = "  Ну, вот\tкороче!\r\n🙂  "
        let nu = TextHighlightRange(location: 2, length: 7)
        let koroche = TextHighlightRange(location: 10, length: 6)
        let emoji = TextHighlightRange(location: 19, length: 2)
        let leadingSpace = TextHighlightRange(location: 0, length: 1)

        let sanitized = TranscriptDisplay.sanitize(
            raw,
            highlights: [leadingSpace, nu, koroche, emoji]
        )

        #expect(sanitized.text == "Ну, вот короче! 🙂")
        #expect(TranscriptDisplay.sanitize(raw) == sanitized.text)
        #expect(
            highlightedSubstrings(in: sanitized.text, ranges: sanitized.highlightRanges)
                == ["Ну, вот", "короче", "🙂"]
        )

        let crlf = TranscriptDisplay.sanitize(
            "А\r\nб",
            highlights: [TextHighlightRange(location: 3, length: 1)]
        )
        #expect(crlf.text == "А б")
        #expect(highlightedSubstrings(in: crlf.text, ranges: crlf.highlightRanges) == ["б"])
    }

    @Test("Scrolled capsule rebases word highlights and highlight-only updates do not re-measure")
    func scrolledHighlightsAndNoRemeasure() {
        var state = DictationOverlayState()
        var measurements = 0
        let measure: (String) -> CGFloat = { text in
            measurements += 1
            return CGFloat(text.count) * 12
        }
        let id = UUID()
        state.start(id: id, at: 0, measure: measure)
        let text = "Ну " + String(repeating: "слово ", count: 20) + "короче"
        let nsText = text as NSString
        let korocheRange = nsText.range(of: "короче")
        #expect(korocheRange.location != NSNotFound)

        let changed = state.updateText(
            id: id,
            revision: 1,
            rawText: text,
            highlights: [
                TextHighlightRange(location: korocheRange.location, length: korocheRange.length)
            ],
            at: 0.1,
            measure: measure
        )
        #expect(changed)
        let before = state.snapshot(at: 0.5, level: 0.3, measure: measure)
        #expect(before.capsuleMaskEnabled)
        #expect(
            highlightedSubstrings(in: before.renderText, ranges: before.highlightRanges)
                == ["короче"]
        )
        let measuredOnce = measurements

        // Same text, new word highlight: state changes, layout/cache untouched.
        let shorter = TextHighlightRange(
            location: korocheRange.location + 2,
            length: korocheRange.length - 2
        )
        let rangesChanged = state.updateText(
            id: id,
            revision: 2,
            rawText: text,
            highlights: [shorter],
            at: 0.2,
            measure: measure
        )
        #expect(rangesChanged)
        #expect(measurements == measuredOnce)
        let after = state.snapshot(at: 0.6, level: 0.3, measure: measure)
        #expect(
            highlightedSubstrings(in: after.renderText, ranges: after.highlightRanges)
                == ["роче"]
        )
        #expect(measurements == measuredOnce)

        // The same hypothesis/ranges returning again is a no-op.
        let again = state.updateText(
            id: id,
            revision: 3,
            rawText: text,
            highlights: [shorter],
            at: 0.3,
            measure: measure
        )
        #expect(!again)

        // Failure shows the error title and never carries word highlights.
        _ = state.fail(id: id, at: 0.4, title: "Ошибка", measure: measure)
        let failed = state.snapshot(at: 0.5, level: 0, measure: measure)
        #expect(failed.displayedText == "Ошибка")
        #expect(failed.highlightRanges.isEmpty)
    }

    @Test("Attributed capsule text colors only highlighted ranges red")
    func attributedStringColorsSpecificWords() throws {
        let text = "Ну вот готово"
        let highlighted = OverlayCapsuleTextStyle.attributedString(
            text: text,
            highlightRanges: [0..<2],
            baseColor: .white
        )
        let plain = OverlayCapsuleTextStyle.attributedString(
            text: text,
            highlightRanges: [],
            baseColor: .white
        )

        let redPixels = try countRedPixels(Text(highlighted).font(.system(size: 28)))
        let plainRedPixels = try countRedPixels(Text(plain).font(.system(size: 28)))
        #expect(redPixels > 0)
        #expect(plainRedPixels == 0)
    }

    @Test("Root overlay draws red words on the capsule and no red ring around the orb")
    func rootOverlayDrawsWordsNotOrbRing() throws {
        let clock = UITestClock()
        let controller = DictationOverlayController(
            panel: FakeOverlayPanel(),
            levelReader: TestAudioLevelReader(),
            scheduler: FakeOverlayScheduler(clock: clock),
            now: { clock.now }
        )
        let session = UUID()
        controller.sessionStarted(session)
        controller.textUpdated(
            session,
            revision: 1,
            text: "Ну вот",
            highlights: [TextHighlightRange(location: 0, length: 2)]
        )
        clock.advance(0.2)

        let renderer = ImageRenderer(
            content: DictationOverlayRootView(presentation: controller.presentation)
                .frame(width: DictationStyle.panelSize.width, height: DictationStyle.panelSize.height)
                .background(Color.black)
        )
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))

        // Red pixels inside the capsule where "Ну" is rendered.
        var capsuleRed = 0
        for x in 150...230 {
            for y in 50...86 {
                if isStrongRed(rep.colorAt(x: x, y: y)) {
                    capsuleRed += 1
                }
            }
        }
        #expect(capsuleRed > 0)

        // The orb rim must stay free of the filler red contour.
        var orbRed = 0
        for x in 106...116 {
            for y in 54...82 {
                if isStrongRed(rep.colorAt(x: x, y: y)) {
                    orbRed += 1
                }
            }
        }
        #expect(orbRed == 0)
    }

    private func isStrongRed(_ pixel: NSColor?) -> Bool {
        guard let pixel else { return false }
        return pixel.redComponent > pixel.greenComponent + 0.15
            && pixel.redComponent > pixel.blueComponent + 0.15
            && pixel.redComponent > 0.35
    }

    private func countRedPixels(_ content: some View) throws -> Int {
        let renderer = ImageRenderer(
            content: content
                .frame(width: 180, height: 50)
                .background(Color.black)
        )
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        var count = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                if isStrongRed(rep.colorAt(x: x, y: y)) {
                    count += 1
                }
            }
        }
        return count
    }
}
