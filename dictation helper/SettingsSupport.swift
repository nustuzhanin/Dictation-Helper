//
//  SettingsSupport.swift
//  dictation helper
//
//  State and layout constants for the v3 three-tab settings window. Keeping
//  the content rules here makes the acceptance scenarios testable without a
//  live window while the view still renders the same values.
//

import AppKit
import Combine
import CoreGraphics
import Foundation
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case advanced
    case speech

    var id: String { rawValue }

    var width: CGFloat {
        switch self {
        case .general: return 110
        case .advanced: return 134
        case .speech: return 82
        }
    }

    func title(_ texts: Texts) -> String {
        switch self {
        case .general: return texts.generalTab
        case .advanced: return texts.advancedTab
        case .speech: return texts.speechTabTitle
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .general: return "settings.tab.general"
        case .advanced: return "settings.tab.advanced"
        case .speech: return "settings.tab.speech"
        }
    }
}

nonisolated struct SegmentLengthPolicy: Equatable, Sendable {
    var minimum: Double
    var maximum: Double
    var step: Double

    /// Existing application range: 4...40 s in one-second steps.
    static let live = SegmentLengthPolicy(minimum: 4, maximum: 40, step: 1)
}

nonisolated enum ChunkLengthIssue: Equatable, Sendable {
    case notANumber
    case outOfRange(minimum: Double, maximum: Double)
    case offStep(step: Double)
}

nonisolated enum SettingsLayout {
    static let windowSize = CGSize(width: 520, height: 560)
    static let topPadding: CGFloat = 46
    static let tabPickerSize = CGSize(width: 326, height: 30)
    static let tabPickerTop: CGFloat = 46
    static let formTop: CGFloat = 92
    static let formBottom: CGFloat = 508
    static let footerHeight: CGFloat = 52
    static let horizontalPadding: CGFloat = 20
    static let formWidth: CGFloat = 480
    static let sectionSpacing: CGFloat = 12
    static let sectionTitleHeight: CGFloat = 18
    static let sectionTitleSpacing: CGFloat = 6
    static let groupCornerRadius: CGFloat = 12
    static let groupPadding: CGFloat = 14
    static let rowHeight: CGFloat = 36
    static let rowWithHintHeight: CGFloat = 56
    static let controlWidth: CGFloat = 230
    static let compactControlWidth: CGFloat = 170
    static let controlHeight: CGFloat = 24
    static let toggleWidth: CGFloat = 44
    static let toggleHeight: CGFloat = 32
    static let changeHotkeyButtonSize = CGSize(width: 84, height: 24)
    static let permissionButtonSize = CGSize(width: 82, height: 24)
    static let footerButtonSize = CGSize(width: 166, height: 30)
    static let quitButtonSize = CGSize(width: 172, height: 26)
    static let goalSliderWidth: CGFloat = 120
    static let goalLabelWidth: CGFloat = 112
    static let goalSliderGap: CGFloat = 12
    static let timePickerSize = CGSize(width: 160, height: 24)
    static let resetGap: CGFloat = 16
    static let chunkFieldWidth: CGFloat = 66
    static let chunkUnitGap: CGFloat = 6
    static let keycapHeight: CGFloat = 22
    static let tabFadeDuration: TimeInterval = 0.14
    static let speechGoalRange: ClosedRange<Double> = 0...10
    static let speechGoalStep: Double = 0.5
    static let speechResetTopSpacing: CGFloat = 20
}

nonisolated enum SettingsContentCatalog {
    static let generalGroupCount = 3
    static let generalRowCount = 8
    static let generalGroups = ["dictation", "recognition", "interface"]
    static let generalRows = [
        "general.shortcut",
        "general.mic",
        "general.model",
        "general.languages",
        "general.manage",
        "general.locale",
        "general.paste",
        "general.restore",
    ]
}

@MainActor
final class SettingsModel: ObservableObject {
    let model: DictationModel
    let ownerID: UUID
    let chunkPolicy: SegmentLengthPolicy
    let version: String
    private var cancellables = Set<AnyCancellable>()

    @Published var tab: SettingsTab
    @Published var isRecordingHotkey = false
    @Published var hotkeyFeedback: String?
    @Published var chunkLengthText: String
    @Published private(set) var chunkLengthIssue: ChunkLengthIssue?
    @Published private(set) var lastSavedChunkLength: Double
    @Published var isShowingSpeechReset = false
    @Published var pendingHistoryLimit: Int?
    @Published var isShowingHistoryClear = false

