//
//  DictationOverlayState.swift
//  dictation helper
//
//  Pure, manual-clock state machine for the compact dictation overlay. All
//  animation and geometry checks (O01–O14) run against this type without a
//  window, microphone or real time.
//

import Foundation
import CoreGraphics

enum OverlayPhase: Equatable {
    case hidden
    case listening
    case processing
    case inserted
    case failed
    case dismissing
}

struct OverlaySnapshot: Equatable {
    let phase: OverlayPhase
    let orbOpacity: Double
    let orbPhaseAge: Double
    let orbElapsed: Double
    let orbLevel: Double
    let processingMix: Double
    let insertedFlash: Double
    let failedMix: Double
    let fillerPulse: Double

    let capsuleVisible: Bool
    let capsuleOpacity: Double
    let capsuleRevealProgress: Double
    let capsuleWidth: CGFloat
    let capsuleOffset: CGFloat
    let capsuleMaskEnabled: Bool
    let displayedText: String
    let renderText: String
    /// UTF-16 ranges of disfluent words inside `renderText`.
    let highlightRanges: [Range<Int>]
    let textOriginX: CGFloat
    let textWidth: CGFloat
    let caretVisible: Bool
    let caretX: CGFloat

    static let hidden = OverlaySnapshot(
        phase: .hidden,
        orbOpacity: 0,
        orbPhaseAge: 0,
        orbElapsed: 0,
        orbLevel: 0,
        processingMix: 0,
        insertedFlash: 0,
        failedMix: 0,
        fillerPulse: 0,
        capsuleVisible: false,
        capsuleOpacity: 0,
        capsuleRevealProgress: 0,
        capsuleWidth: 0,
        capsuleOffset: 0,
        capsuleMaskEnabled: false,
        displayedText: "",
        renderText: "",
        highlightRanges: [],
        textOriginX: DictationStyle.capsulePadding,
        textWidth: 0,
        caretVisible: false,
        caretX: DictationStyle.capsulePadding
    )
}

struct DictationOverlayState {
    private(set) var sessionID: UUID?
    private(set) var phase: OverlayPhase = .hidden
    private(set) var phaseStartedAt: Double = 0
    private(set) var sessionStartedAt: Double = 0
    private(set) var lastRevision: Int = 0
    private(set) var layout = TranscriptLayout()
    private(set) var firstTextAt: Double?
    private(set) var failureTitle: String?
    private(set) var lastFillerPulseAt: Double?
    private(set) var lastFillerSegmentID: Int?
    /// UTF-16 ranges of highlighted words in the sanitized `layout.text`.
    private(set) var highlightRanges: [Range<Int>] = []

    private(set) var lastUpdateAt: Double = 0

    // Width/offset animation from the previous displayed values to layout.
    private var widthFrom: CGFloat = 0
    private var offsetFrom: CGFloat = 0
    private var widthTo: CGFloat = 0
    private var offsetTo: CGFloat = 0
    private var widthAnimStart: Double = 0
    private var widthAnimDuration: Double = DictationStyle.widthAnimationDuration

    var isVisible: Bool {
        phase != .hidden && sessionID != nil
    }

    var hasText: Bool {
        layout.isVisible
    }

    // MARK: Events

    mutating func start(id: UUID, at now: Double, measure: (String) -> CGFloat = TranscriptMetrics.width) {
        _ = measure
        sessionID = id
        phase = .listening
        sessionStartedAt = now
        phaseStartedAt = now
        lastRevision = 0
        layout.reset()
        firstTextAt = nil
        failureTitle = nil
        lastFillerPulseAt = nil
        lastFillerSegmentID = nil
        highlightRanges = []
        lastUpdateAt = now
        widthFrom = 0
        offsetFrom = 0
        widthTo = 0
        offsetTo = 0
        widthAnimStart = now
        widthAnimDuration = DictationStyle.widthAnimationDuration
    }

