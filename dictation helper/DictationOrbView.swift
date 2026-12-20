//
//  DictationOrbView.swift
//  dictation helper
//
//  SwiftUI/Metal renderer for the 44 pt orb (54 pt transparent field with a
//  5 pt halo). When the shader library is unavailable a Canvas fallback draws
//  the same wave formula so dictation remains available.
//

import AppKit
import Metal
import SwiftUI

enum DictationOrbMetal {
    static let isAvailable: Bool = {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        let library: MTLLibrary?
        if let mainLibrary = try? device.makeDefaultLibrary(bundle: .main) {
            library = mainLibrary
        } else {
            library = device.makeDefaultLibrary()
        }
        guard let library else { return false }
        return library.functionNames.contains("dictationOrb")
    }()
}

struct DictationOrbView: View {
    let snapshot: OverlaySnapshot
    let reduceMotion: Bool
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if DictationOrbMetal.isAvailable {
                OrbShaderView(
                    snapshot: snapshot,
                    reduceMotion: reduceMotion,
                    displayScale: displayScale
                )
            } else {
                OrbFallbackCanvas(snapshot: snapshot, reduceMotion: reduceMotion)
            }
        }
        .frame(width: DictationStyle.orbViewSide, height: DictationStyle.orbViewSide)
        .opacity(snapshot.orbOpacity)
        .accessibilityHidden(true)
    }

    static func phaseCode(_ phase: OverlayPhase) -> Float {
        switch phase {
        case .listening: return 0
        case .processing: return 1
        case .inserted: return 2
        case .failed: return 3
        case .dismissing, .hidden: return 4
        }
    }
}

private struct OrbShaderView: View {
    let snapshot: OverlaySnapshot
    let reduceMotion: Bool
    let displayScale: CGFloat

    var body: some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: DictationStyle.orbViewSide, height: DictationStyle.orbViewSide)
            .colorEffect(
                ShaderLibrary.dictationOrb(
                    .float2(
                        Float(DictationStyle.orbViewSide),
                        Float(DictationStyle.orbViewSide)
                    ),
                    .float(Float(snapshot.orbElapsed)),
                    .float(Float(snapshot.orbLevel)),
                    .float(DictationOrbView.phaseCode(snapshot.phase)),
                    .float(Float(snapshot.orbPhaseAge)),
                    .float(reduceMotion ? 1 : 0),
                    .float(Float(displayScale))
                )
            )
            .frame(width: DictationStyle.orbViewSide, height: DictationStyle.orbViewSide)
    }
}

/// CPU-drawn fallback for machines without the compiled Metal shader. It uses
/// the shared wave formula from `OrbWave` and the same palette.
private struct OrbFallbackCanvas: View {
    let snapshot: OverlaySnapshot
    let reduceMotion: Bool

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = CGFloat(DictationStyle.orbRadius)

