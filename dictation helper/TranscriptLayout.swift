//
//  TranscriptLayout.swift
//  dictation helper
//
//  One-line capsule width/offset/caret formulas from the UI v2 plan. The real
//  text is measured with Core Text using the same system font as the view.
//

import AppKit
import CoreGraphics
import CoreText
import Foundation

nonisolated enum TranscriptMetrics {
    static let font = NSFont.systemFont(ofSize: DictationStyle.textFontSize, weight: .regular)

    /// Advance width of a single line in the overlay font.
    static func width(of text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .kern: 0,
            ]
        )
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return CGFloat(width)
    }
}

/// A UTF-16 range in the raw transcript text sent to the overlay. Sanitizing
/// the text to a single line rebases these ranges into the displayed text.
nonisolated struct TextHighlightRange: Equatable, Sendable {
    let location: Int
    let length: Int

    var upperBound: Int { location + length }

    func shifted(by offset: Int) -> TextHighlightRange {
        TextHighlightRange(location: location + offset, length: length)
    }
}

/// Sanitized text used only for the overlay. The original model/history text
/// is never mutated: newlines and tabs become spaces for the single line.
nonisolated enum TranscriptDisplay {
    nonisolated struct Sanitized: Equatable, Sendable {
        let text: String
        let highlightRanges: [Range<Int>]
    }

    static func sanitize(_ raw: String) -> String {
        sanitize(raw, highlights: []).text
    }

    /// Sanitizes the single-line overlay text and maps UTF-16 highlight ranges
    /// from the raw string into the sanitized string. CRLF, control whitespace
    /// and trimming are accounted for, so ranges stay aligned for every locale.
    static func sanitize(
        _ raw: String,
        highlights: [TextHighlightRange]
    ) -> Sanitized {
        var output = ""
        var rawToOutput: [Int: Int] = [:]
        var rawOffset = 0
        var outputOffset = 0
        for character in raw {
            rawToOutput[rawOffset] = outputOffset
            let mapped: Character
            switch character {
            case "\r\n", "\r", "\n", "\t":
                mapped = " "
            default:
                mapped = character
            }
            output.append(mapped)
            rawOffset += character.utf16.count
            outputOffset += mapped.utf16.count
        }
        rawToOutput[rawOffset] = outputOffset

        let whitespace = CharacterSet.whitespacesAndNewlines
        var start = output.startIndex
        while start < output.endIndex,
              output[start].unicodeScalars.allSatisfy({ whitespace.contains($0) }) {
            start = output.index(after: start)
        }
        var end = output.endIndex
        while end > start {
            let previous = output.index(before: end)
            guard output[previous].unicodeScalars.allSatisfy({ whitespace.contains($0) }) else {
                break
            }
            end = previous
        }

        let trimmedPrefixUTF16 = String(output[..<start]).utf16.count
        let text = String(output[start..<end])
        let textUTF16 = text.utf16.count

        var mappedRanges: [Range<Int>] = []
        for highlight in highlights {
            guard highlight.location >= 0, highlight.length > 0 else { continue }
            let rawEnd = highlight.location + highlight.length
            guard let mappedStart = rawToOutput[highlight.location],
                  let mappedEnd = rawToOutput[rawEnd] else {
                continue
            }
            let lower = max(mappedStart, trimmedPrefixUTF16)
            let upper = min(mappedEnd, trimmedPrefixUTF16 + textUTF16)
            guard upper > lower else { continue }
            mappedRanges.append(
                (lower - trimmedPrefixUTF16)..<(upper - trimmedPrefixUTF16)
            )
        }
        mappedRanges.sort { lhs, rhs in
            if lhs.lowerBound != rhs.lowerBound {
                return lhs.lowerBound < rhs.lowerBound
            }
            return lhs.upperBound < rhs.upperBound
        }
        var merged: [Range<Int>] = []
        for range in mappedRanges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return Sanitized(text: text, highlightRanges: merged)
    }
}

struct TranscriptDisplaySlice: Equatable {
    let text: String
    let originX: CGFloat
    let width: CGFloat
    /// UTF-16 offset of this suffix inside the full sanitized text. Used to
    /// rebase word highlights into the rendered suffix without re-measuring.
    let utf16Start: Int
}

/// Target layout of the capsule for the current session.
struct TranscriptLayout: Equatable {
    private(set) var text = ""
    private(set) var textWidth: CGFloat = 0
    private(set) var width: CGFloat = 0
    private(set) var offset: CGFloat = 0
    private(set) var caretX: CGFloat = DictationStyle.capsulePadding
    private(set) var maskEnabled = false
    private(set) var isVisible = false

    // Cached grapheme-safe suffix for the current hypothesis and geometry.
    // Snapshots animate only position/opacity/caret and reuse this slice, so
    // no Core Text measurement happens per frame.
    private var cachedSlice = TranscriptDisplaySlice(
        text: "",
        originX: DictationStyle.capsulePadding,
        width: 0,
        utf16Start: 0
    )
    private var sliceExtraWidth: CGFloat = 0

    var usableWidth: CGFloat {
        max(0, width - DictationStyle.capsuleTextChrome)
    }

    mutating func reset() {
        text = ""
        textWidth = 0
        width = 0
        offset = 0
        caretX = DictationStyle.capsulePadding
        maskEnabled = false
        isVisible = false
        cachedSlice = TranscriptDisplaySlice(
            text: "",
            originX: DictationStyle.capsulePadding,
            width: 0,
            utf16Start: 0
        )
        sliceExtraWidth = 0
    }

