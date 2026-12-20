//
//  SetupModel.swift
//  dictation helper
//
//  State for the three-step first-run setup: shortcut + test dictation,
//  recognition model (including installed / Hugging Face models), and the
//  history hint. Manual-clock-friendly and separate from the window so S01–S08
//  can be tested without showing UI.
//

import Combine
import Foundation

@MainActor
final class SetupModel: ObservableObject {
    enum TrialStatus: Equatable {
        case idle
        case listening
        case transcribing
        case saved, historyDisabled, saveFailed
        case failed

        static func outcome(_ result: DictationModel.TestDictationResult?) -> Self {
            switch result {
            case .saved: return .saved
            case .historyDisabled: return .historyDisabled
            case .saveFailed: return .saveFailed
            case .failed, nil: return .failed
            }
        }
    }

    let model: DictationModel
    let ownerID = UUID()
    let isDemo: Bool
    let onComplete: () -> Void
    let onClose: () -> Void

    @Published var step = 1
    @Published var isCapturingHotkey = false
    @Published var hotkeyFeedback: String?
    @Published var trialStatus: TrialStatus = .idle
    @Published var isFinished = false
    @Published var selectionTick = 0

    let totalSteps = 3
    private var cancellables = Set<AnyCancellable>()

    init(
        model: DictationModel,
        isDemo: Bool,
        onComplete: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.model = model
        self.isDemo = isDemo
        self.onComplete = onComplete
        self.onClose = onClose

        model.$state
            .dropFirst()
            .sink { [weak self] newState in
                self?.handleStateChange(newState)
                switch newState {
                case .recording, .transcribing:
                    self?.isCapturingHotkey = false
                default:
                    break
                }
            }
            .store(in: &cancellables)

        model.$isPreparingRecording
            .dropFirst()
            .sink { [weak self] preparing in
                if preparing { self?.isCapturingHotkey = false }
            }
            .store(in: &cancellables)

        model.$testDictationResult
            .dropFirst()
            .sink { [weak self] result in
                guard let self else { return }
                if self.trialStatus == .transcribing, let result {
                    self.trialStatus = .outcome(result)
                }
            }
            .store(in: &cancellables)

        model.$installedModels
            .dropFirst()
            .sink { [weak self] _ in
                self?.selectionTick &+= 1
            }
            .store(in: &cancellables)

        model.settings.$selectedModelID
            .dropFirst()
            .sink { [weak self] _ in
                self?.selectionTick &+= 1
            }
            .store(in: &cancellables)
    }

    var texts: Texts { model.settings.texts }

    var startFailureMessage: String? {
        model.startFailure.map { texts.startFailureMessage($0) }
    }

    var canOpenSettingsForStartFailure: Bool {
        model.canOpenSettingsForStartFailure
    }

    func openSettingsForStartFailure() {
        model.openSettingsForStartFailure()
    }

    var hotkey: Hotkey { model.settings.hotkey }

    var hotkeyParts: [String] {
        hotkey.displayParts(in: texts.language)
    }

    var selectedDescriptor: MLXModelDescriptor {
        model.selectedDescriptor
    }

    var isAppleActive: Bool {
        model.usesSystemSpeechRecognition
    }

    var activeDescriptorID: String {
        isAppleActive ? MLXModelCatalog.appleID : model.selectedDescriptor.id
    }

    /// The first-run model step is deliberately limited to the two built-in
    /// choices from the v3 plan. Additional MLX models and Hugging Face
    /// repositories live in the model library, opened from Settings.
    var modelRows: [MLXModelDescriptor] {
        [.apple, .gigaAM]
    }

    var mlxState: DictationModel.MLXModelState {
        model.mlxModelState
    }

