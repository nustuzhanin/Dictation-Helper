//
//  OnboardingView.swift
//  dictation helper
//

import AppKit
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var model: DictationModel
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var history: DictationHistory

    let isDemo: Bool
    let onComplete: () -> Void
    let onClose: () -> Void

    @State private var step = 1
    @State private var isCapturingHotkey = false
    @State private var hotkeyFeedback: String?
    @State private var trialStatus: TrialStatus = .idle
    @State private var historyFeedback: String?
    @State private var isFinished = false
    @State private var sampleEntries: [DictationEntry]
    @State private var showsSamples: Bool

    private let totalSteps = 3
    private static let cardWidth: CGFloat = 774
    private static let cardHeight: CGFloat = 406
    private static let windowInset: CGFloat = 24
    static let windowSize = CGSize(
        width: cardWidth + windowInset * 2,
        height: cardHeight + windowInset * 2
    )

    init(
        model: DictationModel,
        isDemo: Bool,
        onComplete: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.model = model
        _settings = ObservedObject(wrappedValue: model.settings)
        _history = ObservedObject(wrappedValue: model.history)
        self.isDemo = isDemo
        self.onComplete = onComplete
        self.onClose = onClose
        _sampleEntries = State(initialValue: model.settings.texts.onboardingHistorySamples.map {
            DictationEntry(text: $0)
        })
        _showsSamples = State(initialValue: model.history.entries.isEmpty)
    }

    private var texts: Texts {
        settings.texts
    }

    var body: some View {
        Group {
            if isFinished && isDemo {
                endedView
            } else {
                wizard
            }
        }
        .frame(width: Self.cardWidth, height: Self.cardHeight)
        .background(UITheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(UITheme.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.13), radius: 14, x: 0, y: 6)
        .padding(Self.windowInset)
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .environment(\.colorScheme, .light)
        .background(KeyCaptureView(isRecording: $isCapturingHotkey, onCapture: captureHotkey))
        .onAppear {
            model.isOnboardingActive = true
            model.isHotkeyCaptureActive = false
        }
        .onDisappear {
            model.isOnboardingActive = false
            model.isHotkeyCaptureActive = false
        }
        .onChange(of: isCapturingHotkey) { _, isCapturing in
            model.isHotkeyCaptureActive = isCapturing
        }
        .onChange(of: history.entries) { _, entries in
            if !entries.isEmpty {
                showsSamples = false
            }
        }
        .onChange(of: model.state) { oldState, newState in
            handleStateChange(from: oldState, to: newState)
        }
        .onExitCommand {
            if isCapturingHotkey {
                isCapturingHotkey = false
            } else if isFinished && isDemo {
                onClose()
            } else {
                finish()
            }
        }
    }

    private var wizard: some View {
        VStack(spacing: 0) {
            header
            hairline
            stepContent
            hairline
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                DesignIcon.mic.view()
                    .foregroundStyle(UITheme.foreground)

                Text(texts.onboardingWindowTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(UITheme.foreground)
            }

            Spacer(minLength: 0)

            Text(texts.onboardingStep(step, of: totalSteps))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(UITheme.muted)
        }
        .padding(.horizontal, 19)
        .frame(height: 45)
    }

    private var hairline: some View {
        Rectangle()
            .fill(UITheme.separator)
            .frame(height: 1)
    }

    @ViewBuilder
    private var stepContent: some View {
        Group {
            switch step {
            case 1:
                hotkeyStep
            case 2:
                modelStep
            default:
                historyStep
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func splitStep<Copy: View, Visual: View>(
        title: String,
        intro: String,
        @ViewBuilder copy: () -> Copy,
        @ViewBuilder visual: () -> Visual
    ) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 25, weight: .semibold))
                    .tracking(-0.6)
                    .foregroundStyle(UITheme.foreground)
                    .accessibilityAddTraits(.isHeader)

                Text(intro)
                    .font(.system(size: 13))
                    .foregroundStyle(UITheme.muted)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                copy()
            }
            .frame(width: 280, alignment: .leading)

            visual()
                .frame(maxWidth: .infinity)
        }
    }

    private var hotkeyStep: some View {
        splitStep(title: texts.onboardingHotkeyTitle, intro: texts.onboardingHotkeyIntro) {
            VStack(alignment: .leading, spacing: 10) {
                Text(shortcutMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(UITheme.muted)
                    .frame(minHeight: 32, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)

                DialogButton(
                    title: isCapturingHotkey ? texts.cancelAction : texts.onboardingChangeHotkey,
                    action: toggleHotkeyCapture
                )
            }
            .padding(.top, 8)
        } visual: {
            OnboardingDesktop {
                DesignIcon.mic.view()
                    .foregroundStyle(UITheme.muted)
            } content: {
                keyStage
                    .padding(.horizontal, 12)
                    .padding(.top, 40)
                    .overlay(alignment: .topTrailing) {
                        if trialStatus == .listening || trialStatus == .transcribing {
                            DictationChip(
                                caption: trialStatus == .listening
                                    ? texts.onboardingListening
                                    : texts.onboardingRecognizing,
                                isRecording: trialStatus == .listening
                            )
                            .padding(12)
                        }
                    }
            }
        }
        .onAppear { model.showsEmbeddedStatusIndicator = true }
        .onDisappear { model.showsEmbeddedStatusIndicator = false }
    }

    private var keyStage: some View {
        HStack(spacing: 8) {
            let parts = settings.hotkey.displayParts(in: texts.language)
            ForEach(Array(parts.enumerated()), id: \.offset) { item in
                if item.offset > 0 {
                    Text("+")
                        .font(.system(size: 15))
                        .foregroundStyle(UITheme.muted)
                }

                OnboardingKeycap(
                    part: item.element,
                    language: texts.language,
                    isActive: trialStatus == .listening
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(settings.hotkey.displayName(in: texts.language))
    }

    private var shortcutMessage: String {
        if isCapturingHotkey {
            return texts.hotkeyCaptureHint
        }

        if let hotkeyFeedback {
            return hotkeyFeedback
        }

        switch trialStatus {
        case .idle, .listening, .transcribing:
            return texts.onboardingTryPhrase
        case .saved:
            return texts.onboardingTrialSaved
        case .failed:
            return texts.onboardingTrialFailed
        }
    }

    private var modelStep: some View {
        splitStep(title: texts.onboardingModelTitle, intro: texts.onboardingModelIntro) {
            EmptyView()
        } visual: {
            VStack(spacing: 8) {
                modelRow(.apple)
                modelRow(.gigaAM)

                if settings.recognitionEngine == .gigaAM {
                    downloadStatus
                }
            }
        }
        .onAppear {
            if settings.recognitionEngine == .gigaAM {
                model.prepareMLXModel()
            }
        }
    }

    private func modelRow(_ engine: RecognitionEngine) -> some View {
        let selected = settings.recognitionEngine == engine

        return Button {
            choose(engine)
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .strokeBorder(
                            selected ? UITheme.accent : UITheme.border,
                            lineWidth: 1
                        )
                        .frame(width: 14, height: 14)

                    if selected {
                        Circle()
                            .fill(UITheme.accent)
                            .frame(width: 8, height: 8)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(engine == .apple ? texts.onboardingAppleModel : "GigaAM v4 (MLX)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(UITheme.foreground)

                    Text(engine == .apple ? texts.onboardingAppleModelDetail : gigaDetail)
                        .font(.system(size: 11))
                        .foregroundStyle(UITheme.muted)
                }

                Spacer(minLength: 8)

                Text(engine == .apple ? appleNote : texts.onboardingGigaSize)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 54)
            .background {
                if engine == .gigaAM {
                    RoundedRectangle(cornerRadius: UITheme.controlRadius)
                        .fill(selected ? UITheme.accentSoft : UITheme.surface)
                }
            }
            .overlay {
                if engine == .gigaAM {
                    RoundedRectangle(cornerRadius: UITheme.controlRadius)
                        .strokeBorder(selected ? UITheme.accentBorder : UITheme.border, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if engine == .apple {
                    hairline
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canChangeRecognitionEngine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(engine == .apple ? texts.onboardingAppleModel : "GigaAM v4 (MLX)")
    }

    private var gigaDetail: String {
        switch model.mlxModelState {
        case .ready:
            return texts.onboardingGigaReadyNote
        case .preparing:
            return texts.onboardingGigaDownloading
        case .failed:
            return texts.onboardingGigaFailedNote
        case .idle:
            return texts.onboardingGigaDownloadOnSelect
        }
    }

    private var appleNote: String {
        if settings.recognitionEngine == .apple {
            return texts.onboardingAppleDefault
        }

        if case .ready = model.mlxModelState {
            return texts.onboardingAppleSystem
        }

        return texts.onboardingAppleCurrent
    }

    private var downloadStatus: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.mlxModelState {
            case .preparing(let progress):
                HStack(spacing: 6) {
                    Text(progress?.phase == .initializing
                         ? texts.onboardingPreparingTitle
                         : texts.onboardingDownloadTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(UITheme.foreground)

                    Spacer(minLength: 6)

                    if let fraction = progress?.fraction, progress?.phase == .downloading {
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(UITheme.muted)
                    }
                }

                if let fraction = progress?.fraction, progress?.phase == .downloading {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .tint(UITheme.accent)
                        .accessibilityLabel(texts.onboardingDownloadTitle)
                        .padding(.top, 6)
                        .padding(.bottom, 5)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(UITheme.accent)
                        .padding(.vertical, 6)
                }

                Text(texts.onboardingDownloadFallback)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

            case .ready:
                Text(texts.onboardingReadyTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UITheme.foreground)

                Text(texts.onboardingDownloadReadyHelp)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .padding(.top, 4)

            case .failed(let message):
                HStack(spacing: 8) {
                    Text(texts.onboardingDownloadFailedTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(UITheme.foreground)

                    Spacer(minLength: 6)

                    Button {
                        model.prepareMLXModel()
                    } label: {
                        Text(texts.onboardingRetry)
                    }
                    .buttonStyle(.plain)
                    .uiThemeField(height: 26)
                }

                if !message.isEmpty {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(UITheme.muted)
                        .lineLimit(2)
                        .padding(.top, 3)
                }

                Text(texts.onboardingDownloadFallback)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)

            case .idle:
                Text(texts.onboardingPreparingTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UITheme.foreground)

                ProgressView()
                    .controlSize(.small)
                    .tint(UITheme.accent)
                    .padding(.vertical, 6)

                Text(texts.onboardingDownloadFallback)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .background(UITheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: UITheme.controlRadius))
    }

    private var historyStep: some View {
        splitStep(title: texts.onboardingHistoryTitle, intro: texts.onboardingHistoryIntro) {
            if let historyFeedback {
                Text(historyFeedback)
                    .font(.system(size: 12))
                    .foregroundStyle(UITheme.muted)
            }
        } visual: {
            historyPreview
        }
    }

    private var historyPreview: some View {
        OnboardingHistoryPreview(
            entries: showsSamples ? sampleEntries : Array(history.entries.prefix(3)),
            showsSamples: showsSamples,
            texts: texts,
            onCopy: copy,
            onDelete: delete
        )
    }

    private var footer: some View {
        HStack(spacing: 8) {
            DialogButton(
                title: texts.onboardingSkip,
                style: .quiet,
                action: finish
            )

            Spacer(minLength: 0)

            HStack(spacing: 7) {
                if step > 1 {
                    DialogButton(
                        title: texts.onboardingBack,
                        action: {
                            step -= 1
                            hotkeyFeedback = nil
                        }
                    )
                }

                DialogButton(
                    title: step == totalSteps ? texts.onboardingDone : texts.onboardingNext,
                    style: .primary,
                    action: advance
                )
            }
        }
        .padding(.horizontal, 19)
        .padding(.top, 11)
        .padding(.bottom, 14)
        .frame(minHeight: 57)
    }

    private var endedView: some View {
        VStack(spacing: 0) {
            splitStep(title: texts.onboardingDemoEnded, intro: texts.onboardingDemoEndedDetail) {
                if let historyFeedback {
                    Text(historyFeedback)
                        .font(.system(size: 12))
                        .foregroundStyle(UITheme.muted)
                }
            } visual: {
                historyPreview
            }
            .padding(24)
            .frame(maxHeight: .infinity)

            hairline

            HStack(spacing: 8) {
                Spacer()
                DialogButton(title: texts.onboardingRestartDemo, action: restartDemo)
                DialogButton(title: texts.onboardingClose, style: .primary, action: onClose)
            }
            .padding(18)
        }
    }

    private func choose(_ engine: RecognitionEngine) {
        guard settings.recognitionEngine != engine else {
            if engine == .gigaAM {
                model.prepareMLXModel()
            }
            return
        }

        settings.recognitionEngine = engine
        if engine == .gigaAM {
            model.prepareMLXModel()
        }
    }

    private func toggleHotkeyCapture() {
        if isCapturingHotkey {
            isCapturingHotkey = false
            return
        }

        hotkeyFeedback = nil
        isCapturingHotkey = true
    }

    private func captureHotkey(_ hotkey: Hotkey) {
        isCapturingHotkey = false
        if model.applyHotkey(hotkey) {
            hotkeyFeedback = texts.hotkeySavedFeedback
            trialStatus = .idle
        } else {
            hotkeyFeedback = texts.hotkeyFailedFeedback
        }
    }

    private func handleStateChange(from oldState: AppState, to newState: AppState) {
        guard model.isOnboardingActive else {
            return
        }

        if newState == .recording {
            hotkeyFeedback = nil
            trialStatus = .listening
        } else if newState == .transcribing {
            trialStatus = .transcribing
        } else if newState == .idle, oldState == .transcribing {
            trialStatus = model.testDictationResult == .saved ? .saved : .failed
        } else if case .error = newState {
            trialStatus = .failed
        }
    }

    private func advance() {
        isCapturingHotkey = false
        if step == totalSteps {
            finish()
        } else {
            step += 1
        }
    }

    private func finish() {
        isCapturingHotkey = false
        if isDemo {
            withAnimation(.easeOut(duration: 0.16)) {
                isFinished = true
            }
        } else {
            onComplete()
        }
    }

    private func restartDemo() {
        withAnimation(.easeOut(duration: 0.16)) {
            isFinished = false
            step = 1
            isCapturingHotkey = false
            hotkeyFeedback = nil
            trialStatus = .idle
            historyFeedback = nil
            sampleEntries = texts.onboardingHistorySamples.map { DictationEntry(text: $0) }
            showsSamples = history.entries.isEmpty
        }
    }

    private func copy(_ entry: DictationEntry) {
        historyFeedback = model.copyHistoryEntry(entry)
            ? texts.onboardingCopied
            : texts.copyFailedFeedback
    }

    private func delete(_ entry: DictationEntry) {
        if showsSamples {
            sampleEntries.removeAll { $0.id == entry.id }
        } else {
            history.remove(entry)
        }
        historyFeedback = texts.deletedFeedback
    }

    private enum TrialStatus {
        case idle
        case listening
        case transcribing
        case saved
        case failed
    }
}

private struct OnboardingKeycap: View {
    let part: String
    let language: InterfaceLanguage
    let isActive: Bool

    private var symbol: String {
        part.split(separator: " ").last.map(String.init) ?? part
    }

    private var caption: String? {
        guard part.hasPrefix("правый ") || part.hasPrefix("Right ") else {
            return nil
        }

        let name: String
        switch symbol {
        case "⌃": name = "Control"
        case "⌥": name = "Option"
        case "⇧": name = "Shift"
        case "⌘": name = "Command"
        default: name = ""
        }

        guard !name.isEmpty else {
            return nil
        }

        return language == .ru ? "правый \(name)" : "Right \(name)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(UITheme.foreground)

            if let caption {
                Text(caption)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(UITheme.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minWidth: caption == nil ? 44 : 86, minHeight: 48)
        .background(
            isActive ? UITheme.accentSoft : UITheme.surface,
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isActive ? UITheme.accentBorder : UITheme.border,
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.06), radius: 3, x: 0, y: 2)
    }
}

/// Miniature desktop used to demonstrate the hotkey and the menu bar.
private struct OnboardingDesktop<Toolbar: View, Content: View>: View {
    @ViewBuilder let toolbar: () -> Toolbar
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                toolbar()
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(UITheme.desktopBar)

            Rectangle().fill(UITheme.desktopBorder).frame(height: 1)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .frame(height: 208)
        .background(UITheme.desktop)
        .clipShape(RoundedRectangle(cornerRadius: UITheme.fieldRadius))
        .overlay {
            RoundedRectangle(cornerRadius: UITheme.fieldRadius)
                .strokeBorder(UITheme.desktopBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

private struct OnboardingHistoryPreview: View {
    let entries: [DictationEntry]
    let showsSamples: Bool
    let texts: Texts
    let onCopy: (DictationEntry) -> Void
    let onDelete: (DictationEntry) -> Void

    @State private var isMenuVisible = true

    var body: some View {
        OnboardingDesktop {
            PanelIconButton(icon: .mic, help: texts.historyTitle) {
                isMenuVisible.toggle()
            }
            .background(
                isMenuVisible ? UITheme.accentSoft : .clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .accessibilityAddTraits(isMenuVisible ? .isSelected : [])
        } content: {
            if isMenuVisible {
                menu
                    .padding(8)
            }
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(texts.historyTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(UITheme.foreground)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                if showsSamples && !entries.isEmpty {
                    Text(texts.onboardingHistorySampleLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(UITheme.muted)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 30)

            if entries.isEmpty {
                Text(texts.noDictationsTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(UITheme.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
            } else {
                ForEach(entries) { entry in
                    HistoryRow(
                        entry: entry,
                        terms: [],
                        texts: texts,
                        onCopy: { onCopy(entry) },
                        onDelete: { onDelete(entry) }
                    )
                }
            }
        }
        .padding(6)
        .frame(width: 342, alignment: .leading)
        .background(UITheme.panelTint, in: RoundedRectangle(cornerRadius: UITheme.fieldRadius))
        .overlay {
            RoundedRectangle(cornerRadius: UITheme.fieldRadius)
                .strokeBorder(UITheme.menuBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.10), radius: 8, x: 0, y: 4)
    }
}
