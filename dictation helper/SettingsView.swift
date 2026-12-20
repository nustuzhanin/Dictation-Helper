//
//  SettingsView.swift
//  dictation helper
//
//  v3 three-tab settings window: 520×560, fixed footer and a native
//  translucency surface. All business actions still go through DictationModel.
//

import AppKit
import Carbon
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: DictationModel
    @ObservedObject var state: SettingsModel
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var history: HistoryStore

    @FocusState private var isChunkLengthFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: DictationModel, state: SettingsModel) {
        self.model = model
        self.state = state
        _settings = ObservedObject(wrappedValue: model.settings)
        _history = ObservedObject(wrappedValue: model.history)
    }

    private var texts: Texts { settings.texts }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: SettingsLayout.tabPickerTop)

            tabPicker
                .frame(width: SettingsLayout.tabPickerSize.width, height: SettingsLayout.tabPickerSize.height)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AXID.Settings.tabs)

            Color.clear.frame(height: 16)

            ScrollView {
                Group {
                    switch state.tab {
                    case .general:
                        generalPage
                    case .advanced:
                        advancedPage
                    case .speech:
                        speechPage
                    }
                }
                .id(state.tab)
                .transition(.opacity)
                .padding(.horizontal, SettingsLayout.horizontalPadding)
                .padding(.top, 8)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.automatic)
            .animation(
                reduceMotion ? nil : .easeInOut(duration: SettingsLayout.tabFadeDuration),
                value: state.tab
            )

            if let failure = model.startFailure {
                startFailureBanner(failure)
            }

            footer
        }
        .frame(width: SettingsLayout.windowSize.width, height: SettingsLayout.windowSize.height, alignment: .top)
        .background(
            KeyCaptureView(isRecording: $state.isRecordingHotkey) { hotkey in
                state.captureHotkey(hotkey)
            }
        )
        .onAppear {
            model.refreshAudioInputDevices()
            model.refreshPermissionStatus(force: true)
            state.syncChunkLengthFromSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissionStatus(force: true)
        }
        .onChange(of: state.isRecordingHotkey) { _, recording in
            model.isHotkeyCaptureActive = recording
        }
        .onChange(of: state.tab) { _, _ in
            state.isRecordingHotkey = false
            model.isHotkeyCaptureActive = false
        }
        .onChange(of: settings.recognitionSegmentSeconds) { _, newValue in
            if !isChunkLengthFocused,
               abs(newValue - state.lastSavedChunkLength) > 1e-9 {
                state.syncChunkLengthFromSettings()
            }
        }
        .onDisappear {
            state.isRecordingHotkey = false
            model.isHotkeyCaptureActive = false
        }
        .alert(
            texts.historyClearTitle,
            isPresented: Binding(
                get: { state.isShowingHistoryClear },
                set: { if !$0 { state.cancelHistoryClear() } }
            )
        ) {
            Button(texts.cancelAction, role: .cancel) { state.cancelHistoryClear() }
            Button(texts.historyClearConfirm, role: .destructive) { state.confirmHistoryClear() }
        } message: {
            Text(texts.historyClearMessage(history.entries.count))
        }
        .alert(
            texts.historyLimitConfirmTitle,
            isPresented: Binding(
                get: { state.pendingHistoryLimit != nil },
                set: { if !$0 { state.cancelHistoryLimitChange() } }
            )
        ) {
            Button(texts.cancelAction, role: .cancel) { state.cancelHistoryLimitChange() }
            Button(texts.historyLimitConfirmAction, role: .destructive) {
                state.confirmHistoryLimitChange()
            }
        } message: {
            Text(texts.historyLimitConfirmMessage(
                limit: state.pendingHistoryLimit ?? settings.historyLimit,
                removed: state.pendingHistoryLimitRemovedCount
            ))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AXID.Settings.root)
    }

    // MARK: Tabs and footer

    private var tabPicker: some View {
        HStack(spacing: 0) {
            ForEach(SettingsTab.allCases) { item in
                let selected = item == state.tab
                Button {
                    state.selectTab(item)
                } label: {
                    Text(item.title(texts))
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color(nsColor: selected ? .labelColor : .secondaryLabelColor))
                        .frame(width: item.width, height: SettingsLayout.tabPickerSize.height)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .shadow(color: .black.opacity(0.12), radius: 2, x: 0, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(item.accessibilityIdentifier)
            }
        }
        .padding(0)
        .background(
            Color.primary.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func startFailureBanner(_ failure: DictationStartFailure) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(texts.startFailureMessage(failure))
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .labelColor))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("settings.startFailure")
            if model.canOpenSettingsForStartFailure {
                Button(texts.openSystemSettingsAction) {
                    model.openSettingsForStartFailure()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
                .fixedSize()
                .accessibilityIdentifier("settings.startFailure.openSettings")
            }
            Button {
                model.dismissStartFailure()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .accessibilityLabel(texts.cancelAction)
        }
        .padding(.horizontal, SettingsLayout.horizontalPadding)
        .padding(.vertical, 8)
        .frame(width: SettingsLayout.windowSize.width)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .overlay(alignment: .top) { hairline }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            SettingsActionButton(
                title: state.primaryTitle,
                kind: .primary,
                width: SettingsLayout.footerButtonSize.width,
                height: SettingsLayout.footerButtonSize.height,
                fontSize: 13
            ) {
                state.performPrimaryAction()
            }
            .disabled(!state.isPrimaryEnabled)
            .accessibilityIdentifier(AXID.Settings.testDictationButton)

            Spacer(minLength: 0)

            Text(state.versionLabel)
                .font(.system(size: 12))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .monospacedDigit()
                .lineLimit(1)
                .textSelection(.enabled)
                .accessibilityIdentifier(AXID.Settings.version)
        }
        .padding(.horizontal, SettingsLayout.horizontalPadding)
        .frame(height: SettingsLayout.footerHeight)
        .overlay(alignment: .top) {
            hairline
        }
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
    }

    // MARK: General

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: SettingsLayout.sectionSpacing) {
            SettingsGroupCard(title: texts.settingsDictationSection) {
                SettingRow(label: texts.hotkeyLabel) {
                    HStack(spacing: 6) {
                        keycaps
                        SettingsActionButton(
                            title: state.isRecordingHotkey ? texts.cancelAction : texts.changeAction,
                            kind: .secondary,
                            width: SettingsLayout.changeHotkeyButtonSize.width,
                            height: SettingsLayout.changeHotkeyButtonSize.height,
                            fontSize: 12
                        ) {
                            state.toggleHotkeyCapture()
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AXID.Settings.shortcut)

                SettingRow(label: texts.microphoneLabel, showSeparator: false) {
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
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.regular)
                    .frame(width: SettingsLayout.controlWidth, height: SettingsLayout.controlHeight)
                    .help(currentMicrophoneName)
                    .accessibilityLabel(texts.microphoneLabel)
                    .accessibilityIdentifier(AXID.Settings.microphonePicker)
                }
            }

            SettingsGroupCard(title: texts.settingsRecognitionSection) {
                SettingRow(label: texts.settingsModelLabel) {
                    Picker(texts.settingsModelLabel, selection: $settings.selectedModelID) {
                        ForEach(state.availableModels) { descriptor in
                            Text(state.modelLabel(for: descriptor)).tag(descriptor.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.regular)
                    .frame(width: SettingsLayout.controlWidth, height: SettingsLayout.controlHeight)
                    .disabled(!model.canChangeRecognitionEngine || state.availableModels.count <= 1)
                    .accessibilityLabel(texts.settingsModelLabel)
                    .accessibilityIdentifier(AXID.Settings.modelPicker)
                }

                if state.showsMLXStatus {
                    mlxStatusRow
                }

                SettingRow(label: texts.languagesLabel) {
                    Text(state.languageSummary)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: SettingsLayout.controlWidth, alignment: .leading)
                        .help(state.languageSummary)
                        .accessibilityLabel(state.languageSummary)
                        .accessibilityIdentifier(AXID.Settings.languages)
                }

                Button {
                    model.showModelLibrary()
                } label: {
                    Text(texts.manageModelsAction)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(nsColor: .linkColor))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: SettingsLayout.rowHeight)
                        .padding(.horizontal, SettingsLayout.groupPadding)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AXID.Settings.manageModels)
            }

            SettingsGroupCard(title: texts.settingsInterfaceSection) {
                SettingRow(label: texts.interfaceLanguageLabel) {
                    Picker(texts.interfaceLanguageLabel, selection: $settings.interfaceLanguage) {
                        ForEach(InterfaceLanguage.allCases) { language in
                            Text(language.displayName).tag(language)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.regular)
                    .frame(width: SettingsLayout.controlWidth, height: SettingsLayout.controlHeight)
                    .accessibilityLabel(texts.interfaceLanguageLabel)
                    .accessibilityIdentifier(AXID.Settings.interfaceLanguage)
                }

                toggleRow(
                    title: texts.autoPasteLabel,
                    isOn: $settings.autoPaste,
                    identifier: AXID.Settings.autoPasteToggle
                )

                toggleRow(
                    title: texts.restoreClipboardLabel,
                    isOn: $settings.restoreClipboard,
                    identifier: AXID.Settings.restoreClipboardToggle,
                    showSeparator: false
                )
            }

            if let feedback = state.feedbackText {
                Text(feedback)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .accessibilityIdentifier("settings.feedback")
            }

            if let message = model.copyFailureMessage {
                HStack(spacing: 8) {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.copyFailure")
                    if model.lastCopyFailureTranscript != nil {
                        Button(texts.copyAction) {
                            _ = model.copyLastTranscript()
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                        .accessibilityIdentifier("settings.copyFailure.retry")
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private var keycaps: some View {
        let parts = settings.hotkey.displayParts(in: texts.language)
        return HStack(spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Text("+")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .padding(.horizontal, 6)
                }
                Text(part)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .frame(height: SettingsLayout.keycapHeight)
                    .background(
                        Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    }
            }
        }
    }

    private var currentMicrophoneName: String {
        guard !settings.audioInputDeviceUID.isEmpty else { return texts.defaultMicrophone }
        return model.audioInputDevices.first { $0.id == settings.audioInputDeviceUID }?.name
            ?? texts.unavailableMicrophone
    }

    private var mlxStatusRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if let status = state.mlxStatusText {
                    Text(status)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .accessibilityIdentifier("settings.modelStatus")
                }
                Spacer(minLength: 4)
                if state.canRetryModelDownload {
                    SettingsActionButton(
                        title: texts.setupRetry,
                        kind: .secondary,
                        width: 86,
                        height: 24,
                        fontSize: 12
                    ) {
                        state.retrySelectedModelDownload()
                    }
                    .accessibilityIdentifier("settings.modelRetry")
                }
            }
            if state.mlxDownloadFraction == nil, state.showsMLXStatus, state.canRetryModelDownload == false {
                ProgressView()
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .frame(maxWidth: SettingsLayout.controlWidth)
            } else if let fraction = state.mlxDownloadFraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .tint(Color(nsColor: .controlAccentColor))
                    .frame(maxWidth: SettingsLayout.controlWidth)
            }
            if let active = state.modelStatusActiveLine {
                Text(active)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
            if let failure = state.mlxFailureMessage, !failure.isEmpty {
                Text(failure)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, SettingsLayout.groupPadding)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { hairline }
    }

    // MARK: Advanced

    private var advancedPage: some View {
        VStack(alignment: .leading, spacing: SettingsLayout.sectionSpacing) {
            SettingsGroupCard(title: texts.settingsRecordingSection) {
                SettingRow(label: texts.chunkLengthLabel) {
                    HStack(spacing: SettingsLayout.chunkUnitGap) {
                        chunkLengthControl
                        Text(texts.secondsUnit)
                            .font(.system(size: 13))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                }

                SettingRow(label: texts.overlayPositionLabel, showSeparator: false) {
                    Picker(texts.overlayPositionLabel, selection: $settings.overlayPosition) {
                        ForEach(OverlayPosition.allCases) { position in
                            Text(texts.overlayPositionName(position)).tag(position)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.regular)
                    .frame(width: SettingsLayout.compactControlWidth, height: SettingsLayout.controlHeight)
                    .accessibilityLabel(texts.overlayPositionLabel)
                    .accessibilityIdentifier(AXID.Settings.overlayPositionPicker)
                }
            }

            if let feedback = state.chunkLengthFeedback {
                Text(feedback)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .accessibilityIdentifier("advanced.chunk.feedback")
            }

            SettingsGroupCard(title: texts.settingsHistorySection) {
                toggleRow(
                    title: texts.historySaveLabel,
                    subtitle: texts.historySaveHint,
                    isOn: $settings.historyEnabled,
                    identifier: "settings.historyEnabledToggle"
                )

                SettingRow(label: texts.historyLimitLabel) {
                    Picker(
                        texts.historyLimitLabel,
                        selection: Binding(
                            get: { settings.historyLimit },
                            set: { state.requestHistoryLimit($0) }
                        )
                    ) {
                        ForEach(HistoryStore.allowedLimits, id: \.self) { limit in
                            Text(texts.historyLimitValue(limit)).tag(limit)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.regular)
                    .frame(width: SettingsLayout.compactControlWidth, height: SettingsLayout.controlHeight)
                    .disabled(!settings.historyEnabled)
                    .accessibilityLabel(texts.historyLimitLabel)
                    .accessibilityIdentifier("settings.historyLimitPicker")
                }

                SettingRow(label: texts.historyStoredCount(history.entries.count), showSeparator: false) {
                    SettingsActionButton(
                        title: texts.historyClearAction,
                        kind: .secondary,
                        width: 168,
                        height: 24,
                        fontSize: 12
                    ) {
                        state.requestHistoryClear()
                    }
                    .disabled(history.entries.isEmpty)
                    .accessibilityIdentifier("settings.historyClearButton")
                }
            }

            if let error = state.historyErrorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .systemRed))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.history.error")
                    Spacer(minLength: 6)
                    if history.lastError != nil {
                        Button {
                            state.dismissHistoryError()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .accessibilityLabel(texts.cancelAction)
                    }
                }
                .padding(.horizontal, 2)
            }

            SettingsGroupCard(title: texts.permissionsTitle) {
                SettingRow(label: texts.microphonePermission) {
                    SettingsActionButton(
                        title: texts.openAction,
                        kind: .secondary,
                        width: SettingsLayout.permissionButtonSize.width,
                        height: SettingsLayout.permissionButtonSize.height,
                        fontSize: 12
                    ) {
                        Task { await model.openMicrophoneSettings() }
                    }
                    .accessibilityLabel("\(texts.openAction) · \(texts.microphonePermission)")
                    .accessibilityIdentifier(AXID.Settings.microphonePermission)
                }

                SettingRow(label: texts.accessibilityPermission, showSeparator: false) {
                    SettingsActionButton(
                        title: texts.openAction,
                        kind: .secondary,
                        width: SettingsLayout.permissionButtonSize.width,
                        height: SettingsLayout.permissionButtonSize.height,
                        fontSize: 12
                    ) {
                        model.openAccessibilitySettings()
                    }
                    .accessibilityLabel("\(texts.openAction) · \(texts.accessibilityPermission)")
                    .accessibilityIdentifier(AXID.Settings.accessibilityPermission)
                }
            }

            SettingsActionButton(
                title: texts.quitAction,
                kind: .secondary,
                width: SettingsLayout.quitButtonSize.width,
                height: SettingsLayout.quitButtonSize.height,
                fontSize: 13
            ) {
                state.quit()
            }
            .accessibilityIdentifier(AXID.Settings.quitButton)
            .padding(.top, 8)

            if let feedback = state.feedbackText {
                Text(feedback)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }

    private var chunkLengthControl: some View {
        HStack(spacing: 0) {
            TextField("", text: $state.chunkLengthText)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(Color(nsColor: .labelColor))
                .frame(width: 44, height: SettingsLayout.controlHeight)
                .padding(.leading, 5)
                .focused($isChunkLengthFocused)
                .onSubmit { state.commitChunkLength() }
                .onChange(of: isChunkLengthFocused) { _, focused in
                    if !focused { state.commitChunkLength() }
                }
                .accessibilityLabel(texts.chunkLengthLabel)
                .accessibilityHint(texts.secondsUnit)
                .accessibilityIdentifier(AXID.Settings.chunkLengthField)

            VStack(spacing: 0) {
                stepperButton(systemName: "chevron.up", identifier: AXID.Settings.chunkLengthIncrement) {
                    isChunkLengthFocused = false
                    state.incrementChunkLength()
                }
                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.6))
                    .frame(width: 14, height: 0.5)
                stepperButton(systemName: "chevron.down", identifier: AXID.Settings.chunkLengthDecrement) {
                    isChunkLengthFocused = false
                    state.decrementChunkLength()
                }
            }
            .frame(width: 17, height: SettingsLayout.controlHeight)
        }
        .frame(width: SettingsLayout.chunkFieldWidth, height: SettingsLayout.controlHeight)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isChunkLengthFocused ? Color(nsColor: .controlAccentColor) : Color(nsColor: .separatorColor),
                    lineWidth: isChunkLengthFocused ? 1.5 : 1
                )
                .allowsHitTesting(false)
        }
    }

    private func stepperButton(
        systemName: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(width: 17, height: 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(systemName == "chevron.up" ? "+" : "−")
        .accessibilityIdentifier(identifier)
    }

    // MARK: Speech

    private var speechPage: some View {
        SettingsGroupCard(title: texts.settingsSpeechSection) {
            Toggle(isOn: $settings.speechHygieneEnabled) {
                Text(texts.speechEnabledLabel)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, minHeight: SettingsLayout.rowHeight, alignment: .leading)
            .padding(.horizontal, SettingsLayout.groupPadding)
            .padding(.vertical, 4)
            .accessibilityIdentifier(AXID.Settings.speechEnabledToggle)
        }
    }

    // MARK: Shared rows

    private func toggleRow(
        title: String,
        subtitle: String? = nil,
        isOn: Binding<Bool>,
        identifier: String,
        showSeparator: Bool = true
    ) -> some View {
        SettingRow(label: title, subtitle: subtitle, showSeparator: showSeparator) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .frame(width: SettingsLayout.toggleWidth, height: SettingsLayout.toggleHeight, alignment: .trailing)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }
}

private struct SettingsGroupCard<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayout.sectionTitleSpacing) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(height: SettingsLayout.sectionTitleHeight, alignment: .leading)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(cornerRadius: SettingsLayout.groupCornerRadius)
        }
    }
}

private struct SettingRow<Content: View>: View {
    let label: String
    let subtitle: String?
    let showSeparator: Bool
    let content: Content
    @Environment(\.displayScale) private var displayScale

    init(
        label: String,
        subtitle: String? = nil,
        showSeparator: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.label = label
        self.subtitle = subtitle
        self.showSeparator = showSeparator
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            content
        }
        .padding(.horizontal, SettingsLayout.groupPadding)
        .frame(minHeight: subtitle == nil ? SettingsLayout.rowHeight : SettingsLayout.rowWithHintHeight)
        .overlay(alignment: .bottom) {
            if showSeparator {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(height: max(1 / displayScale, 0.5))
                    .allowsHitTesting(false)
            }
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