    init(
        model: DictationModel,
        ownerID: UUID = UUID(),
        policy: SegmentLengthPolicy = .live,
        version: String = AppInfo.displayVersion,
        initialTab: SettingsTab = .general
    ) {
        self.model = model
        self.ownerID = ownerID
        self.chunkPolicy = policy
        self.version = version
        self.tab = initialTab
        self.lastSavedChunkLength = model.settings.recognitionSegmentSeconds
        self.chunkLengthText = Self.formatChunkLength(model.settings.recognitionSegmentSeconds)

        model.$isPreparingRecording
            .dropFirst()
            .sink { [weak self] preparing in
                guard preparing else { return }
                self?.cancelHotkeyCapture()
            }
            .store(in: &cancellables)
        model.$state
            .dropFirst()
            .sink { [weak self] state in
                switch state {
                case .recording, .transcribing:
                    self?.cancelHotkeyCapture()
                default:
                    break
                }
            }
            .store(in: &cancellables)
    }

    private func cancelHotkeyCapture() {
        isRecordingHotkey = false
    }

    var settings: AppSettings { model.settings }
    var texts: Texts { model.settings.texts }
    var versionLabel: String { "\(texts.versionPrefix) \(version)" }

    func selectTab(_ newTab: SettingsTab) {
        guard newTab != tab else { return }
        isRecordingHotkey = false
        hotkeyFeedback = nil
        tab = newTab
    }

    // MARK: Hotkey

    func toggleHotkeyCapture() {
        if isRecordingHotkey {
            isRecordingHotkey = false
            return
        }
        guard model.canCaptureHotkey else {
            isRecordingHotkey = false
            return
        }
        hotkeyFeedback = nil
        isRecordingHotkey = true
    }

    @discardableResult
    func captureHotkey(_ hotkey: Hotkey) -> Bool {
        isRecordingHotkey = false
        guard model.canCaptureHotkey else {
            hotkeyFeedback = texts.hotkeyFailedFeedback
            return false
        }
        if model.applyHotkey(hotkey) {
            hotkeyFeedback = texts.hotkeySavedFeedback
            return true
        }
        hotkeyFeedback = texts.hotkeyFailedFeedback
        return false
    }

    // MARK: Chunk length

    func syncChunkLengthFromSettings() {
        lastSavedChunkLength = settings.recognitionSegmentSeconds
        chunkLengthText = Self.formatChunkLength(lastSavedChunkLength)
        chunkLengthIssue = nil
    }

    func incrementChunkLength() {
        applyChunkLength(lastSavedChunkLength + chunkPolicy.step)
    }

    func decrementChunkLength() {
        applyChunkLength(lastSavedChunkLength - chunkPolicy.step)
    }

    @discardableResult
    func commitChunkLength() -> Bool {
        let raw = chunkLengthText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = raw.replacingOccurrences(of: ",", with: ".")
        guard !raw.isEmpty, let value = Double(normalized), value.isFinite else {
            chunkLengthIssue = .notANumber
            chunkLengthText = Self.formatChunkLength(lastSavedChunkLength)
            return false
        }
        return applyChunkLength(value)
    }

    @discardableResult
    private func applyChunkLength(_ value: Double) -> Bool {
        guard value.isFinite else {
            chunkLengthIssue = .notANumber
            chunkLengthText = Self.formatChunkLength(lastSavedChunkLength)
            return false
        }
        let epsilon = 1e-9
        guard value >= chunkPolicy.minimum - epsilon, value <= chunkPolicy.maximum + epsilon else {
            chunkLengthIssue = .outOfRange(minimum: chunkPolicy.minimum, maximum: chunkPolicy.maximum)
            chunkLengthText = Self.formatChunkLength(lastSavedChunkLength)
            return false
        }
        let steps = (value - chunkPolicy.minimum) / max(chunkPolicy.step, 1e-9)
        guard abs(steps - steps.rounded()) < 1e-6 else {
            chunkLengthIssue = .offStep(step: chunkPolicy.step)
            chunkLengthText = Self.formatChunkLength(lastSavedChunkLength)
            return false
        }
        lastSavedChunkLength = value
        settings.recognitionSegmentSeconds = value
        chunkLengthText = Self.formatChunkLength(value)
        chunkLengthIssue = nil
        return true
    }

