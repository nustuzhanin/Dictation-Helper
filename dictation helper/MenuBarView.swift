//
//  MenuBarView.swift
//  dictation helper
//

import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var model: DictationModel
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var history: DictationHistory
    @Environment(\.openSettings) private var openSettings

    @FocusState private var isSearchFocused: Bool
    @State private var query = ""
    @State private var feedback: String?
    @State private var isQuitHovered = false
    @State private var panelWindow = PanelWindowReference()

    init(model: DictationModel) {
        self.model = model
        _settings = ObservedObject(wrappedValue: model.settings)
        _history = ObservedObject(wrappedValue: model.history)
    }

    private var texts: Texts {
        settings.texts
    }

    private var terms: [String] {
        HistorySearch.terms(for: query)
    }

    private var filteredEntries: [DictationEntry] {
        guard !terms.isEmpty else {
            return history.entries
        }

        return history.entries.filter { HistorySearch.matches($0.text, terms: terms) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            searchBox

            if filteredEntries.isEmpty {
                emptyState
            } else {
                historyList
            }

            if let feedback {
                Text(feedback)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
            }

            quitRow
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(width: 342)
        .background(MenuPanelBackground())
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(UITheme.menuBorder, lineWidth: 1)
        }
        .environment(\.colorScheme, .light)
        .onExitCommand(perform: dismissPanel)
        .background(PanelActivationObserver(
            onActivate: prepareForPresentation,
            onWindow: { panelWindow.window = $0 }
        ))
        .onChange(of: query) { _, _ in
            feedback = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(texts.historyTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(UITheme.foreground)

            Spacer(minLength: 0)

            PanelIconButton(
                icon: .settings,
                help: texts.settingsHelp,
                size: 30,
                action: openSettingsWindow
            )
        }
        .frame(height: 32)
        .padding(.leading, 8)
    }

    private var searchBox: some View {
        HStack(spacing: 8) {
            DesignIcon.search.view()
                .foregroundStyle(UITheme.muted)

            TextField(
                "",
                text: $query,
                prompt: Text(texts.searchPlaceholder)
                    .foregroundColor(UITheme.muted)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(UITheme.foreground)
            .focused($isSearchFocused)
            .accessibilityLabel(texts.searchPlaceholder)

            if !query.isEmpty {
                PanelIconButton(
                    icon: .clear,
                    help: texts.clearSearch,
                    size: 28
                ) {
                    query = ""
                    isSearchFocused = true
                }
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: 36)
        .background(
            UITheme.menuFieldFill,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSearchFocused ? UITheme.accent : UITheme.menuFieldBorder,
                    lineWidth: isSearchFocused ? 2 : 1
                )
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var historyList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(filteredEntries) { entry in
                    HistoryRow(
                        entry: entry,
                        terms: terms,
                        texts: texts,
                        onCopy: { copy(entry) },
                        onDelete: { delete(entry) }
                    )
                }
            }
            .padding(.horizontal, 2)
        }
        .id(query)
        .frame(height: min(226, CGFloat(filteredEntries.count) * 38 - 2))
        .scrollIndicators(.automatic)
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Text(history.entries.isEmpty ? texts.noDictationsTitle : texts.nothingFoundTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(UITheme.foreground)

            Text(history.entries.isEmpty ? texts.noDictationsDetail : texts.nothingFoundDetail)
                .font(.system(size: 12))
                .foregroundStyle(UITheme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 96)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var quitRow: some View {
        VStack(spacing: 2) {
            Rectangle()
                .fill(UITheme.separator)
                .frame(height: 1)
                .padding(.horizontal, 4)

            Button(action: model.quit) {
                HStack(spacing: 8) {
                    Image(systemName: "power")
                        .frame(width: 16)
                        .accessibilityHidden(true)

                    Text(texts.quitMenuAction)

                    Spacer(minLength: 0)

                    Text("⌘Q")
                        .font(.system(size: 11))
                        .foregroundStyle(UITheme.muted)
                        .accessibilityHidden(true)
                }
                .font(.system(size: 12))
                .foregroundStyle(UITheme.foreground)
                .padding(.horizontal, 8)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
                .background(
                    isQuitHovered ? UITheme.menuHover : Color.clear,
                    in: RoundedRectangle(cornerRadius: UITheme.controlRadius)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
            .help(texts.quitAction)
            .onHover { isQuitHovered = $0 }
        }
        .padding(.top, 6)
    }

    private func prepareForPresentation() {
        query = ""
        feedback = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            isSearchFocused = true
        }
    }

    private func copy(_ entry: DictationEntry) {
        if model.copyHistoryEntry(entry) {
            feedback = nil
            dismissPanel()
        } else {
            feedback = texts.copyFailedFeedback
        }
    }

    private func delete(_ entry: DictationEntry) {
        history.remove(entry)
        feedback = texts.deletedFeedback
    }

    private func openSettingsWindow() {
        dismissPanel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
    }

    private func dismissPanel() {
        isSearchFocused = false
        (panelWindow.window ?? NSApp.keyWindow)?.close()
    }
}

/// Keeps a weak reference to the menu panel's window, so it can be closed even
/// when another app is active and `NSApp.keyWindow` is not the panel.
private final class PanelWindowReference {
    weak var window: NSWindow?
}

struct HistoryRow: View {
    let entry: DictationEntry
    let terms: [String]
    let texts: Texts
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                PanelIconButton(
                    icon: .copy,
                    help: texts.copyAction,
                    size: 30,
                    hoverForeground: UITheme.accent,
                    hoverBackground: UITheme.menuHover,
                    action: onCopy
                )
                .accessibilityLabel("\(texts.copyLabelPrefix): \(entry.text.prefix(70))")

                PanelIconButton(
                    icon: .delete,
                    help: texts.deleteAction,
                    size: 30,
                    foreground: UITheme.muted,
                    hoverForeground: UITheme.danger,
                    hoverBackground: UITheme.dangerSoft,
                    action: onDelete
                )
                .accessibilityLabel("\(texts.deleteLabelPrefix): \(entry.text.prefix(70))")
            }

            Text(preview)
                .font(.system(size: 13))
                .foregroundStyle(UITheme.foreground)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(entry.text)
        }
        .padding(.trailing, 8)
        .frame(minHeight: 36)
        .background(
            isHovered ? UITheme.menuHover : .clear,
            in: RoundedRectangle(cornerRadius: UITheme.controlRadius, style: .continuous)
        )
        .onHover { isHovered = $0 }
    }

    private var preview: AttributedString {
        let result = HistorySearch.preview(for: entry.text, terms: terms)
        guard let highlight = result.highlight else {
            return AttributedString(result.text)
        }

        var attributed = AttributedString(String(result.text[..<highlight.lowerBound]))
        var marked = AttributedString(String(result.text[highlight]))
        marked.backgroundColor = UITheme.accentSoft
        marked.foregroundColor = UITheme.foreground
        marked.font = .system(size: 12, weight: .semibold)
        attributed += marked
        attributed += AttributedString(String(result.text[highlight.upperBound...]))
        return attributed
    }
}

