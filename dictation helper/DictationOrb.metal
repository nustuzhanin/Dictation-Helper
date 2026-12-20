//
//  DictationOrb.metal
//  dictation helper
//
//  44 pt dictation orb from the UI v2 plan. A procedural drawing inside a
//  54 pt transparent field: 44 pt disc plus up to 5 pt halo, fixed diameter,
//  light ribbon driven by the smoothed level, back waves, purple processing
//  arcs, teal insertion highlight and amber error contour.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

constant float kPi = 3.14159265358979323846;

static inline float clamp01(float value) {
    return clamp(value, 0.0, 1.0);
}

static inline float gaussian(float distance, float width) {
    float x = distance / max(width, 1.0e-4);
    return exp(-x * x);
}

/// Perpendicular distance to the main wave in normalized disc coordinates.
static float waveDistance(
    float2 p,
    float phase,
    float amplitudeNorm,
    float offset,
    float relativeAmplitude
) {
    float x = clamp(p.x, -1.0, 1.0);
    float base = max(0.0, 1.0 - x * x);
    float envelope = base * base;
    float envelopeDerivative = -4.0 * x * base;
    float a = amplitudeNorm * relativeAmplitude;
    float argument = phase + offset + 2.3 * x;
    float c = cos(argument);
    float s = sin(argument);
    float height = a * envelope * c;
    float slope = a * (envelopeDerivative * c - envelope * 2.3 * s);
    return abs(p.y - height) / sqrt(1.0 + slope * slope);
}

static float3 ellipseArc(
    float2 p,
    float2 center,
    float2 radii,
    float rotation,
    float orbit,
    float3 dimColor,
    float3 brightColor
) {
    float2 q = p - center;
    float cr = cos(rotation);
    float sr = sin(rotation);
    float2 local = float2(q.x * cr + q.y * sr, -q.x * sr + q.y * cr);
    float2 normalized = local / radii;
    float f = dot(normalized, normalized) - 1.0;
    float2 gradient = 2.0 * local / (radii * radii);
    float distance = abs(f) / max(length(gradient), 1.0e-4);
    float theta = atan2(normalized.y, normalized.x);
    float front = smoothstep(-0.35, 0.75, sin(theta - orbit));
    float core = gaussian(distance, 0.055);
    float glow = gaussian(distance, 0.17);
    float3 color = mix(dimColor, brightColor, front);
    return color * (core * (0.35 + 0.75 * front) + glow * (0.10 + 0.28 * front));
}