    var chunkLengthFeedback: String? {
        guard let chunkLengthIssue else { return nil }
        switch chunkLengthIssue {
        case .notANumber:
            return texts.chunkLengthNotANumber
        case .outOfRange(let minimum, let maximum):
            return texts.chunkLengthOutOfRange(
                minimum: Self.formatNumber(minimum),
                maximum: Self.formatNumber(maximum)
            )
        case .offStep(let step):
            return texts.chunkLengthOffStep(Self.formatNumber(step))
        }
    }

    static func formatChunkLength(_ value: Double) -> String {
        if abs(value.rounded() - value) < 1e-9 {
            return "\(Int(value.rounded()))"
        }
        return formatNumber(value)
    }

    private static func formatNumber(_ value: Double) -> String {
        if abs(value.rounded() - value) < 1e-9 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%g", value)
    }

    // MARK: Model rows and copy

    var availableModels: [MLXModelDescriptor] {
        var rows: [MLXModelDescriptor] = [.apple]
        for installed in model.installedModels.sorted(by: { $0.descriptor.displayName < $1.descriptor.displayName }) {
            let descriptor = installed.descriptor
            guard descriptor.id != MLXModelCatalog.appleID,
                  !rows.contains(where: { $0.id == descriptor.id }) else { continue }
            rows.append(descriptor)
        }
        // Keep the curated GigaAM available whenever it is installed.
        if model.installedModels.contains(where: { $0.descriptor.id == MLXModelCatalog.gigaAMID }),
           !rows.contains(where: { $0.id == MLXModelCatalog.gigaAMID }) {
            rows.append(.gigaAM)
        }
        return rows
    }

    func modelLabel(for descriptor: MLXModelDescriptor) -> String {
        if descriptor.isApple { return "Apple" }
        if descriptor.id == MLXModelCatalog.gigaAMID { return "GigaAM v4" }
        return descriptor.displayName
    }

    var languageSummary: String {
        let descriptor = model.selectedDescriptor
        if descriptor.isApple {
            return settings.localeIdentifier == "en-US" ? texts.englishLanguage : texts.russianLanguage
        }
        let codes = descriptor.supportedLanguages
        if codes.isEmpty { return texts.modelDefaultLanguage }
        if codes.contains("ru") && codes.contains("en") {
            return texts.bilingualRecognitionLanguage
        }
        if codes.contains("ru") { return texts.russianLanguage }
        if codes.contains("en") { return texts.englishLanguage }
        return texts.modelLanguages(codes)
    }

    var showsMLXStatus: Bool {
        guard model.selectedDescriptor.isMLX else { return false }
        switch model.mlxModelState {
        case .preparing, .failed: return true
        case .idle, .ready: return false
        }
    }

    var mlxStatusText: String? {
        guard model.selectedDescriptor.isMLX else { return nil }
        switch model.mlxModelState {
        case .idle:
            return nil
        case .preparing(let progress):
            if progress?.phase == .initializing { return texts.setupPreparingTitle }
            if let fraction = progress?.fraction {
                return "\(texts.setupDownloadInBackground) · \(Int((fraction * 100).rounded())) %"
            }
            return texts.setupDownloadInBackground
        case .ready:
            return texts.onboardingReadyTitle
        case .failed:
            return texts.setupDownloadFailed
        }
    }

    var mlxDownloadFraction: Double? {
        if case .preparing(let progress) = model.mlxModelState,
           progress?.phase == .downloading,
           let fraction = progress?.fraction {
            return fraction
        }
        return nil
    }

    var mlxFailureMessage: String? {
        if case .failed(let message) = model.mlxModelState { return message }
        return nil
    }

    var modelStatusActiveLine: String? {
        guard showsMLXStatus, model.usesSystemSpeechRecognition else { return nil }
        return texts.modelActiveWhileLoading("Apple")
    }

    func retrySelectedModelDownload() {
        guard model.selectedDescriptor.isMLX else { return }
        model.prepareMLXModel()
    }

    var canRetryModelDownload: Bool {
        if case .failed = model.mlxModelState { return model.selectedDescriptor.isMLX }
        return false
    }

