//
//  StatusIndicatorController.swift
//  dictation helper
//

import AppKit
import Combine
import SwiftUI

/// Floating dictation chip shown above other apps while listening.
/// Mirrors the widget from the design: a pill with a status icon and caption.
@MainActor
final class StatusIndicatorController {
    /// Words recognized in the current chunk. The chip observes it directly so
    /// partial results update the pill without rebuilding the panel.
    final class LiveText: ObservableObject {
        @Published var text = ""
    }

    private let panel: NSPanel
    private let liveText = LiveText()
    private var maxChipWidth: CGFloat = 190

    /// The pill never grows wider than `maxChipWidth`; longer text is truncated
    /// from the head so the newest words stay visible.
    fileprivate static let chipHeight: CGFloat = 36

    /// Window padding around the pill so its soft shadow is not clipped. Pinning
    /// the window to the visible frame's top-right corner leaves the pill 22 pt
    /// below the menu bar and 28 pt from the right edge.
    fileprivate static let shadowInset = NSSize(width: 28, height: 22)

    private static func panelSize(for chipWidth: CGFloat) -> NSSize {
        NSSize(
            width: chipWidth + 2 * shadowInset.width,
            height: chipHeight + 2 * shadowInset.height
        )
    }

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize(for: 190)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.level = .floating
    }

    func update(
        state: AppState,
        maxChipWidth: CGFloat,
        language: InterfaceLanguage = .ru
    ) {
        self.maxChipWidth = min(max(maxChipWidth, 140), 380)

        guard shouldShow(state: state) else {
            panel.orderOut(nil)
            liveText.text = ""
            return
        }

        let hostingView = NSHostingView(
            rootView: WidgetChip(
                state: state,
                liveText: liveText,
                maxChipWidth: self.maxChipWidth,
                language: language
            )
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        panel.contentView = hostingView
        panel.setContentSize(Self.panelSize(for: self.maxChipWidth))

        positionPanel()
        panel.orderFrontRegardless()
    }

    /// Replaces the words shown in the chip. Called for every partial result
    /// and whenever a finished chunk is appended to the transcript.
    func setLiveText(_ text: String) {
        guard text != liveText.text else {
            return
        }

        liveText.text = text
    }

    private func shouldShow(state: AppState) -> Bool {
        switch state {
        case .recording, .transcribing:
            return true
        case .idle, .pasted, .copied, .error:
            return false
        }
    }

    private func positionPanel() {
        guard let visibleFrame = targetScreen?.visibleFrame else {
            return
        }

        // The window includes the shadow padding, so pinning it to the visible
        // frame's top-right corner puts the pill itself `shadowInset` from the
        // menu bar and the screen edge.
        let frame = panel.frame
        let origin = NSPoint(
            x: visibleFrame.maxX - frame.width,
            y: visibleFrame.maxY - frame.height
        )
        panel.setFrameOrigin(origin)
    }

    /// Dictation starts where the user is working, so the chip follows the
    /// screen under the pointer instead of always using the main display.
    private var targetScreen: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

private struct WidgetChip: View {
    let state: AppState
    @ObservedObject var liveText: StatusIndicatorController.LiveText
    let maxChipWidth: CGFloat
    let language: InterfaceLanguage

    private var texts: Texts {
        Texts(language: language)
    }

    var body: some View {
        DictationChip(caption: caption, isRecording: state == .recording, maxWidth: maxChipWidth)
            .padding(.horizontal, StatusIndicatorController.shadowInset.width)
            .padding(.vertical, StatusIndicatorController.shadowInset.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state == .recording ? texts.listening : texts.transcribing)
    }

    private var caption: String {
        switch state {
        case .recording:
            let preview = liveText.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return preview.isEmpty ? texts.listening : preview
        case .transcribing:
            return texts.transcribing
        case .idle, .pasted, .copied, .error:
            return ""
        }
    }
}

struct DictationChip: View {
    let caption: String
    let isRecording: Bool
    var maxWidth: CGFloat = 190

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isRecording {
                    MicSignal()
                } else {
                    ChipSpinner()
                }
            }
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)

            Text(caption)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(UITheme.foreground)
                .lineLimit(1)
                .truncationMode(.head)
                // Width available after the icon, gap and horizontal padding.
                .frame(maxWidth: maxWidth - 14 - 8 - 24, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(height: StatusIndicatorController.chipHeight)
        .background(UITheme.surface, in: Capsule())
        .overlay {
            Capsule().strokeBorder(UITheme.border, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.10), radius: 6, x: 0, y: 3)
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct MicSignal: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDimmed = false

    var body: some View {
        DesignIcon.mic.view(size: 13)
            .foregroundStyle(UITheme.danger)
            .opacity(isDimmed ? 0.65 : 1)
            .onAppear {
                guard !reduceMotion else {
                    return
                }

                withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) {
                    isDimmed = true
                }
            }
    }
}

private struct ChipSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle = 0.0

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(UITheme.border, lineWidth: 1.5)

            Circle()
                .trim(from: 0, to: 0.5)
                .stroke(
                    UITheme.muted,
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                )
                .rotationEffect(.degrees(angle))
        }
        .frame(width: 11, height: 11)
        .frame(width: 14, height: 14)
        .onAppear {
            guard !reduceMotion else {
                return
            }

            withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) {
                angle = 360
            }
        }
    }
}