[[ stitchable ]] half4 dictationOrb(
    float2 position,
    half4 currentColor,
    float2 size,
    float time,
    float level,
    float phase,
    float phaseAge,
    float reduceMotion,
    float scale
) {
    (void)currentColor;

    // 44 pt disc inside a 54 pt view (5 pt halo on every side).
    float discRadius = size.y * (44.0 / 54.0) * 0.5;
    float2 p = float2(
        (position.x - size.x * 0.5) / discRadius,
        -(position.y - size.y * 0.5) / discRadius
    );
    float r = length(p);
    float angle = atan2(p.y, p.x);
    float pixel = 1.0 / max(discRadius * max(scale, 1.0), 1.0);
    float aa = max(pixel * 1.3, 0.006);
    float discMask = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, r);
    float calm = reduceMotion > 0.5 ? 1.0 : 0.0;
    float L = clamp01(level);
    float radial = smoothstep(0.0, 1.0, r);

    float listeningWeight = 0.0;
    float processingWeight = 0.0;
    float insertedWeight = 0.0;
    float failedWeight = 0.0;

    if (phase < 0.5) {
        listeningWeight = 1.0;
    } else if (phase < 1.5) {
        float mixIn = smoothstep(0.0, 0.18, phaseAge);
        listeningWeight = 1.0 - mixIn;
        processingWeight = mixIn;
    } else if (phase < 2.5) {
        insertedWeight = 1.0;
    } else if (phase < 3.5) {
        failedWeight = 1.0;
    } else {
        listeningWeight = 1.0;
    }

    // Disc volume: #2548A5 centre -> #10183D edge, darker sides.
    float3 base = mix(
        float3(0.145, 0.282, 0.647),
        float3(0.063, 0.094, 0.239),
        radial
    );
    base *= 1.0 - 0.18 * smoothstep(0.25, 1.0, abs(p.x));
    base = mix(base, float3(0.120, 0.100, 0.400), processingWeight * 0.28);
    base = mix(base, float3(0.060, 0.150, 0.170), failedWeight * 0.55);

    float3 waves = float3(0.0);

    if (listeningWeight > 0.001) {
        float animTime = mix(time, 0.0, calm);
        float wavePhase = 2.0 * kPi * animTime / 3.3;
        float amplitudePt = (reduceMotion > 0.5) ? 1.0 : (1.0 + 11.0 * L);
        float amplitudeNorm = amplitudePt / discRadius;

        // Back waves: phases ±1.2 rad, relative amplitudes 0.75 and 0.60.
        float back1 = waveDistance(p, wavePhase, amplitudeNorm, 1.2, 0.75);
        float back2 = waveDistance(p, wavePhase, amplitudeNorm, -1.2, 0.60);
        float backAlpha = mix(0.22, 0.52, L) * listeningWeight;
        float backFade = 0.45 + 0.55 * (1.0 - clamp(p.x * p.x, 0.0, 1.0));
        waves += float3(0.263, 0.851, 1.000) * gaussian(back1, 0.085)
            * backAlpha * 0.95 * backFade;
        waves += float3(0.537, 0.443, 1.000) * gaussian(back2, 0.095)
            * backAlpha * 0.85 * backFade;

        // Main ribbon: white core 0.8–2.2 pt, soft #68CFFF glow of 3 pt.
        float front = waveDistance(p, wavePhase, amplitudeNorm, 0.0, 1.0);
        float coreWidth = mix(0.8, 2.2, L) / discRadius;
        float core = gaussian(front, coreWidth * 0.62);
        float glow = gaussian(front, 3.0 / discRadius);
        float ribbonBrightness = (reduceMotion > 0.5) ? (0.35 + 0.65 * L) : (0.62 + 0.48 * L);
        float glowBrightness = (reduceMotion > 0.5) ? (0.10 + 0.55 * L) : (0.14 + 0.42 * L);
        float3 ribbon = float3(0.969, 0.988, 1.000) * core * ribbonBrightness * listeningWeight;
        ribbon += float3(0.408, 0.812, 1.000) * glow * glowBrightness * listeningWeight;
        waves += ribbon;
    }

    // Processing: two inclined purple arcs rotating over 1.8 s.
    if (processingWeight > 0.001) {
        float orbit = mix(time * (2.0 * kPi / 1.8), 0.9, calm);
        float3 arc1 = ellipseArc(
            p,
            float2(0.0, 0.02),
            float2(0.78, 0.42),
            -0.42,
            orbit,
            float3(0.576, 0.420, 1.000),
            float3(0.820, 0.714, 1.000)
        );
        float3 arc2 = ellipseArc(
            p,
            float2(-0.03, 0.05),
            float2(0.92, 0.32),
            0.32,
            -orbit * 0.88 + 1.7,
            float3(0.420, 0.300, 0.980),
            float3(0.820, 0.714, 1.000)
        );
        waves += (arc1 * 0.92 + arc2 * 0.72) * processingWeight;
    }

    // Insertion: teal highlight (#59EAD4) with a white glint for ~100 ms.
    float insertedFlash = 0.0;
    if (insertedWeight > 0.001) {
        if (reduceMotion < 0.5) {
            insertedFlash = 1.0 - smoothstep(0.0, 0.10, phaseAge);
        }
        float3 teal = float3(0.349, 0.918, 0.831);
        float3 white = float3(0.94, 1.0, 0.98);
        float beam = gaussian(p.y, 0.12) * (0.25 + 0.65 * insertedFlash);
        float centerGlow = gaussian(r, 0.55) * (0.20 + 0.55 * insertedFlash);
        waves += (teal * (beam + centerGlow) + white * gaussian(r, 0.20) * 0.45 * insertedFlash)
            * insertedWeight;
    }

    // Thin rim 0.8 pt, gradient #BBE6FF -> #B6A5FF, halo #5688FF alpha .16–.32.
    float rimDistance = abs(r - 1.0);
    float rimCore = gaussian(rimDistance, 0.018);
    float rimGlow = gaussian(rimDistance, 0.060);
    float rimGradient = smoothstep(-0.9, 0.9, p.y * 0.7 - p.x * 0.35 + 0.15 * sin(angle));
    float3 rimColor = mix(
        float3(0.733, 0.902, 1.000),
        float3(0.714, 0.647, 1.000),
        rimGradient
    );
    rimColor = mix(rimColor, float3(1.000, 0.624, 0.165), failedWeight);
    rimColor = mix(rimColor, float3(0.349, 0.918, 0.831), insertedWeight * 0.65);

    float rimStrength = listeningWeight * 0.92
        + processingWeight * 1.0
        + insertedWeight * 1.0
        + failedWeight * 1.0;
    float3 rimAdd = rimColor * (rimCore + rimGlow * 0.35) * rimStrength;

    float3 interior = clamp(base + waves * discMask + rimAdd, 0.0, 1.0);

    // Halo outside the disc, reaching zero at 5 pt beyond the edge.
    float haloMask = 1.0 - smoothstep(1.05, 27.0 / 22.0, r);
    float haloFalloff = r >= 1.0 ? exp(-(r - 1.0) * 7.5) * haloMask : 0.0;
    float haloStrength = mix(0.16, 0.32, L) * 1.8;
    float haloAlpha = clamp01(haloFalloff * haloStrength * listeningWeight);
    // In processing/failed/inserted the halo follows the rim color.
    if (processingWeight > 0.001 || insertedWeight > 0.001 || failedWeight > 0.001) {
        haloAlpha = max(haloAlpha, clamp01(haloFalloff * 0.36));
    }
    float3 haloColor = mix(
        float3(0.337, 0.533, 1.000),
        rimColor,
        clamp01(processingWeight + insertedWeight + failedWeight)
    );

    float3 color = mix(haloColor, interior, discMask);
    float alpha = max(discMask, haloAlpha);
    color = clamp(color, 0.0, 1.0);

    return half4(half3(color * alpha), half(alpha));
}
