//
//  SettingsView.swift
//  dictation helper
//

import AppKit
import Carbon
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case advanced

    var id: String { rawValue }
}

struct SettingsView: View {
    @ObservedObject var model: DictationModel
    @ObservedObject private var settings: AppSettings

    @State private var tab: SettingsTab
    @State private var isRecordingHotkey = false
    @State private var hotkeyFeedback: String?
    @State private var chunkLengthText = ""
    @FocusState private var isChunkLengthFocused: Bool

    init(model: DictationModel, initialTab: SettingsTab = .general) {
        self.model = model
        _settings = ObservedObject(wrappedValue: model.settings)
        _tab = State(initialValue: initialTab)
    }

    private var texts: Texts {
        settings.texts
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabs

            ScrollView {
                Group {
                    switch tab {
                    case .general:
                        generalPage
                    case .advanced:
                        advancedPage
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.automatic)

            if let feedbackText {
                Text(feedbackText)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .transition(.opacity)
            }

            Rectangle().fill(UITheme.separator).frame(height: 1)
            footer
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(UITheme.surface)
        .environment(\.colorScheme, .light)
        .background(WindowTitleSetter(title: texts.settingsTitle))
        .background(
            KeyCaptureView(isRecording: $isRecordingHotkey) { hotkey in
                hotkeyFeedback = model.applyHotkey(hotkey)
                    ? texts.hotkeySavedFeedback
                    : texts.hotkeyFailedFeedback
                isRecordingHotkey = false
            }
        )
        .onAppear {
            model.refreshAudioInputDevices()
            model.refreshPermissionMessage()
            syncChunkLengthText()
        }
        .onChange(of: settings.recognitionSegmentSeconds) { _, _ in
            if !isChunkLengthFocused {
                syncChunkLengthText()
            }
        }
        .onChange(of: settings.interfaceLanguage) { _, _ in
            syncChunkLengthText()
        }
        .onChange(of: isRecordingHotkey) { _, isRecording in
            model.isHotkeyCaptureActive = isRecording
        }
        .onDisappear {
            isRecordingHotkey = false
            model.isHotkeyCaptureActive = false
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { item in
                Button {
                    guard item != tab else { return }
                    isRecordingHotkey = false
                    hotkeyFeedback = nil
                    tab = item
                } label: {
                    Text(title(for: item))
                        .font(.system(size: 12, weight: tab == item ? .semibold : .regular))
                        .foregroundStyle(tab == item ? UITheme.foreground : UITheme.muted)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(
                            tab == item ? UITheme.surface : .clear,
                            in: RoundedRectangle(cornerRadius: UITheme.controlRadius)
                        )
                        .shadow(
                            color: tab == item ? .black.opacity(0.06) : .clear,
                            radius: 2,
                            x: 0,
                            y: 1
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(4)
        .background(UITheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: UITheme.fieldRadius))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var generalPage: some View {
        VStack(spacing: 14) {
            SettingsGroup {
                SettingRow(label: texts.hotkeyLabel) {
                    HStack(spacing: 6) {
                        KeycapText(text: settings.hotkey.displayName(in: texts.language))

                        DialogButton(
                            title: isRecordingHotkey ? texts.cancelAction : texts.changeAction
                        ) {
                            hotkeyFeedback = nil
                            isRecordingHotkey.toggle()
                        }
                    }
                }

                SettingRow(label: texts.recognitionEngineLabel) {
                    Picker(texts.recognitionEngineLabel, selection: $settings.recognitionEngine) {
                        ForEach(RecognitionEngine.allCases, id: \.self) { engine in
                            Text(engineTitle(engine)).tag(engine)
                        }
                    }
                    .settingsPickerStyle()
                    .disabled(!model.canChangeRecognitionEngine)
                }

                if settings.recognitionEngine == .gigaAM || model.mlxModelState.isPreparing {
                    mlxModelRow
                }

                SettingRow(label: texts.languageLabel) {
                    if settings.recognitionEngine == .gigaAM {
                        Text(texts.bilingualRecognitionLanguage)
                            .font(.system(size: 12))
                            .foregroundStyle(UITheme.muted)
                            .frame(width: 156, alignment: .leading)
                    } else {
                        recognitionLanguageMenu
                    }
                }

                SettingRow(label: texts.interfaceLanguageLabel) {
                    Picker(texts.interfaceLanguageLabel, selection: $settings.interfaceLanguage) {
                        ForEach(InterfaceLanguage.allCases) { language in
                            Text(language.displayName).tag(language)
                        }
                    }
                    .settingsPickerStyle()
                }

                SettingRow(label: texts.microphoneLabel) {
                    Picker(texts.microphoneLabel, selection: $settings.audioInputDeviceUID) {
                        Text(texts.defaultMicrophone).tag("")

                        ForEach(model.audioInputDevices) { device in
                            Text(device.name).tag(device.id)
                        }

                        if !settings.audioInputDeviceUID.isEmpty,
                           !model.audioInputDevices.contains(where: { $0.id == settings.audioInputDeviceUID }) {
                            Text(texts.unavailableMicrophone)
                                .tag(settings.audioInputDeviceUID)
                                .disabled(true)
                        }
                    }
                    .settingsPickerStyle()
                }
            }

            SettingsGroup {
                toggleRow(
                    title: texts.autoPasteLabel,
                    isOn: $settings.autoPaste
                )
                toggleRow(
                    title: texts.restoreClipboardLabel,
                    isOn: $settings.restoreClipboard
                )
                .disabled(!settings.autoPaste)
            }
        }
    }

    private var recognitionLanguageMenu: some View {
        Picker(
            texts.languageLabel,
            selection: Binding(
                get: { settings.localeIdentifier == "en-US" ? "en-US" : "ru-RU" },
                set: { settings.localeIdentifier = $0 }
            )
        ) {
            Text(texts.russianLanguage).tag("ru-RU")
            Text(texts.englishLanguage).tag("en-US")
        }
        .settingsPickerStyle()
    }

    private func engineTitle(_ engine: RecognitionEngine) -> String {
        switch engine {
        case .apple: texts.appleRecognitionEngine
        case .gigaAM: "GigaAM v4 (MLX)"
        }
    }

    private var mlxModelRow: some View {
        let modelState = model.mlxModelState
        return VStack(alignment: .leading, spacing: 4) {
            SettingRow(label: engineTitle(.gigaAM)) {
                switch modelState {
                case .idle, .failed:
                    Button {
                        model.prepareMLXModel()
                    } label: {
                        Text(texts.prepareGigaAMAction)
                    }
                    .buttonStyle(.plain)
                    .uiThemeField()
                    .disabled(!model.canChangeRecognitionEngine)
                case .preparing(let progress):
                    mlxModelProgress(progress)
                case .ready:
                    Text(texts.mlxModelReady)
                        .foregroundStyle(UITheme.muted)
                }
            }

            if settings.recognitionEngine == .gigaAM && model.usesSystemSpeechRecognition {
                Text(texts.appleRecognitionUntilReady)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if case .failed(let message) = modelState {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func mlxModelProgress(_ progress: MLXModelProgress?) -> some View {
        if let progress, progress.phase == .downloading, let fraction = progress.fraction {
            HStack(spacing: 8) {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .tint(UITheme.accent)
                    .frame(width: 112)
                    .accessibilityLabel(texts.downloadingMLXModel)
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(UITheme.muted)
                    .accessibilityHidden(true)
            }
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(progress?.phase == .initializing ? texts.initializingMLXModel : texts.preparingMLXModel)
            }
        }
    }

    @ViewBuilder
    private var advancedPage: some View {
        VStack(spacing: 14) {
            SettingsGroup {
                SettingRow(label: texts.chunkLengthLabel) {
                    HStack(spacing: 4) {
                        TextField("", text: $chunkLengthText)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .focused($isChunkLengthFocused)
                            .frame(width: 28)
                            .uiThemeField(isFocused: isChunkLengthFocused)
                            .accessibilityLabel(texts.chunkLengthLabel)
                            .accessibilityHint(texts.secondsUnit)
                            .onChange(of: chunkLengthText) { _, newValue in
                                let digits = newValue.filter(\.isNumber)
                                if digits != newValue {
                                    chunkLengthText = digits
                                }
                            }
                            .onSubmit { commitChunkLength() }
                            .onChange(of: isChunkLengthFocused) { _, focused in
                                if !focused {
                                    commitChunkLength()
                                }
                            }

                        Text(texts.secondsUnit)
                            .font(.system(size: 11))
                            .foregroundStyle(UITheme.muted)
                            .frame(minWidth: 12, alignment: .leading)
                    }
                }

                SettingRow(label: texts.chipWidthLabel) {
                    HStack(spacing: 6) {
                        Slider(
                            value: Binding(
                                get: { settings.chipMaxWidth },
                                set: { settings.chipMaxWidth = ($0 / 10).rounded() * 10 }
                            ),
                            in: 140.0...380.0
                        )
                            .tint(UITheme.accent)
                            .frame(width: 106)
                            .accessibilityLabel(texts.chipWidthLabel)

                        Text(texts.chipWidthValue(Int(settings.chipMaxWidth.rounded())))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(UITheme.muted)
                            .frame(minWidth: 38, alignment: .trailing)
                    }
                }
            }

            SettingsGroup(title: texts.permissionsTitle) {
                permissionRow(texts.microphonePermission) {
                    Task { await model.openMicrophoneSettings() }
                }
                if model.usesSystemSpeechRecognition {
                    permissionRow(texts.speechPermission) {
                        Task { await model.openSpeechSettings() }
                    }
                }
                permissionRow(texts.accessibilityPermission) {
                    model.openAccessibilitySettings()
                }
            }

            if model.needsAccessibilityPermission {
                Text(texts.accessibilityNotice)
                    .font(.system(size: 11))
                    .foregroundStyle(UITheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            #if DEBUG
            SettingsGroup(title: texts.developerSectionTitle) {
                toggleRow(
                    title: texts.onboardingDemoToggle,
                    isOn: $settings.onboardingDemoEnabled
                )

                SettingRow(label: texts.onboardingDemoShowNow) {
                    Button {
                        model.showOnboarding()
                    } label: {
                        Text(texts.openAction)
                    }
                    .buttonStyle(.plain)
                    .uiThemeField()
                }
            }
            #endif

            DialogButton(title: texts.quitAction, style: .quiet, action: model.quit)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            DialogButton(title: primaryTitle, style: .primary, action: performPrimaryAction)
                .disabled(!isPrimaryEnabled)

            if model.state == .recording {
                DialogButton(title: texts.cancelRecordingAction, style: .quiet, action: model.cancelRecording)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    private var primaryTitle: String {
        if model.isPreparingRecording {
            return texts.preparingRecording
        }

        switch model.state {
        case .recording:
            return texts.stopRecordingAction
        case .transcribing:
            return texts.transcribingAction
        case .idle, .pasted, .copied, .error:
            return texts.testDictationAction
        }
    }

    private var isPrimaryEnabled: Bool {
        !model.isPreparingRecording && model.state != .transcribing
    }

    private func performPrimaryAction() {
        hotkeyFeedback = nil
        switch model.state {
        case .recording:
            Task { await model.stopRecording() }
        case .idle, .pasted, .copied, .error:
            Task { await model.startTestDictation() }
        case .transcribing:
            break
        }
    }

    private var feedbackText: String? {
        if isRecordingHotkey {
            return texts.hotkeyCaptureHint
        }

        if let hotkeyFeedback { return hotkeyFeedback }

        switch model.testDictationResult {
        case .saved:
            return texts.dictationSavedFeedback
        case .failed:
            return texts.dictationFailedFeedback
        case nil:
            return nil
        }
    }

    private func title(for tab: SettingsTab) -> String {
        switch tab {
        case .general:
            return texts.generalTab
        case .advanced:
            return texts.advancedTab
        }
    }

    private func toggleRow(title: String, isOn: Binding<Bool>) -> some View {
        SettingRow(label: title) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(UITheme.accent)
        }
    }

    private func permissionRow(_ title: String, action: @escaping () -> Void) -> some View {
        SettingRow(label: title) {
            DialogButton(title: texts.openAction, action: action)
                .accessibilityLabel("\(texts.openAction) · \(title)")
        }
    }

    private func syncChunkLengthText() {
        chunkLengthText = "\(Int(settings.recognitionSegmentSeconds.rounded()))"
    }

    private func commitChunkLength() {
        let entered = Int(chunkLengthText) ?? Int(settings.recognitionSegmentSeconds.rounded())
        let clamped = min(max(entered, 4), 40)
        settings.recognitionSegmentSeconds = Double(clamped)
        chunkLengthText = "\(clamped)"
    }
}

private extension View {
    func settingsPickerStyle() -> some View {
        pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 156)
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String?
    let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(UITheme.muted)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
            }

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingRow<Content: View>: View {
    let label: String
    let content: Content

    init(label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(UITheme.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            content
        }
        .frame(minHeight: 40)
    }
}

private struct KeycapText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(UITheme.muted)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(UITheme.surface, in: RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(UITheme.border, lineWidth: 1)
            }
    }
}

private struct WindowTitleSetter: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> TitleView {
        let view = TitleView()
        view.title = title
        return view
    }

    func updateNSView(_ nsView: TitleView, context: Context) {
        nsView.title = title
    }

    final class TitleView: NSView {
        var title = "" {
            didSet { apply() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            window?.title = title
        }
    }
}

struct KeyCaptureView: NSViewRepresentable {
    @Binding var isRecording: Bool
    let onCapture: (Hotkey) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if isRecording {
            if context.coordinator.monitor == nil {
                context.coordinator.startMonitoring(onCapture: onCapture) {
                    isRecording = false
                }
            }
        } else {
            context.coordinator.stopMonitoring()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    class Coordinator {
        var monitor: Any?

        func startMonitoring(onCapture: @escaping (Hotkey) -> Void, onCancel: @escaping () -> Void) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 {
                    onCancel()
                    return nil
                }

                let flags = event.modifierFlags
                let hasModifier = flags.intersection([.command, .option, .control, .shift]).rawValue != 0
                guard hasModifier else {
                    return nil
                }

                var hotkeyFlags: UInt64 = 0
                if flags.contains(.command) { hotkeyFlags |= UInt64(cmdKey) }
                if flags.contains(.option) { hotkeyFlags |= UInt64(optionKey) }
                if flags.contains(.control) { hotkeyFlags |= UInt64(controlKey) }
                if flags.contains(.shift) { hotkeyFlags |= UInt64(shiftKey) }
                let rawFlags = flags.rawValue
                if rawFlags & UInt(rightOptionKey) != 0 { hotkeyFlags |= UInt64(optionKey | rightOptionKey) }
                if rawFlags & UInt(rightControlKey) != 0 { hotkeyFlags |= UInt64(controlKey | rightControlKey) }
                if rawFlags & UInt(rightShiftKey) != 0 { hotkeyFlags |= UInt64(shiftKey | rightShiftKey) }

                let hotkey = Hotkey(modifierFlags: hotkeyFlags, keyCode: event.keyCode)
                onCapture(hotkey)
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        deinit {
            stopMonitoring()
        }
    }
}
