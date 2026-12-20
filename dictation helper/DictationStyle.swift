//
//  DictationStyle.swift
//  dictation helper
//
//  Single source of truth for the compact dictation overlay from the UI v2
//  plan. All values are in points and are shared by the layout engine, the
//  panel, the renderer and the geometry tests.
//

import CoreGraphics
import Foundation

nonisolated enum DictationStyle {
    // MARK: Geometry

    static let orbDiameter: CGFloat = 44
    static let orbRadius: CGFloat = 22
    /// Halo may extend up to 5 pt beyond the disc; transparent canvas keeps it.
    static let haloExtent: CGFloat = 5
    static let orbViewSide: CGFloat = orbDiameter + haloExtent * 2 // 54
    static let gap: CGFloat = 10
    static let capsuleHeight: CGFloat = 30
    static let capsuleRadius: CGFloat = 15
    static let minCapsuleWidth: CGFloat = 48
    static let maxCapsuleWidth: CGFloat = 248
    static let capsulePadding: CGFloat = 12
    static let caretGap: CGFloat = 2
    static let caretWidth: CGFloat = 1
    static let caretHeight: CGFloat = 16
    static let maskWidth: CGFloat = 14
    static let textFontSize: CGFloat = 14
    static let errorFontWeight: CGFloat = 0.0

    /// Extra width around the text inside the capsule: two 12 pt paddings,
    /// the 2 pt gap before the caret and the 1 pt caret.
    static let capsuleTextChrome: CGFloat = 2 * capsulePadding + caretGap + caretWidth // 27

    static let canvasPadding: CGFloat = 12
    static let maxGroupWidth: CGFloat = orbDiameter + gap + maxCapsuleWidth // 302
    static let panelSize = CGSize(
        width: maxGroupWidth + 2 * canvasPadding, // 326
        height: orbDiameter + 2 * canvasPadding // 68
    )
    static let orbOrigin = CGPoint(x: canvasPadding, y: canvasPadding) // (12, 12)
    static let capsuleOrigin = CGPoint(
        x: canvasPadding + orbDiameter + gap, // 66
        y: (panelSize.height - capsuleHeight) / 2 // 19
    )
    /// Distances from the visible frame to the visible edge of the maximum
    /// group (disc + gap + widest capsule), not to the transparent panel.
    static let topEdgeGap: CGFloat = 16
    static let sideEdgeGap: CGFloat = 16
    /// Gap from the bottom of the visible frame to the bottom of the disc.
    static let bottomGap: CGFloat = 32
    static let panelBottomInset: CGFloat = bottomGap - canvasPadding // 20

    // MARK: Motion

    static let orbAppearDuration: TimeInterval = 0.12
    static let capsuleAppearDuration: TimeInterval = 0.14
    static let widthAnimationDuration: TimeInterval = 0.12
    static let processingBlendDuration: TimeInterval = 0.18
    static let processingRotationDuration: TimeInterval = 1.8
    static let insertedFlashDuration: TimeInterval = 0.10
    static let insertedFadeDuration: TimeInterval = 0.35
    static let insertedTotalDuration: TimeInterval = 0.45
    static let neutralHideDuration: TimeInterval = 0.12
    static let failedShowDuration: TimeInterval = 0.60
    static let failedFadeDuration: TimeInterval = 0.15
    static let failedTotalDuration: TimeInterval = 0.75
    static let fillerPulseRiseDuration: TimeInterval = 0.08
    static let fillerPulseFallDuration: TimeInterval = 0.22
    static let fillerPulseTotalDuration: TimeInterval = 0.30
    static let fillerPulseMinInterval: TimeInterval = 0.60
    static let fillerPulseLineWidth: CGFloat = 1.5
    static let fillerPulseTintOpacity: Double = 0.24
    static let fillerPulseReduceMotionDuration: TimeInterval = 0.30

    // MARK: Wave formula

    /// Vertical deflection in points at the centre for level 0 and 1:
    /// `(1 + 11 * L) * (1 - x^2)^2 * cos(phase + 2.3 * x)`.
    static func waveAmplitude(level: Float) -> CGFloat {
        let clamped = CGFloat(min(max(level, 0), 1))
        return 1 + 11 * clamped
    }

    static let waveFrequency: CGFloat = 2.3
    static let waveCycleSeconds: Double = 3.3
    static let waveRiseTau: Double = 0.035
    static let waveFallTau: Double = 0.180
    static let waveSilenceTimeout: Double = 0.150
}

/// Easing curves used by the overlay timeline.
nonisolated enum DictationEasing {
    /// cubic-bezier(0, 0, 0.58, 1)
    static func easeOut(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return cubicBezier(x, x1: 0, y1: 0, x2: 0.58, y2: 1)
    }

    /// cubic-bezier(0.42, 0, 0.58, 1)
    static func easeInOut(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return cubicBezier(x, x1: 0.42, y1: 0, x2: 0.58, y2: 1)
    }

    private static func cubicBezier(
        _ x: Double,
        x1: Double,
        y1: Double,
        x2: Double,
        y2: Double
    ) -> Double {
        // Newton-Raphson for t given x, then evaluate y(t). Falls back to the
        // linear approximation for degenerate control points.
        var t = x
        for _ in 0..<8 {
            let cx = 3 * x1
            let bx = 3 * (x2 - x1) - cx
            let ax = 1 - cx - bx
            let currentX = ((ax * t + bx) * t + cx) * t
            let dx = (3 * ax * t + 2 * bx) * t + cx
            guard abs(dx) > 1e-8 else { break }
            t -= (currentX - x) / dx
            t = min(max(t, 0), 1)
        }
        let cy = 3 * y1
        let by = 3 * (y2 - y1) - cy
        let ay = 1 - cy - by
        return ((ay * t + by) * t + cy) * t
    }
}