    /// Applies a new full hypothesis. Returns true when the visible text
    /// changed or the capsule appeared. An empty intermediate string never
    /// clears already visible text; an explicit final empty outcome is
    /// handled by the session state instead.
    @discardableResult
    mutating func update(rawText: String, measure: (String) -> CGFloat = TranscriptMetrics.width) -> Bool {
        update(sanitizedText: TranscriptDisplay.sanitize(rawText), measure: measure)
    }

    @discardableResult
    mutating func update(sanitizedText clean: String, measure: (String) -> CGFloat) -> Bool {
        guard !clean.isEmpty else { return false }

        let measured = max(0, measure(clean))
        let candidate = ceil(measured) + DictationStyle.capsuleTextChrome
        let nextWidth = min(
            DictationStyle.maxCapsuleWidth,
            max(
                DictationStyle.minCapsuleWidth,
                width,
                candidate
            )
        )

        let changed = !isVisible || text != clean
        text = clean
        textWidth = measured
        width = nextWidth
        let usable = max(0, nextWidth - DictationStyle.capsuleTextChrome)
        offset = max(0, measured - usable)
        caretX = DictationStyle.capsulePadding + measured - offset + DictationStyle.caretGap
        maskEnabled = offset > 0
        isVisible = true
        rebuildSlice(extraWidth: 0, measure: measure)
        return changed
    }

    /// Replaces the line with a different fixed text (for the error state)
    /// without touching the original hypothesis.
    mutating func showStatus(
        _ statusText: String,
        measure: (String) -> CGFloat = TranscriptMetrics.width
    ) {
        let clean = TranscriptDisplay.sanitize(statusText)
        guard !clean.isEmpty else { return }
        let measured = max(0, measure(clean))
        let candidate = ceil(measured) + DictationStyle.capsuleTextChrome
        text = clean
        textWidth = measured
        // The error line still respects the session width rule.
        width = min(
            DictationStyle.maxCapsuleWidth,
            max(DictationStyle.minCapsuleWidth, width, candidate)
        )
        let usable = max(0, width - DictationStyle.capsuleTextChrome)
        offset = max(0, measured - usable)
        caretX = DictationStyle.capsulePadding + measured - offset + DictationStyle.caretGap
        maskEnabled = offset > 0
        isVisible = true
        rebuildSlice(extraWidth: 0, measure: measure)
    }

    /// The slice must contain enough characters for the whole scroll
    /// animation. When offset grows from its previous value, widen the suffix
    /// once per hypothesis instead of measuring during animation frames.
    mutating func prepareSlice(
        extraWidth: CGFloat,
        measure: (String) -> CGFloat = TranscriptMetrics.width
    ) {
        guard isVisible else { return }
        let requested = max(0, extraWidth)
        guard requested > sliceExtraWidth + 0.5 else { return }
        rebuildSlice(extraWidth: requested, measure: measure)
    }

    private mutating func rebuildSlice(
        extraWidth: CGFloat,
        measure: (String) -> CGFloat
    ) {
        sliceExtraWidth = max(0, extraWidth)
        guard isVisible else {
            cachedSlice = TranscriptDisplaySlice(
                text: "",
                originX: DictationStyle.capsulePadding,
                width: 0,
                utf16Start: 0
            )
            return
        }
        guard offset > 0 else {
            cachedSlice = TranscriptDisplaySlice(
                text: text,
                originX: DictationStyle.capsulePadding,
                width: textWidth,
                utf16Start: 0
            )
            return
        }

        let characters = Array(text)
        // A little extra slack keeps partial glyphs and the 14 pt mask
        // readable without building a texture for the whole document.
        let target: CGFloat = usableWidth
            + DictationStyle.maskWidth
            + DictationStyle.textFontSize * 1.5
            + sliceExtraWidth
        var low = 0
        var high = characters.count
        while low < high {
            let mid = (low + high) / 2
            let suffix = String(characters[mid...])
            if measure(suffix) >= target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let start = min(max(low - 1, 0), characters.count - 1)
        let suffix = String(characters[start...])
        let suffixWidth = measure(suffix)
        let rightEdge = DictationStyle.capsulePadding + textWidth - offset
        cachedSlice = TranscriptDisplaySlice(
            text: suffix,
            originX: rightEdge - suffixWidth,
            width: suffixWidth,
            utf16Start: text.utf16.count - suffix.utf16.count
        )
    }

    /// Returns the cached grapheme-safe suffix. `measure` is accepted for
    /// source compatibility but is never called from frame snapshots.
    func displaySlice(measure: (String) -> CGFloat = TranscriptMetrics.width) -> TranscriptDisplaySlice {
        _ = measure
        return cachedSlice
    }
}

/// CPU twin of the orb wave formula, shared by the Canvas fallback and the
/// unit tests for O08.
nonisolated enum OrbWave {
    static func phase(elapsed: Double) -> Double {
        guard elapsed.isFinite else { return 0 }
        return 2 * Double.pi * elapsed / DictationStyle.waveCycleSeconds
    }

    /// Vertical deflection in points from the centre, positive is up.
    static func deflection(
        x: CGFloat,
        level: Float,
        elapsed: Double,
        phaseOffset: Double = 0,
        relativeAmplitude: CGFloat = 1
    ) -> CGFloat {
        let clampedX = min(max(x, -1), 1)
        let envelope = pow(1 - clampedX * clampedX, 2)
        let phaseValue = phase(elapsed: elapsed) + phaseOffset + Double(DictationStyle.waveFrequency * clampedX)
        return DictationStyle.waveAmplitude(level: level)
            * relativeAmplitude
            * envelope
            * CGFloat(cos(phaseValue))
    }

    static func centreAmplitude(level: Float) -> CGFloat {
        DictationStyle.waveAmplitude(level: level)
    }
}
