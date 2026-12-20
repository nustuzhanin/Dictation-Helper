//
//  SystemChrome.swift
//  dictation helper
//
//  Shared native materials and controls for the v3 settings and statistics
//  windows. They use system colors so light/dark themes and the user's accent
//  follow macOS automatically.
//

import AppKit
import SwiftUI

struct SystemVisualEffectView: NSViewRepresentable {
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


/// Root window backdrop for the v3 windows. A real NSVisualEffectView
/// installed as the window's content view (with the SwiftUI hosting view as a
/// transparent child) gives the native behind-window material. Nested
/// NSVisualEffectView siblings inside NSHostingView can be flattened to an
/// opaque window colour, which is why the backdrop sits at window level.
@MainActor
final class WindowMaterialBackdropView: NSVisualEffectView {
    init(size: CGSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        material = .windowBackground
        blendingMode = .behindWindow
        state = .active
        isEmphasized = false
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func install(_ view: NSView) {
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(view)
    }
}

struct SystemWindowBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        } else {
            SystemVisualEffectView(
                material: .windowBackground,
                blendingMode: .behindWindow,
                state: .active
            )
            .ignoresSafeArea()
        }
    }
}

extension View {
    /// Shows the single shared speech statistics reset dialog. Used by both
    /// the Speech tab and the Statistics window (§7.4 / §8.2).
    func speechResetDialog(
        isPresented: Binding<Bool>,
        model: DictationModel,
        onConfirm: (() -> Void)? = nil
    ) -> some View {
        alert(
            model.settings.texts.speechResetTitle,
            isPresented: isPresented
        ) {
            Button(model.settings.texts.cancelAction, role: .cancel) {}
                .accessibilityIdentifier(AXID.Speech.resetCancel)
            Button(model.settings.texts.speechResetConfirm, role: .destructive) {
                if let onConfirm {
                    onConfirm()
                } else {
                    _ = model.performSpeechReset()
                }
            }
            .accessibilityIdentifier(AXID.Speech.resetConfirm)
        } message: {
            Text(model.settings.texts.speechResetMessage)
        }
    }
}

/// Shared group/action styling for the new settings window and statistics.
struct CardSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale
    var cornerRadius: CGFloat = 12
    var showsBorder: Bool = true

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                if showsBorder {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            Color(nsColor: .separatorColor),
                            lineWidth: max(1 / displayScale, 0.5)
                        )
                        .allowsHitTesting(false)
                }
            }
    }

    private var fill: Color {
        if reduceTransparency {
            return Color(nsColor: .controlBackgroundColor)
        }
        return colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.52)
    }
}

extension View {
    func cardSurface(cornerRadius: CGFloat = 12, showsBorder: Bool = true) -> some View {
        modifier(CardSurfaceModifier(cornerRadius: cornerRadius, showsBorder: showsBorder))
    }
}

struct SettingsActionButton: View {
    enum Kind {
        case primary
        case secondary
        case destructive
    }

    let title: String
    var kind: Kind = .secondary
    var width: CGFloat?
    var height: CGFloat = 24
    var fontSize: CGFloat = 13
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: fontSize, weight: kind == .primary ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(foreground)
                .padding(.horizontal, width == nil && kind != .destructive ? 12 : 0)
                .frame(width: width, height: height)
                .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    if kind == .secondary {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .opacity(isEnabled ? 1 : 0.45)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return Color(nsColor: .labelColor)
        case .destructive: return Color(nsColor: .systemRed)
        }
    }

    private var background: Color {
        switch kind {
        case .primary:
            return Color(nsColor: .controlAccentColor).opacity(isHovered ? 0.88 : 1)
        case .secondary:
            return isHovered
                ? Color(nsColor: .controlBackgroundColor).opacity(0.95)
                : Color(nsColor: .controlBackgroundColor).opacity(0.72)
        case .destructive:
            return isHovered ? Color(nsColor: .systemRed).opacity(0.10) : .clear
        }
    }
}