    var downloadStatusText: String? {
        guard selectedDescriptor.isMLX else { return nil }
        switch mlxState {
        case .idle:
            return nil
        case .preparing(let progress):
            if progress?.phase == .initializing {
                return texts.setupPreparingTitle
            }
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

    var downloadFraction: Double? {
        if case .preparing(let progress) = mlxState,
           progress?.phase == .downloading,
           let fraction = progress?.fraction {
            return fraction
        }
        return nil
    }

    var downloadIsPreparing: Bool {
        if case .preparing(let progress) = mlxState {
            return progress?.phase != .downloading
        }
        return false
    }

    var downloadFailedMessage: String? {
        if case .failed(let message) = mlxState {
            return message
        }
        return nil
    }

    var canRetryDownload: Bool {
        if case .failed = mlxState {
            return selectedDescriptor.isMLX
        }
        return false
    }

    var selectedSizeText: String? {
        if case .preparing(let progress) = mlxState,
           let total = progress?.totalBytes,
           total > 0 {
            return texts.modelSize(total)
        }
        if let installed = model.installedModels.first(where: { $0.descriptor.id == selectedDescriptor.id }),
           installed.installedBytes > 0 {
            return texts.modelSize(installed.installedBytes)
        }
        if let bytes = selectedDescriptor.approximateBytes {
            return texts.modelSize(bytes)
        }
        return nil
    }

    func detailText(for descriptor: MLXModelDescriptor) -> String? {
        if descriptor.isApple {
            return nil
        }
        if let installed = model.installedModels.first(where: { $0.descriptor.id == descriptor.id }),
           installed.installedBytes > 0 {
            return texts.modelSize(installed.installedBytes)
        }
        if descriptor.id == MLXModelCatalog.gigaAMID {
            return texts.onboardingGigaSize
        }
        if let bytes = descriptor.approximateBytes {
            return texts.modelSize(bytes)
        }
        return nil
    }

    func isDescriptorActive(_ descriptor: MLXModelDescriptor) -> Bool {
        activeDescriptorID == descriptor.id
    }

    func isDescriptorSelected(_ descriptor: MLXModelDescriptor) -> Bool {
        selectedDescriptor.id == descriptor.id
    }

    func select(_ descriptor: MLXModelDescriptor) {
        isCapturingHotkey = false
        if selectedDescriptor.id == descriptor.id {
            return
        }
        model.settings.selectedModelID = descriptor.id
    }

    func retryDownload() {
        guard selectedDescriptor.isMLX else { return }
        model.prepareMLXModel()
    }

    func prepareSelectedModelIfNeeded() {
        guard selectedDescriptor.isMLX else { return }
        if case .idle = mlxState {
            model.prepareMLXModel()
        }
    }

    func next() {
        isCapturingHotkey = false
        if step == totalSteps {
            finish()
        } else {
            step += 1
            if step == 2 {
                prepareSelectedModelIfNeeded()
            }
        }
    }

    func back() {
        guard step > 1 else { return }
        isCapturingHotkey = false
        step -= 1
    }

    func skip() {
        isCapturingHotkey = false
        finish()
    }

    func finish() {
        isCapturingHotkey = false
        if isDemo && step < totalSteps {
            withAnimationIfAllowed {
                isFinished = true
            }
            return
        }
        if isDemo {
            withAnimationIfAllowed {
                isFinished = true
            }
            return
        }
        model.settings.hasCompletedOnboarding = true
        onComplete()
    }

    func finishDemo() {
        onClose()
    }

    func restartDemo() {
        isFinished = false
        step = 1
        isCapturingHotkey = false
        hotkeyFeedback = nil
        trialStatus = .idle
    }

    func closeFromWindowButton() {
        onClose()
    }

    func toggleHotkeyCapture() {
        if isCapturingHotkey {
            isCapturingHotkey = false
            return
        }
        guard model.canCaptureHotkey else {
            isCapturingHotkey = false
            return
        }
        hotkeyFeedback = nil
        isCapturingHotkey = true
    }

    func captureHotkey(_ hotkey: Hotkey) {
        isCapturingHotkey = false
        guard model.canCaptureHotkey else {
            hotkeyFeedback = texts.hotkeyFailedFeedback
            return
        }
        if model.applyHotkey(hotkey) {
            hotkeyFeedback = texts.hotkeySavedFeedback
            trialStatus = .idle
        } else {
            hotkeyFeedback = texts.hotkeyFailedFeedback
        }
    }

    func beginSession() {
        model.beginOnboarding(ownerID: ownerID)
    }

    func endSession() {
        isCapturingHotkey = false
        model.endOnboarding(ownerID: ownerID)
    }

    func hotkeyCaptureStateChanged(_ capturing: Bool) {
        model.isHotkeyCaptureActive = capturing
    }

    func shortcutMessage() -> String {
        if isCapturingHotkey {
            return texts.hotkeyCaptureHint
        }
        if let hotkeyFeedback {
            return hotkeyFeedback
        }
        switch trialStatus {
        case .idle:
            return texts.setupHotkeyHint
        case .listening:
            return texts.onboardingListening
        case .transcribing:
            return texts.onboardingRecognizing
        case .saved:
            return texts.onboardingTrialSaved
        case .historyDisabled:
            return texts.dictationHistoryDisabledFeedback
        case .saveFailed:
            return texts.dictationSaveFailedFeedback
        case .failed:
            return texts.onboardingTrialFailed
        }
    }

    private func handleStateChange(_ newState: AppState) {
        if newState == .recording {
            hotkeyFeedback = nil
            trialStatus = .listening
        } else if newState == .transcribing {
            trialStatus = .transcribing
        } else if newState == .idle, trialStatus == .transcribing {
            trialStatus = .outcome(model.testDictationResult)
        } else if case .error = newState {
            trialStatus = .failed
        }
    }

    private func withAnimationIfAllowed(_ body: () -> Void) {
        body()
    }
}