    func quit() {
        model.quit()
    }

    // MARK: History

    var historyEntriesCount: Int { model.history.entries.count }

    var pendingHistoryLimitRemovedCount: Int {
        guard let pendingHistoryLimit else { return 0 }
        return max(0, model.history.entries.count - pendingHistoryLimit)
    }

    var historyErrorMessage: String? {
        if let error = model.history.migrationError {
            return texts.historyMigrationPending(texts.historyErrorText(error))
        }
        if let error = model.history.lastError {
            return texts.historyErrorText(error)
        }
        return nil
    }

    func dismissHistoryError() {
        model.history.dismissLastError()
    }

    /// Lowering the retention below the number of stored rows removes old
    /// entries, so it requires an explicit confirmation with the count.
    func requestHistoryLimit(_ limit: Int) {
        guard HistoryStore.allowedLimits.contains(limit) else { return }
        if limit < model.history.entries.count {
            pendingHistoryLimit = limit
            return
        }
        if model.history.updateLimit(limit) {
            model.settings.historyLimit = limit
        }
    }

    func confirmHistoryLimitChange() {
        guard let limit = pendingHistoryLimit else { return }
        pendingHistoryLimit = nil
        if model.history.updateLimit(limit) {
            model.settings.historyLimit = limit
        }
    }

    func cancelHistoryLimitChange() {
        pendingHistoryLimit = nil
    }

    func requestHistoryClear() {
        guard !model.history.entries.isEmpty else { return }
        isShowingHistoryClear = true
    }

    func confirmHistoryClear() {
        isShowingHistoryClear = false
        _ = model.history.clearAll()
    }

    func cancelHistoryClear() {
        isShowingHistoryClear = false
    }

    func requestSpeechReset() {
        isShowingSpeechReset = true
    }

    func cancelSpeechReset() {
        isShowingSpeechReset = false
    }

    @discardableResult
    func confirmSpeechReset() -> Bool {
        isShowingSpeechReset = false
        return model.performSpeechReset()
    }

    func refreshPermissions() {
        model.refreshPermissionStatus(force: true)
    }

    // MARK: Test dictation and footer

    var primaryTitle: String {
        if model.isPreparingRecording { return texts.preparingRecording }
        switch model.state {
        case .recording: return texts.stopRecordingAction
        case .transcribing: return texts.transcribingAction
        case .idle, .pasted, .copied, .error: return texts.testDictationAction
        }
    }

    var isPrimaryEnabled: Bool {
        !model.isPreparingRecording && model.state != .transcribing
    }

    // Closing the window may run before the task has registered its owner
    // with DictationModel. Only keep a handle while the action is queued.
    private var pendingPrimaryAction: Task<Void, Never>?

    func performPrimaryAction() {
        guard isPrimaryEnabled, pendingPrimaryAction == nil else { return }
        let currentState = model.state
        pendingPrimaryAction = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.pendingPrimaryAction = nil
            guard self.model.state == currentState, self.isPrimaryEnabled else { return }
            await self.performPrimaryActionNow()
        }
    }

    func endSession() {
        pendingPrimaryAction?.cancel()
        pendingPrimaryAction = nil
        isRecordingHotkey = false
        model.cancelRecording(ownedBy: ownerID)
    }

    func performPrimaryActionNow() async {
        switch model.state {
        case .recording:
            await model.stopRecording()
        case .idle, .pasted, .copied, .error:
            await model.startTestDictation(ownerID: ownerID)
        case .transcribing:
            break
        }
    }

    var feedbackText: String? {
        if case .copied = model.state, model.testDictationResult == nil, model.copyFailureMessage == nil {
            return texts.copiedFeedback
        }
        if isRecordingHotkey { return texts.hotkeyCaptureHint }
        if let hotkeyFeedback { return hotkeyFeedback }
        switch model.testDictationResult {
        case .saved: return texts.dictationSavedFeedback
        case .historyDisabled: return texts.dictationHistoryDisabledFeedback
        case .saveFailed:
            // While retry is offered the same message is shown beside its button.
            return model.copyFailureMessage == nil ? texts.dictationSaveFailedFeedback : nil
        case .failed: return texts.dictationFailedFeedback
        case nil: return nil
        }
    }
}