    /// Applies a full hypothesis revision. Returns true when an accepted
    /// revision changed the visible line (or appeared for the first time).
    @discardableResult
    mutating func updateText(
        id: UUID,
        revision: Int,
        rawText: String,
        highlights: [TextHighlightRange] = [],
        at now: Double,
        measure: (String) -> CGFloat = TranscriptMetrics.width
    ) -> Bool {
        guard sessionID == id, phase == .listening || phase == .processing else {
            return false
        }
        guard revision > lastRevision else { return false }
        lastRevision = revision
        lastUpdateAt = now

        let sanitized = TranscriptDisplay.sanitize(rawText, highlights: highlights)
        // An empty intermediate hypothesis never clears text that already
        // appeared. A genuinely empty final result is a neutral outcome.
        guard !sanitized.text.isEmpty else { return false }

        let rangesChanged = highlightRanges != sanitized.highlightRanges
        let wasVisible = layout.isVisible
        let textChanged = !wasVisible || layout.text != sanitized.text
        let previousWidth = displayedWidth(at: now)
        let previousOffset = displayedOffset(at: now)
        highlightRanges = sanitized.highlightRanges
        let changed = textChanged
            ? layout.update(sanitizedText: sanitized.text, measure: measure)
            : false
        guard changed || rangesChanged else { return false }
        if changed {
            widthFrom = wasVisible ? previousWidth : 0
            widthTo = layout.width
            offsetTo = layout.offset
            // A jump larger than the visible text width should show the new tail
            // immediately instead of scrolling old letters across the capsule.
            if !wasVisible || abs(layout.offset - previousOffset) > max(layout.usableWidth, 1) {
                offsetFrom = layout.offset
            } else {
                offsetFrom = previousOffset
            }
            widthAnimStart = now
            if wasVisible {
                widthAnimDuration = DictationStyle.widthAnimationDuration
            } else {
                firstTextAt = now
                widthAnimDuration = DictationStyle.capsuleAppearDuration
            }
            layout.prepareSlice(
                extraWidth: max(0, layout.offset - offsetFrom),
                measure: measure
            )
        }
        return true
    }

    mutating func beginProcessing(id: UUID, at now: Double) -> Bool {
        guard sessionID == id, phase == .listening else { return false }
        phase = .processing
        phaseStartedAt = now
        lastUpdateAt = now
        // The caret disappears at the transition; the current text remains.
        return true
    }

    mutating func inserted(id: UUID, at now: Double) -> Bool {
        guard sessionID == id, phase == .listening || phase == .processing else {
            return false
        }
        phase = .inserted
        phaseStartedAt = now
        lastUpdateAt = now
        return true
    }

    mutating func finishNeutral(id: UUID, at now: Double) -> Bool {
        guard sessionID == id, phase == .listening || phase == .processing else {
            return false
        }
        phase = .dismissing
        phaseStartedAt = now
        lastUpdateAt = now
        return true
    }

    mutating func cancel(id: UUID, at now: Double) -> Bool {
        finishNeutral(id: id, at: now)
    }

    mutating func fail(
        id: UUID,
        at now: Double,
        title: String,
        measure: (String) -> CGFloat = TranscriptMetrics.width
    ) -> Bool {
        guard sessionID == id, phase == .listening || phase == .processing else {
            return false
        }
        phase = .failed
        phaseStartedAt = now
        lastUpdateAt = now
        failureTitle = title
        highlightRanges = []
        let previousWidth = displayedWidth(at: now)
        layout.showStatus(title, measure: measure)
        widthFrom = layout.isVisible && firstTextAt == nil ? layout.width : previousWidth
        offsetFrom = 0
        widthTo = layout.width
        offsetTo = layout.offset
        widthAnimStart = now
        widthAnimDuration = DictationStyle.widthAnimationDuration
        if firstTextAt == nil {
            firstTextAt = now
        }
        return true
    }

    /// Re-renders the failure title after an interface-language change,
    /// invalidating the cached suffix using the new measured text.
    mutating func updateFailureTitle(
        _ title: String,
        measure: (String) -> CGFloat = TranscriptMetrics.width
    ) {
        guard phase == .failed, failureTitle != title else { return }
        failureTitle = title
        highlightRanges = []
        layout.showStatus(title, measure: measure)
        widthTo = layout.width
        offsetTo = layout.offset
    }

    /// Triggers the red pulse on the text capsule for a unique positive
    /// segment. Repeating the same segment ID or another pulse inside the
    /// 600 ms cooldown is ignored. Returns true only when a new pulse started.
    @discardableResult
    mutating func flashFiller(at now: Double, segmentID: Int? = nil) -> Bool {
        guard isVisible else { return false }
        if let segmentID, segmentID == lastFillerSegmentID { return false }
        if let lastFillerPulseAt,
           now - lastFillerPulseAt < DictationStyle.fillerPulseMinInterval - 1e-9 {
            return false
        }
        if let segmentID { lastFillerSegmentID = segmentID }
        lastFillerPulseAt = now
        return true
    }