            // Halo up to 5 pt outside the disc.
            let haloRadius = radius + DictationStyle.haloExtent
            let halo = Gradient(stops: [
                .init(color: Color(red: 0.337, green: 0.533, blue: 1.0).opacity(0.55), location: 0),
                .init(color: Color(red: 0.337, green: 0.533, blue: 1.0).opacity(0.0), location: 1),
            ])
            context.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - haloRadius,
                    y: center.y - haloRadius,
                    width: haloRadius * 2,
                    height: haloRadius * 2
                )),
                with: .radialGradient(
                    halo,
                    center: center,
                    startRadius: radius * 0.9,
                    endRadius: haloRadius
                )
            )

            let discRect = CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            let baseGradient = Gradient(colors: [
                Color(red: 0.145, green: 0.282, blue: 0.647),
                Color(red: 0.063, green: 0.094, blue: 0.239),
            ])
            let discPath = Path(ellipseIn: discRect)
            context.fill(
                discPath,
                with: .radialGradient(baseGradient, center: center, startRadius: 0, endRadius: radius)
            )
            context.clip(to: discPath)

            let elapsed = reduceMotion ? 0 : snapshot.orbElapsed
            let level = Float(snapshot.orbLevel)

            if snapshot.phase == .processing {
                let orbit = reduceMotion ? 0.9 : snapshot.orbElapsed * (2 * Double.pi / 1.8)
                drawArc(context: &context, center: center, rotation: -0.42, radii: CGSize(width: 17, height: 9), orbit: orbit, color: Color(red: 0.576, green: 0.420, blue: 1.0))
                drawArc(context: &context, center: center, rotation: 0.32, radii: CGSize(width: 20, height: 7), orbit: -orbit * 0.88 + 1.7, color: Color(red: 0.820, green: 0.714, blue: 1.0))
            } else if snapshot.phase == .inserted || snapshot.phase == .failed {
                // Simple tint is enough for the fallback path.
                let tint = snapshot.phase == .failed
                    ? Color(red: 1.0, green: 0.624, blue: 0.165)
                    : Color(red: 0.349, green: 0.918, blue: 0.831)
                context.fill(discPath, with: .color(tint.opacity(0.25)))
            } else {
                // Back waves
                drawWave(context: &context, center: center, radius: radius, elapsed: elapsed, level: level, phaseOffset: 1.2, relative: 0.75, lineWidth: 2.0, color: Color(red: 0.263, green: 0.851, blue: 1.0).opacity(0.45))
                drawWave(context: &context, center: center, radius: radius, elapsed: elapsed, level: level, phaseOffset: -1.2, relative: 0.60, lineWidth: 2.0, color: Color(red: 0.537, green: 0.443, blue: 1.0).opacity(0.45))
                drawWave(context: &context, center: center, radius: radius, elapsed: elapsed, level: level, phaseOffset: 0, relative: 1.0, lineWidth: 2.0, color: Color(red: 0.408, green: 0.812, blue: 1.0).opacity(0.45))
                drawWave(context: &context, center: center, radius: radius, elapsed: elapsed, level: level, phaseOffset: 0, relative: 1.0, lineWidth: 1.0, color: Color(red: 0.969, green: 0.988, blue: 1.0))
            }

            // Rim
            let rimColor: Color = snapshot.phase == .failed
                ? Color(red: 1.0, green: 0.624, blue: 0.165)
                : Color(red: 0.733, green: 0.902, blue: 1.0)
            context.stroke(
                Path(ellipseIn: discRect.insetBy(dx: 0.4, dy: 0.4)),
                with: .color(rimColor),
                lineWidth: 0.8
            )
        }
        .frame(width: DictationStyle.orbViewSide, height: DictationStyle.orbViewSide)
    }

    private func drawWave(
        context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        elapsed: Double,
        level: Float,
        phaseOffset: Double,
        relative: CGFloat,
        lineWidth: CGFloat,
        color: Color
    ) {
        var path = Path()
        let steps = 44
        for index in 0...steps {
            let x = CGFloat(index) / CGFloat(steps) * 2 - 1
            let y = OrbWave.deflection(
                x: x,
                level: level,
                elapsed: elapsed,
                phaseOffset: phaseOffset,
                relativeAmplitude: relative
            )
            let point = CGPoint(
                x: center.x + x * radius,
                y: center.y - y
            )
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        context.stroke(path, with: .color(color), lineWidth: lineWidth)
    }

    private func drawArc(
        context: inout GraphicsContext,
        center: CGPoint,
        rotation: CGFloat,
        radii: CGSize,
        orbit: Double,
        color: Color
    ) {
        let steps = 72
        var path = Path()
        let cr = cos(rotation)
        let sr = sin(rotation)
        for index in 0...steps {
            let theta = CGFloat(index) / CGFloat(steps) * 2 * .pi
            let localX = cos(theta) * radii.width
            let localY = sin(theta) * radii.height
            let point = CGPoint(
                x: center.x + localX * cr - localY * sr,
                y: center.y + localX * sr + localY * cr
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.opacity = 0.7
        context.stroke(path, with: .color(color), lineWidth: 1.6)
        context.opacity = 1
        _ = orbit
    }
}