struct PanelIconButton: View {
    let icon: DesignIcon
    let help: String
    var size: CGFloat = 28
    var foreground: Color = UITheme.muted
    var hoverForeground: Color = UITheme.foreground
    var hoverBackground: Color = UITheme.control
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            icon.view()
                .foregroundStyle(isHovered ? hoverForeground : foreground)
                .frame(width: size, height: size)
                .background(
                    isHovered ? hoverBackground : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Light translucent material that gives the menu its Apple-style panel.
private struct MenuPanelBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            UITheme.panelTint
        } else {
            UITheme.panelTint.opacity(0.86)
                .background(.regularMaterial)
        }
    }
}

/// Fires whenever the menu panel's window becomes key, so the search field is
/// cleared and focused each time the panel is opened.
private struct PanelActivationObserver: NSViewRepresentable {
    let onActivate: () -> Void
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ObservingView {
        let view = ObservingView()
        view.onActivate = onActivate
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ObservingView, context: Context) {
        nsView.onActivate = onActivate
        nsView.onWindow = onWindow
    }

    final class ObservingView: NSView {
        var onActivate: (() -> Void)?
        var onWindow: ((NSWindow?) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()

            if let observer {
                NotificationCenter.default.removeObserver(observer)
                self.observer = nil
            }

            onWindow?(window)

            guard let window else {
                return
            }

            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.onActivate?()
            }

            if window.isKeyWindow {
                onActivate?()
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
