//
//  DictationOverlayView.swift
//  dictation helper
//
//  Root overlay drawing: independent 44 pt orb and one-line text capsule on
//  a transparent 326×68 canvas. Only the capsule receives the popover
//  material and shadow; the orb sits directly on the desktop with its halo.
//

import AppKit
import SwiftUI

struct DictationOverlayRootView: View {
    @ObservedObject var presentation: DictationOverlayPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        TimelineView(.animation(minimumInterval: presentation.preferredFrameInterval)) { _ in
            overlay
        }
    }

    private var overlay: some View {
        let snapshot = presentation.renderSnapshot(reduceMotion: reduceMotion)
        let texts = Texts(language: presentation.language)

        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(
                    width: DictationStyle.panelSize.width,
                    height: DictationStyle.panelSize.height
                )

            DictationOrbView(
                snapshot: snapshot,
                reduceMotion: reduceMotion
            )
            .frame(width: DictationStyle.orbViewSide, height: DictationStyle.orbViewSide)
            .offset(
                x: DictationStyle.orbOrigin.x - DictationStyle.haloExtent,
                y: DictationStyle.orbOrigin.y - DictationStyle.haloExtent
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(orbAccessibilityLabel(texts: texts))
            .accessibilityIdentifier(AXID.Overlay.orb)
            .accessibilityHidden(!snapshot.capsuleVisible && snapshot.orbOpacity <= 0.001)

            if snapshot.capsuleVisible {
                OverlayCapsuleView(
                    snapshot: snapshot,
                    colorScheme: colorScheme,
                    increaseContrast: colorSchemeContrast == .increased,
                    reduceTransparency: reduceTransparency
                )
                .frame(width: snapshot.capsuleWidth, height: DictationStyle.capsuleHeight)
                .offset(
                    x: DictationStyle.capsuleOrigin.x,
                    y: DictationStyle.capsuleOrigin.y
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    snapshot.displayedText.isEmpty ? orbAccessibilityLabel(texts: texts) : snapshot.displayedText
                )
                .accessibilityIdentifier(AXID.Overlay.text)
            }
        }
        .frame(
            width: DictationStyle.panelSize.width,
            height: DictationStyle.panelSize.height,
            alignment: .topLeading
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AXID.Overlay.root)
    }

    private func orbAccessibilityLabel(texts: Texts) -> String {
        switch presentation.state.phase {
        case .listening:
            return texts.dictationAccessibilityListening
        case .processing:
            return texts.transcribing
        case .inserted:
            return texts.dictationInserted
        case .failed:
            return texts.dictationErrorTitle
        case .dismissing, .hidden:
            return texts.dictationAccessibilityListening
        }
    }
}

private struct OverlayCapsuleView: View {
    let snapshot: OverlaySnapshot
    let colorScheme: ColorScheme
    let increaseContrast: Bool
    let reduceTransparency: Bool

    private var isFailed: Bool {
        snapshot.phase == .failed && snapshot.failedMix > 0.001
    }

    private var borderColor: Color {
        if isFailed {
            return Color(nsColor: .systemOrange)
        }
        return Color.white.opacity(colorScheme == .dark ? 0.18 : 0.50)
    }

    private var borderWidth: CGFloat {
        isFailed ? 1.4 : (increaseContrast ? 1.5 : 1)
    }

    private var shadowColor: Color {
        .black.opacity(colorScheme == .dark ? 0.28 : 0.14)
    }

    var body: some View {
        let capsule = capsuleContent
        if snapshot.capsuleRevealProgress < 0.999 {
            // Reveal only the first 140 ms: the mask is applied before the
            // shadow so it can never clip the shadow into a rectangle.
            capsule
                .mask(alignment: .leading) {
                    Rectangle()
                        .frame(
                            width: max(0, snapshot.capsuleWidth * snapshot.capsuleRevealProgress),
                            height: DictationStyle.capsuleHeight
                        )
                        .frame(
                            width: snapshot.capsuleWidth,
                            height: DictationStyle.capsuleHeight,
                            alignment: .leading
                        )
                }
                .compositingGroup()
                .shadow(color: shadowColor, radius: 6, x: 0, y: 2)
                .opacity(snapshot.capsuleOpacity)
        } else {
            capsule
                .compositingGroup()
                .shadow(color: shadowColor, radius: 6, x: 0, y: 2)
                .opacity(snapshot.capsuleOpacity)
        }
    }