    mutating func hide() {
        phase = .hidden
        sessionID = nil
        phaseStartedAt = 0
        sessionStartedAt = 0
        lastRevision = 0
        layout.reset()
        firstTextAt = nil
        failureTitle = nil
        lastFillerPulseAt = nil
        lastFillerSegmentID = nil
        highlightRanges = []
        lastUpdateAt = 0
        widthFrom = 0
        offsetFrom = 0
        widthTo = 0
        offsetTo = 0
        widthAnimStart = 0
    }

    // MARK: Frame evaluation

    private func displayedWidth(at now: Double) -> CGFloat {
        guard layout.isVisible else { return 0 }
        if now <= widthAnimStart { return widthFrom }
        let progress = (now - widthAnimStart) / max(widthAnimDuration, 0.001)
        return widthFrom + (widthTo - widthFrom) * CGFloat(DictationEasing.easeOut(progress))
    }

    private func displayedOffset(at now: Double) -> CGFloat {
        guard layout.isVisible else { return 0 }
        if now <= widthAnimStart { return offsetFrom }
        let progress = (now - widthAnimStart) / max(widthAnimDuration, 0.001)
        return offsetFrom + (offsetTo - offsetFrom) * CGFloat(DictationEasing.easeOut(progress))
    }

    private func visibleOpacity(age: Double, duration: Double, reduceMotion: Bool) -> Double {
        if reduceMotion { return age >= 0 ? 1 : 0 }
        if age <= 0 { return 0 }
        return DictationEasing.easeOut(age / max(duration, 0.001))
    }

    private func fadeOpacity(age: Double, start: Double, duration: Double, reduceMotion: Bool) -> Double {
        if reduceMotion {
            return age < start + duration ? 1 : 0
        }
        let progress = min(max((age - start) / max(duration, 0.001), 0), 1)
        return 1 - progress
    }

    /// Snapshot for drawing at monotonic `now`. `level` is the already
    /// smoothed 0...1 level; `reduceMotion` disables rotation, flashes and
    /// interpolation as required by Q03.
    func snapshot(
        at now: Double,
        level: Float,
        reduceMotion: Bool = false,
        measure: (String) -> CGFloat = TranscriptMetrics.width
    ) -> OverlaySnapshot {
        guard isVisible else { return .hidden }

        let elapsed = max(0, now - sessionStartedAt)
        let age = max(0, now - phaseStartedAt)
        let phaseAgeForOrb = age
        var globalOpacity = 1.0
        var processingMix = 0.0
        var insertedFlash = 0.0
        var failedMix = 0.0
        var capsuleReveal = 1.0
        var caretVisible = false

        switch phase {
        case .hidden:
            return .hidden
        case .listening:
            processingMix = 0
            if let firstTextAt {
                if reduceMotion {
                    capsuleReveal = 1
                } else {
                    let progress = (now - firstTextAt) / DictationStyle.capsuleAppearDuration
                    capsuleReveal = DictationEasing.easeOut(min(max(progress, 0), 1))
                }
            }
            caretVisible = layout.isVisible && capsuleReveal > 0
        case .processing:
            let progress = reduceMotion ? 1 : min(max(age / DictationStyle.processingBlendDuration, 0), 1)
            processingMix = DictationEasing.easeInOut(progress)
            capsuleReveal = 1
            caretVisible = false
        case .inserted:
            processingMix = 1
            if reduceMotion {
                insertedFlash = 0
                globalOpacity = age < DictationStyle.insertedTotalDuration ? 1 : 0
            } else {
                insertedFlash = 1 - smoothstep(0, DictationStyle.insertedFlashDuration, age)
                globalOpacity = 1 - smoothstep(
                    DictationStyle.insertedFlashDuration,
                    DictationStyle.insertedTotalDuration,
                    age
                )
            }
            capsuleReveal = 1
        case .failed:
            processingMix = 0
            failedMix = 1
            if reduceMotion {
                globalOpacity = age < DictationStyle.failedTotalDuration ? 1 : 0
            } else {
                globalOpacity = 1 - smoothstep(
                    DictationStyle.failedShowDuration,
                    DictationStyle.failedTotalDuration,
                    age
                )
            }
            capsuleReveal = 1
        case .dismissing:
            if reduceMotion {
                globalOpacity = age < DictationStyle.neutralHideDuration ? 1 : 0
            } else {
                globalOpacity = 1 - DictationEasing.easeOut(
                    min(max(age / DictationStyle.neutralHideDuration, 0), 1)
                )
            }
            capsuleReveal = 1
        }

        let orbAppear = visibleOpacity(
            age: now - sessionStartedAt,
            duration: DictationStyle.orbAppearDuration,
            reduceMotion: reduceMotion
        )
        let orbOpacity = max(0, min(1, globalOpacity * orbAppear))

        let displayedWidth = reduceMotion ? layout.width : displayedWidth(at: now)
        let displayedOffset = reduceMotion ? layout.offset : displayedOffset(at: now)
        let masked = layout.isVisible && displayedOffset > 0.5
        let slice = layout.displaySlice(measure: measure)
        // The slice was measured once for the hypothesis; per-frame animation
        // only shifts its base coordinate, opacity and caret.
        let textOriginX = slice.originX + (layout.offset - displayedOffset)
        let caretX = DictationStyle.capsulePadding + layout.textWidth - displayedOffset + DictationStyle.caretGap
        let renderedHighlights = Self.renderedHighlights(
            from: highlightRanges,
            slice: slice
        )

        let capsuleOpacity: Double
        if layout.isVisible {
            if phase == .listening, let firstTextAt {
                if reduceMotion {
                    capsuleOpacity = 1
                } else {
                    let progress = (now - firstTextAt) / DictationStyle.capsuleAppearDuration
                    capsuleOpacity = DictationEasing.easeOut(min(max(progress, 0), 1)) * globalOpacity
                }
            } else {
                capsuleOpacity = globalOpacity
            }
        } else {
            capsuleOpacity = 0
        }

        var fillerPulse = 0.0
        if let lastFillerPulseAt {
            let age = now - lastFillerPulseAt
            if reduceMotion {
                if age >= 0, age < DictationStyle.fillerPulseReduceMotionDuration - 1e-9 {
                    fillerPulse = 1
                }
            } else if age >= 0, age < DictationStyle.fillerPulseTotalDuration - 1e-9 {
                if age < DictationStyle.fillerPulseRiseDuration {
                    fillerPulse = DictationEasing.easeOut(age / DictationStyle.fillerPulseRiseDuration)
                } else {
                    let fallProgress = (age - DictationStyle.fillerPulseRiseDuration)
                        / DictationStyle.fillerPulseFallDuration
                    fillerPulse = max(0, 1 - DictationEasing.easeInOut(fallProgress))
                }
                if fillerPulse < 1e-9 { fillerPulse = 0 }
            }
        }

        return OverlaySnapshot(
            phase: phase,
            orbOpacity: orbOpacity,
            orbPhaseAge: phaseAgeForOrb,
            orbElapsed: elapsed,
            orbLevel: Double(min(max(level, 0), 1)),
            processingMix: processingMix,
            insertedFlash: insertedFlash,
            failedMix: failedMix,
            fillerPulse: fillerPulse,
            capsuleVisible: layout.isVisible && capsuleOpacity > 0,
            capsuleOpacity: capsuleOpacity,
            capsuleRevealProgress: capsuleReveal,
            capsuleWidth: max(0, displayedWidth),
            capsuleOffset: max(0, displayedOffset),
            capsuleMaskEnabled: masked,
            displayedText: layout.text,
            renderText: slice.text,
            highlightRanges: renderedHighlights,
            textOriginX: textOriginX,
            textWidth: slice.width,
            caretVisible: caretVisible && globalOpacity > 0,
            caretX: caretX
        )
    }

    /// Rebase UTF-16 highlight ranges from the full sanitized line into the
    /// rendered suffix slice used by the capsule.
    private static func renderedHighlights(
        from ranges: [Range<Int>],
        slice: TranscriptDisplaySlice
    ) -> [Range<Int>] {
        guard !ranges.isEmpty, !slice.text.isEmpty else { return [] }
        let sliceStart = slice.utf16Start
        let sliceEnd = sliceStart + slice.text.utf16.count
        return ranges.compactMap { range in
            let lower = max(range.lowerBound, sliceStart)
            let upper = min(range.upperBound, sliceEnd)
            guard upper > lower else { return nil }
            return (lower - sliceStart)..<(upper - sliceStart)
        }
    }

    private func smoothstep(_ edge0: Double, _ edge1: Double, _ value: Double) -> Double {
        guard edge1 > edge0 else { return value >= edge1 ? 1 : 0 }
        let t = min(max((value - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