    private var fillerPulse: Double {
        min(max(snapshot.fillerPulse, 0), 1)
    }

    private var capsuleContent: some View {
        ZStack(alignment: .topLeading) {
            capsuleBackground
            if fillerPulse > 0.001, !isFailed {
                Capsule(style: .circular)
                    .fill(
                        Color(nsColor: .systemRed)
                            .opacity(DictationStyle.fillerPulseTintOpacity * fillerPulse)
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            capsuleText
            if snapshot.caretVisible {
                Rectangle()
                    .fill(Color(nsColor: .controlAccentColor))
                    .frame(width: DictationStyle.caretWidth, height: DictationStyle.caretHeight)
                    .position(x: snapshot.caretX, y: DictationStyle.capsuleHeight / 2)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: snapshot.capsuleWidth, height: DictationStyle.capsuleHeight, alignment: .topLeading)
        .clipShape(Capsule(style: .circular))
        .overlay {
            Capsule(style: .circular)
                .strokeBorder(borderColor, lineWidth: borderWidth)
                .allowsHitTesting(false)
            if fillerPulse > 0.001, !isFailed {
                Capsule(style: .circular)
                    .strokeBorder(
                        Color(nsColor: .systemRed),
                        lineWidth: borderWidth + CGFloat(fillerPulse) * DictationStyle.fillerPulseLineWidth
                    )
                    .opacity(fillerPulse)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var capsuleBackground: some View {
        if reduceTransparency {
            Capsule(style: .circular)
                .fill(Color(nsColor: .windowBackgroundColor))
        } else {
            Capsule(style: .circular)
                .fill(.thinMaterial)
        }
    }

    private var capsuleText: some View {
        let attributed = OverlayCapsuleTextStyle.attributedString(
            text: snapshot.renderText,
            highlightRanges: snapshot.highlightRanges,
            baseColor: Color(nsColor: .labelColor)
        )
        let text = Text(attributed)
            .font(.system(size: DictationStyle.textFontSize, weight: .regular))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: DictationStyle.capsuleHeight, alignment: .center)
            .offset(x: snapshot.textOriginX)
            .accessibilityHidden(true)

        return text
            .frame(
                width: snapshot.capsuleWidth,
                height: DictationStyle.capsuleHeight,
                alignment: .topLeading
            )
            .mask(alignment: .leading) {
                if snapshot.capsuleMaskEnabled {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(
                                color: .black,
                                location: min(
                                    1,
                                    Double(DictationStyle.maskWidth / max(snapshot.capsuleWidth, 1))
                                )
                            ),
                            .init(color: .black, location: 1),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(
                        width: snapshot.capsuleWidth,
                        height: DictationStyle.capsuleHeight
                    )
                } else {
                    Color.black
                        .frame(
                            width: snapshot.capsuleWidth,
                            height: DictationStyle.capsuleHeight
                        )
                }
            }
    }
}

/// Builds the capsule's attributed text: ordinary words stay in the base
/// label color, while UTF-16 highlight ranges are colored red.
@MainActor
enum OverlayCapsuleTextStyle {
    static func attributedString(
        text: String,
        highlightRanges: [Range<Int>],
        baseColor: Color,
        highlightColor: Color = Color(nsColor: .systemRed)
    ) -> AttributedString {
        var attributed = AttributedString(text)
        attributed.foregroundColor = baseColor
        let utf16Length = text.utf16.count
        for range in highlightRanges {
            let lower = max(0, range.lowerBound)
            let upper = min(utf16Length, range.upperBound)
            guard upper > lower else { continue }
            let nsRange = NSRange(location: lower, length: upper - lower)
            guard let stringRange = Range(nsRange, in: text),
                  let attributedLower = AttributedString.Index(
                    stringRange.lowerBound,
                    within: attributed
                  ),
                  let attributedUpper = AttributedString.Index(
                    stringRange.upperBound,
                    within: attributed
                  ) else {
                continue
            }
            attributed[attributedLower..<attributedUpper].foregroundColor = highlightColor
        }
        return attributed
    }
}

/// AppKit material used behind the capsule mask only.
struct VisualEffectMaterialView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let state: NSVisualEffectView.State

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
    }
}
