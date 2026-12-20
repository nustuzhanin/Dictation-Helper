//
//  DictationModel.swift
//  dictation helper
//

import AppKit
import Combine
import Foundation

struct DictationStartupBehavior {
    var registersHotkey: Bool
    var promptsForAccessibility: Bool
    var prewarmsRecorder: Bool

    static let live = DictationStartupBehavior(
        registersHotkey: true,
        promptsForAccessibility: true,
        prewarmsRecorder: true
    )

    static let uiHarness = DictationStartupBehavior(
        registersHotkey: false,
        promptsForAccessibility: false,
        prewarmsRecorder: false
    )
}

nonisolated enum DictationStartFailure: Equatable, Sendable {
    case microphoneDenied
    case speechDenied
    case speechRestricted
    case microphoneUnavailable
    case speechUnavailable(locale: String)
    case onDeviceRecognitionUnavailable(locale: String)
    case speechAssetsMissing(locale: String)
    case dictationDisabled
    case inputDeviceUnavailable(name: String)
    case audioConversionFailed
    case other(message: String)

    enum SettingsTarget: Equatable, Sendable {
        case microphone
        case speech
    }

    var settingsTarget: SettingsTarget? {
        switch self {
        case .microphoneDenied, .microphoneUnavailable, .inputDeviceUnavailable:
            return .microphone
        case .speechDenied, .speechRestricted, .speechUnavailable,
             .onDeviceRecognitionUnavailable, .speechAssetsMissing, .dictationDisabled:
            return .speech
        case .audioConversionFailed, .other:
            return nil
        }
    }
}

@MainActor
final class DictationModel: ObservableObject {
    @Published var state: AppState = .idle {
        didSet {
            updateStatusIndicator()
        }
    }
    @Published var lastTranscript = ""
    @Published var audioInputDevices: [AudioInputDevice] = []
    @Published private(set) var isPreparingRecording = false
    @Published var isHotkeyPressed = false
    @Published private(set) var testDictationResult: TestDictationResult?
    @Published private(set) var startFailure: DictationStartFailure?
    @Published private(set) var lastCopyFailureTranscript: String?
    @Published private(set) var copyFailureMessage: String?
    @Published private(set) var mlxPreparationState: MLXModelState = .idle

    enum MLXModelState {
        case idle
        case preparing(MLXModelProgress?)
        case ready
        case failed(String)

        var isPreparing: Bool {
            if case .preparing = self { return true }
            return false
        }
    }

    enum TestDictationResult: Equatable {
        case saved, historyDisabled, saveFailed
        case failed
    }

    let settings: AppSettings
    let history: HistoryStore
    let modelLibrary: MLXModelLibrary
    private let metalAvailability: any MetalAvailabilityProviding
    @Published private(set) var installedModels: [InstalledMLXModel] = []

    private let recorder: any RecordingSession
    private let mlxLoader: any MLXModelLoading
    private var loadedMLXModel: (any MLXSpeechModel)?
    private var loadedModelID: String?
    private var modelGeneration = 0
    private var mlxLoadTask: Task<Void, Never>?
    private var awaitingModelInstallID: String?
    private let audioInputDeviceManager: any AudioInputDeviceProviding
    private let clipboard: any Clipboard
    private let pasteController: any PasteTargeting
    private let permissions: any PermissionsProviding
    private let workspace: any WorkspaceProviding
    private let clock: any Clock
    private let statusIndicator: any DictationOverlayPresenting
    private let terminateAction: () -> Void
    let speechHygiene: SpeechHygieneStore
    private let speechReportNotifier: any SpeechReportNotifying
    @Published private(set) var speechReportAuthorization: SpeechReportAuthorization = .notDetermined
    @Published private(set) var speechReportPermissionDenied = false
    @Published private(set) var speechReportScheduleError: String?
    @Published private(set) var speechResetError: String?
    private struct SpeechReportDesiredKey: Equatable {
        let enabled: Bool
        let hygieneEnabled: Bool
        let hour: Int
        let minute: Int
        let authorization: SpeechReportAuthorization
    }
    private var speechReportScheduleVersion = 0
    private var speechReportDesiredKey: SpeechReportDesiredKey?
    private var speechReportLastAppliedVersion: Int?
    private var speechReportAuthorizationTask: Task<SpeechReportAuthorization, Never>?
    private var speechReportMutationTask: Task<Void, Never>?
    @Published private(set) var yesterdaySpeechReport: SpeechHygieneStats?
    @Published private(set) var hasUnseenSpeechReport = false
    /// Segment length captured when a recording session starts. Changing the
    /// setting mid-recording applies only to the next session.
    private(set) var activeSegmentLength: TimeInterval = 5
    private var completedTranscript = ""
    private var currentSegmentPartial = ""
    private var segmentRotationTask: Task<Void, Never>?
    private var isSegmentOperationInProgress = false
    private var shouldStopAfterSegment = false
    private var insertionGeneration = 0
    private var allSegmentsPasted = true
    private var allSegmentsConfirmed = true
    private var pasteTargetProcessIdentifier: pid_t?
    private var pasteTargetElement: AXUIElement?
    private var pasteTargetWindow: AXUIElement?
    private var chatGPTWindowID: CGWindowID?
    private var pasteFocusLost = false
    private var isTestDictation = false
    private var activeLaunchID: UUID?
    private var activeLaunchOwnerID: UUID?
    private var recordingStartedByHotkey = false
    private var acceptedHotkeyPress = false
    private var onboardingOwnerID: UUID?
    private var statusResetTask: Task<Void, Never>?
    private struct ClipboardPlan {
        let snapshot: ClipboardSnapshot
        var expectedChangeCount: Int
        let operationID: UUID
    }
    private struct PendingClipboardRestore {
        let snapshot: ClipboardSnapshot
        let expectedChangeCount: Int
        let generation: Int
        let task: Task<Void, Never>
    }
    private var clipboardPlan: ClipboardPlan?
    private var pendingClipboardRestore: PendingClipboardRestore?
    private var clipboardRestoreGeneration = 0
    /// Identity of the real recording that owns the voice orb. Test
    /// dictations and onboarding never create one.
    private var voiceSessionID: UUID?
    private var overlayRevision = 0
    /// Monotonic id of the recognition segment currently being recorded.
    private var currentSegmentID = 0
    private static let pasteConfirmationTimeoutMilliseconds = 200
    /// Highest filler count seen in partial results for the current segment.
    /// Partials are revised at the tail, so the count only moves forward and
    /// each new occurrence triggers one flash.
    private var currentSegmentFillerCount = 0
    private var didFlashFillerThisSegment = false
    private var didPromptAccessibilityThisLaunch = false
    /// While the onboarding window is open, the global hotkey drives a test
    /// dictation so it is never pasted into the active field.
    var isOnboardingActive = false
    /// Suppresses the global hotkey while the onboarding captures a new one.
    var isHotkeyCaptureActive = false
    private var hotkeyManager: any HotkeyRegistering

    var needsAccessibilityPermission: Bool {
        settings.autoPaste && !permissions.isAccessibilityTrusted
    }

    var canChangeRecognitionEngine: Bool {
        !isPreparingRecording && state != .recording && state != .transcribing
    }

    var usesSystemSpeechRecognition: Bool {
        selectedMLXModel == nil
    }

    /// The descriptor for the current selection. Apple is the safe fallback for
    /// a missing or unknown model id.
    var selectedDescriptor: MLXModelDescriptor {
        modelLibrary.descriptor(for: settings.selectedModelID)
    }

    /// GigaAM normally supports installation on demand. After a disconnect,
    /// only an app-owned copy remains eligible, even before Combine delivers refresh.
    private func canLoad(_ descriptor: MLXModelDescriptor) -> Bool {
        if descriptor.family == .gigaAM && !modelLibrary.isGigaAMExternalDisconnected {
            return true
        }
        return modelLibrary.isInstalled(descriptor)
    }

    private var selectedMLXModel: (any MLXSpeechModel)? {
        guard !selectedDescriptor.isApple, canLoad(selectedDescriptor),
              loadedModelID == selectedDescriptor.id,
              let model = loadedMLXModel, model.isAvailable else { return nil }
        return model
    }

    var mlxModelState: MLXModelState {
        if case .ready = mlxPreparationState {
            if selectedMLXModel == nil {
                return .idle
            }
        }
        return mlxPreparationState
    }

    private var cancellables = Set<AnyCancellable>()

    init(environment: AppEnvironment? = nil) {
        let environment = environment ?? .live()
        settings = environment.settings
        history = environment.history
        recorder = environment.recorder
        mlxLoader = environment.mlxLoader
        audioInputDeviceManager = environment.audioDevices
        clipboard = environment.clipboard
        pasteController = environment.paste
        permissions = environment.permissions
        workspace = environment.workspace
        clock = environment.clock
        statusIndicator = environment.statusIndicator
        hotkeyManager = environment.hotkey
        speechHygiene = environment.speechHygiene
        speechReportNotifier = environment.speechReportNotifier
        modelLibrary = environment.modelLibrary ?? MLXModelLibrary()
        metalAvailability = environment.metalAvailability
        terminateAction = environment.terminate ?? { NSApp.terminate(nil) }

        settings.$autoPaste
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.refreshPermissionStatus()
                    if self.settings.autoPaste {
                        self.promptForAccessibilityIfNeeded(force: true)
                    }
                }
            }
            .store(in: &cancellables)

        settings.$selectedModelID
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.selectionChanged()
                }
            }
            .store(in: &cancellables)

        settings.$localeIdentifier
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.languageChanged()
                }
            }
            .store(in: &cancellables)

        installedModels = modelLibrary.installed
        modelLibrary.$installed
            .dropFirst()
            .sink { [weak self] installed in
                Task { @MainActor in
                    guard let self else { return }
                    self.installedModels = installed
                    self.validateSelectedModelExists()
                    self.prepareSelectedModelIfInstalled(in: installed)
                }
            }
            .store(in: &cancellables)

        validateSelectedModelExists()

        settings.$interfaceLanguage
            .dropFirst()
            .sink { [weak self] language in
                guard let self else { return }
                self.updateStatusIndicator(language: language)
            }
            .store(in: &cancellables)

        settings.$overlayPosition
            .dropFirst()
            .sink { [weak self] position in
                guard let self else { return }
                self.updateStatusIndicator(position: position)
            }
            .store(in: &cancellables)

        settings.$speechDailyReportEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.updateSpeechReportSchedule()
                }
            }
            .store(in: &cancellables)

        settings.$speechDailyReportHour
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.settings.speechDailyReportEnabled else { return }
                    await self.updateSpeechReportSchedule()
                }
            }
            .store(in: &cancellables)

        settings.$speechDailyReportMinute
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.settings.speechDailyReportEnabled else { return }
                    await self.updateSpeechReportSchedule()
                }
            }
            .store(in: &cancellables)

        // Privacy: turning off speech tracking stops related reminders and
        // live indication while keeping the stored preferences for later.
        settings.$speechHygieneEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.updateSpeechReportSchedule()
                }
            }
            .store(in: &cancellables)

        history.setEnabled(settings.historyEnabled)
        _ = history.updateLimit(settings.historyLimit)
        settings.$historyEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                self?.history.setEnabled(enabled)
            }
            .store(in: &cancellables)
    }

    private var hasStarted = false

    /// Applies the launch-time side effects that used to run in `init`:
    /// hotkey registration, device enumeration, permission checks, and the
    /// delayed prompts. Tests build the model without touching the system and
    /// call this only when they exercise startup behavior.
    func start(behavior: DictationStartupBehavior? = nil) {
        let behavior = behavior ?? .live
        guard !hasStarted else { return }
        hasStarted = true

        hotkeyManager.onActiveChanged = { [weak self] isActive in
            Task { @MainActor in
                await self?.setHotkeyPressed(isActive)
            }
        }

        if behavior.registersHotkey {
            registerHotkey()
        }
        refreshAudioInputDevices()
        refreshPermissionStatus()
        updateStatusIndicator()
        refreshSpeechReport()
        Task { @MainActor [weak self] in
            await self?.refreshSpeechReportAuthorization()
            await self?.updateSpeechReportSchedule()
        }
        if behavior.prewarmsRecorder {
            schedulePrewarm()
        }
        if behavior.promptsForAccessibility {
            scheduleAccessibilityPrompt()
        }
    }

    func refreshAudioInputDevices() {
        audioInputDevices = audioInputDeviceManager.inputDevices()
    }

    func startTestDictation(requiresHotkey: Bool = false, ownerID: UUID? = nil) async {
        switch state {
        case .recording, .transcribing:
            return
        case .idle, .pasted, .copied, .error:
            break
        }

        testDictationResult = nil
        await startRecording(requiresHotkey: requiresHotkey, isTest: true, ownerID: ownerID)
    }

    func prepareMLXModel() {
        let descriptor = selectedDescriptor
        guard descriptor.isMLX else { return }

        // Already loaded for this selection and still allowed by library policy.
        if selectedMLXModel != nil {
            mlxPreparationState = .ready
            return
        }
        guard mlxLoadTask == nil else { return }

        if !metalAvailability.isAvailable {
            loadedMLXModel = nil
            loadedModelID = nil
            awaitingModelInstallID = nil
            mlxPreparationState = .failed(settings.texts.errorText(MLXModelStoreError.metalUnavailable))
            return
        }

        // Only GigaAM downloads on demand; other models are installed explicitly
        // from the model library before they can be selected.
        if !canLoad(descriptor) {
            loadedMLXModel = nil
            loadedModelID = nil
            awaitingModelInstallID = descriptor.id
            mlxPreparationState = .failed(settings.texts.errorText(MLXModelStoreError.notInstalled))
            return
        }

        awaitingModelInstallID = nil
        loadedMLXModel = nil
        loadedModelID = nil
        mlxPreparationState = .preparing(nil)
        let generation = modelGeneration
        let configuration = MLXModelConfiguration(
            descriptor: descriptor,
            cacheRoot: MLXModelStore.cacheRoot,
            localeIdentifier: settings.localeIdentifier,
            metalAvailability: metalAvailability,
            allowExternalGigaAM: !modelLibrary.isGigaAMExternalDisconnected
        )
        let loader = mlxLoader
        let (progress, continuation) = AsyncStream<MLXModelProgress>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        mlxLoadTask = Task { [weak self] in
            let displayProgress = Task { [weak self] in
                for await update in progress {
                    guard let self, self.modelGeneration == generation else { continue }
                    self.mlxPreparationState = .preparing(update)
                }
            }
            let result: Result<any MLXSpeechModel, Error>
            do {
                result = .success(try await loader.load(configuration: configuration) {
                    continuation.yield($0)
                })
            } catch {
                result = .failure(error)
            }

            continuation.finish()
            await displayProgress.value
            guard let self else { return }
            // A newer selection superseded this load; ignore its result.
            guard self.modelGeneration == generation else { return }
            self.mlxLoadTask = nil
            self.awaitingModelInstallID = nil
            // The install can complete even if weight initialization fails, so
            // refresh both outcomes before reporting the load state.
            self.modelLibrary.refresh()
            switch result {
            case .success(let model):
                self.loadedMLXModel = model
                self.loadedModelID = descriptor.id
                self.mlxPreparationState = .ready
                // Pick up a language change that happened while weights loaded.
                model.updateLanguage(MLXModelLanguage.name(
                    for: self.settings.localeIdentifier,
                    descriptor: descriptor
                ))
            case .failure(let error):
                self.loadedMLXModel = nil
                self.loadedModelID = nil
                self.mlxPreparationState = .failed(self.settings.texts.errorText(error))
            }
            self.refreshPermissionStatus()
        }
    }

    /// Called when the user picks another model. Drops the loaded model so the
    /// next load uses the new weights.
    private func selectionChanged() {
        modelGeneration &+= 1
        awaitingModelInstallID = nil
        mlxLoadTask?.cancel()
        mlxLoadTask = nil
        loadedMLXModel = nil
        loadedModelID = nil
        mlxPreparationState = .idle
        refreshPermissionStatus()

        if selectedDescriptor.isMLX {
            prepareMLXModel()
        } else {
            prewarmIfPossible()
        }
    }

    /// Called when the recognition language changes. Qwen3-ASR takes an explicit
    /// language hint, so update the loaded model for the next segment without
    /// reloading its weights.
    private func languageChanged() {
        let descriptor = selectedDescriptor
        guard descriptor.supportsLanguageSelection,
              loadedModelID == descriptor.id,
              let loadedMLXModel else { return }
        loadedMLXModel.updateLanguage(
            MLXModelLanguage.name(for: settings.localeIdentifier, descriptor: descriptor)
        )
    }

    /// Stops using a model before its files are removed. If it is selected,
    /// the selection moves to Apple and any in-flight load is cancelled and
    /// awaited so no MLX session keeps reading the removed directory.
    func prepareForModelRemoval(_ id: String) async {
        guard settings.selectedModelID == id || loadedModelID == id else { return }
        if settings.selectedModelID == id {
            settings.selectedModelID = MLXModelCatalog.appleID
        }
        modelGeneration &+= 1
        awaitingModelInstallID = nil
        let task = mlxLoadTask
        mlxLoadTask?.cancel()
        mlxLoadTask = nil
        // Finish all state changes before suspension. A newer selection may
        // already have loaded by the time cancellation finishes.
        loadedMLXModel = nil
        loadedModelID = nil
        mlxPreparationState = .idle
        refreshPermissionStatus()
        await task?.value
    }

    /// Keeps the persisted selection valid after a model is installed or removed.
    private func validateSelectedModelExists() {
        let id = settings.selectedModelID
        guard id != MLXModelCatalog.appleID else { return }

        let descriptor = modelLibrary.descriptor(for: id)
        guard descriptor.isMLX else {
            settings.selectedModelID = MLXModelCatalog.appleID
            return
        }

        if !canLoad(descriptor) {
            settings.selectedModelID = MLXModelCatalog.appleID
        }
    }

    /// A model can finish downloading after it was already selected (for example
    /// from the model library). Start loading it as soon as it appears.
    private func prepareSelectedModelIfInstalled(in installed: [InstalledMLXModel]) {
        let id = settings.selectedModelID
        guard id != MLXModelCatalog.appleID,
              mlxLoadTask == nil,
              loadedModelID != id,
              installed.contains(where: { $0.descriptor.id == id }) else { return }

        if awaitingModelInstallID == id {
            prepareMLXModel()
            return
        }

        if case .idle = mlxModelState {
            prepareMLXModel()
        }
    }

    /// Applies a shortcut chosen in onboarding or settings. If macOS cannot
    /// register it, the previous shortcut is restored and the change is rejected.
    @discardableResult
    func applyHotkey(_ hotkey: Hotkey) -> Bool {
        if settings.hotkey == hotkey, hotkeyManager.isRegistered {
            refreshPermissionStatus()
            return true
        }
        // The manager keeps the previous registration alive when the new
        // combination conflicts, so a failure never needs a second rollback.
        guard hotkeyManager.replaceHotkey(with: hotkey) else {
            refreshPermissionStatus()
            return false
        }
        settings.hotkey = hotkey
        refreshPermissionStatus()
        return true
    }

    var canCaptureHotkey: Bool {
        canChangeRecognitionEngine && !isPreparingRecording
    }

    func beginOnboarding(ownerID: UUID) {
        onboardingOwnerID = ownerID
        isOnboardingActive = true
        isHotkeyCaptureActive = false
    }

    func endOnboarding(ownerID: UUID) {
        guard onboardingOwnerID == ownerID else { return }
        cancelRecording(ownedBy: ownerID)
        onboardingOwnerID = nil
        isOnboardingActive = false
        isHotkeyCaptureActive = false
    }

    /// Opens the walkthrough from the developer section in Settings.
    func showOnboarding() {
        NotificationCenter.default.post(name: .dictationShowOnboarding, object: nil)
    }

    /// Opens the model library from onboarding, settings or the menu bar.
    func showModelLibrary() {
        NotificationCenter.default.post(name: .dictationShowModelLibrary, object: nil)
    }

    func startRecording(
        requiresHotkey: Bool = false,
        isTest: Bool = false,
        ownerID: UUID? = nil
    ) async {
        guard canChangeRecognitionEngine else { return }
        let launchID = UUID()
        activeLaunchID = launchID
        activeLaunchOwnerID = ownerID
        recordingStartedByHotkey = requiresHotkey
        statusResetTask?.cancel()
        statusResetTask = nil
        startFailure = nil
        copyFailureMessage = nil
        lastCopyFailureTranscript = nil

        // Capture the intended paste target before any system permission dialog
        // can change the frontmost application or focused field.
        if !isTest {
            capturePasteTargetApplication(capturesField: true)
        } else {
            clearPasteTarget()
        }

        // Choose the engine once. A model finishing preparation during this
        // recording will only be picked up by the next recording.
        let mlxModel = selectedMLXModel
        if mlxModel == nil {
            switch mlxModelState {
            case .idle, .ready:
                prepareMLXModel()
            case .preparing, .failed:
                break
            }
        }
        isPreparingRecording = true
        isTestDictation = isTest
        if isTest {
            testDictationResult = nil
        }
        insertionGeneration += 1
        defer {
            if activeLaunchID == launchID {
                isPreparingRecording = false
                refreshPermissionStatus()
            }
        }

        do {
            let canStart = try await RecordingStartGuard.canStartAfterPermissions(
                requiresHotkey: requiresHotkey,
                isHotkeyPressed: { self.isHotkeyPressed }
            ) {
                try await permissions.requestMicrophone()
                guard activeLaunchID == launchID else { throw CancellationError() }
                if mlxModel == nil {
                    try await permissions.requestSpeechRecognition()
                    guard activeLaunchID == launchID else { throw CancellationError() }
                }
                promptForAccessibilityIfNeeded()
            }
            guard activeLaunchID == launchID else { return }

            guard canStart else {
                clearActiveLaunch(launchID)
                isPreparingRecording = false
                isTestDictation = false
                state = .idle
                return
            }

            activeSegmentLength = settings.recognitionSegmentSeconds
            try startRecordingSegment(mlxModel: mlxModel)
            guard activeLaunchID == launchID else {
                recorder.cancel()
                isPreparingRecording = false
                return
            }
            completedTranscript = ""
            currentSegmentPartial = ""
            overlayRevision = 0
            lastTranscript = ""
            allSegmentsPasted = true
            allSegmentsConfirmed = true
            pasteFocusLost = false
            currentSegmentID += 1
            let sessionID = isTest ? nil : UUID()
            voiceSessionID = sessionID
            state = .recording
            if let sessionID {
                statusIndicator.sessionStarted(sessionID)
            }
            startSegmentRotationUpdates()
            await resolveDelayedChatGPTEditor(launchID: launchID)
        } catch is CancellationError {
            if activeLaunchID == launchID {
                clearActiveLaunch(launchID)
                isPreparingRecording = false
                isTestDictation = false
                state = .idle
            }
        } catch {
            guard activeLaunchID == launchID else { return }
            let failure = Self.classifyStartFailure(error)
            startFailure = failure
            clearActiveLaunch(launchID)
            isPreparingRecording = false
            if isTest {
                testDictationResult = .failed
                isTestDictation = false
            }
            state = .error(settings.texts.startFailureMessage(failure))
        }
    }

    private static func classifyStartFailure(_ error: Error) -> DictationStartFailure {
        if let permission = error as? PermissionError {
            switch permission {
            case .microphoneDenied: return .microphoneDenied
            case .speechDenied: return .speechDenied
            case .speechRestricted: return .speechRestricted
            }
        }
        if let recording = error as? RecordingError {
            switch recording {
            case .recognizerUnavailable(let locale):
                return .speechUnavailable(locale: locale)
            case .onDeviceRecognitionUnavailable(let locale):
                return .onDeviceRecognitionUnavailable(locale: locale)
            case .speechAssetsMissing(let locale):
                return .speechAssetsMissing(locale: locale)
            case .dictationDisabled:
                return .dictationDisabled
            case .noSpeechDetected:
                return .other(message: recording.errorDescription ?? "")
            case .audioInputUnavailable, .noActiveRecording:
                return .microphoneUnavailable
            case .audioConversionFailed:
                return .audioConversionFailed
            case .audioQueueOverflow:
                return .other(message: recording.errorDescription ?? "")
            case .inputDeviceSelectionFailed(let name):
                return .inputDeviceUnavailable(name: name)
            case .recognitionFailed(_, let nsError):
                return .other(message: nsError.localizedDescription)
            }
        }
        if let device = error as? AudioInputDeviceError {
            switch device {
            case .selectedDeviceUnavailable(let name), .couldNotSetInputDevice(let name):
                return .inputDeviceUnavailable(name: name)
            @unknown default:
                return .microphoneUnavailable
            }
        }
        return .other(message: error.localizedDescription)
    }

    func openSettingsForStartFailure() {
        guard let target = startFailure?.settingsTarget else { return }
        switch target {
        case .microphone:
            permissions.openMicrophoneSettings()
        case .speech:
            permissions.openSpeechSettings()
        }
    }

    var canOpenSettingsForStartFailure: Bool {
        startFailure?.settingsTarget != nil
    }

    func dismissStartFailure() {
        startFailure = nil
        if case .error = state {
            state = .idle
        }
    }

    func stopRecording() async {
        guard state == .recording else {
            return
        }

        if isSegmentOperationInProgress {
            shouldStopAfterSegment = true
            return
        }

        guard let launchID = activeLaunchID else { return }
        state = .transcribing
        if let voiceSessionID {
            statusIndicator.beganProcessing(voiceSessionID)
        }
        stopSegmentRotationUpdates()
        insertionGeneration += 1

        do {
            let segment = try await finishCurrentSegment(rotating: false, launchID: launchID)
            // The user may have cancelled or replaced the session while the
            // recognizer was finishing.
            guard activeLaunchID == launchID, state == .transcribing else { return }
            let bestTranscript = completedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !bestTranscript.isEmpty, segment.hasText || !lastTranscript.isEmpty else {
                clearActiveLaunch(launchID)
                if isTestDictation {
                    isTestDictation = false
                    testDictationResult = .failed
                    state = .idle
                } else {
                    state = .error(settings.texts.errorText(RecordingError.noSpeechDetected))
                    finishVoiceSession(.neutral)
                }
                return
            }

            lastTranscript = bestTranscript
            if !isTestDictation {
                recordSpeechHygiene(bestTranscript)
            }
            let saveResult = history.add(bestTranscript)

            if isTestDictation {
                isTestDictation = false
                switch saveResult {
                case .saved:
                    testDictationResult = .saved
                case .disabled:
                    testDictationResult = .historyDisabled
                case .failed:
                    testDictationResult = .saveFailed
                    lastCopyFailureTranscript = bestTranscript
                    copyFailureMessage = settings.texts.dictationSaveFailedFeedback
                }
                clearActiveLaunch(launchID)
                state = .idle
                return
            }

            clearActiveLaunch(launchID)
            finishRecordingState(pasted: allSegmentsPasted, transcript: bestTranscript)
            // Give the detached 1200 ms restore task a chance to register with
            // the injected clock without blocking the finished state. With the
            // real clock it suspends immediately; with a manual clock tests can
            // observe the scheduled restore right after this call returns.
            await Task.yield()
        } catch is CancellationError {
            return
        } catch {
            guard activeLaunchID == launchID else { return }
            finishWithRecordingError(error)
        }
    }

    func cancelRecording() {
        cancelActiveLaunch()
    }

    /// Cancels only a trial launched by the given window. A normal global
    /// dictation has no window owner and keeps running when Settings closes.
    func cancelRecording(ownedBy ownerID: UUID) {
        guard activeLaunchOwnerID == ownerID else { return }
        cancelActiveLaunch()
    }

    private func cancelActiveLaunch() {
        let launchID = activeLaunchID
        stopSegmentRotationUpdates()
        statusResetTask?.cancel()
        statusResetTask = nil
        insertionGeneration += 1
        recorder.cancel()
        pasteController.cancelPendingPaste()
        finishVoiceSession(.cancelled)
        clearActiveLaunch(launchID)
        completedTranscript = ""
        currentSegmentPartial = ""
        lastTranscript = ""
        overlayRevision = 0
        isSegmentOperationInProgress = false
        shouldStopAfterSegment = false
        isPreparingRecording = false
        isTestDictation = false
        testDictationResult = nil
        pasteFocusLost = false
        acceptedHotkeyPress = false
        clearPasteTarget()
        if launchID != nil {
            scheduleClipboardRestoreIfNeeded()
        }
        state = .idle
    }

    private func clearActiveLaunch(_ launchID: UUID?) {
        if let launchID, activeLaunchID != launchID {
            return
        }
        activeLaunchID = nil
        activeLaunchOwnerID = nil
        recordingStartedByHotkey = false
    }

    func openAccessibilitySettings() {
        if !permissions.isAccessibilityTrusted {
            permissions.requestAccessibilityPrompt()
        }
        permissions.openAccessibilitySettings()
    }

    /// Accessibility has no grant dialog of its own: the only way to ask is to
    /// let macOS show its system prompt, which also adds the app to the
    /// Accessibility list. Without this the app never asks, so auto paste keeps
    /// failing until the user adds it by hand in System Settings.
    func promptForAccessibilityIfNeeded(force: Bool = false) {
        guard settings.autoPaste, !permissions.isAccessibilityTrusted else {
            return
        }
        guard force || !didPromptAccessibilityThisLaunch else {
            return
        }

        didPromptAccessibilityThisLaunch = true
        NSApp.activate(ignoringOtherApps: true)
        permissions.requestAccessibilityPrompt()
        refreshPermissionStatus()
    }

    private func scheduleAccessibilityPrompt() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            promptForAccessibilityIfNeeded()
        }
    }

    func openMicrophoneSettings() async {
        if permissions.shouldRequestMicrophone {
            try? await permissions.requestMicrophone()
            refreshPermissionStatus()
        } else {
            permissions.openMicrophoneSettings()
        }
    }

    func openSpeechSettings() async {
        if permissions.shouldRequestSpeechRecognition {
            try? await permissions.requestSpeechRecognition()
            refreshPermissionStatus()
        } else {
            permissions.openSpeechSettings()
        }
    }

    /// Explicit copies always win over any pending automatic restore.
    @discardableResult
    func copyHistoryEntry(_ entry: DictationEntry) -> Bool {
        copyExplicitly(entry.text)
    }

    /// Retries the explicit copy offered after a failed paste or copy attempt.
    @discardableResult
    func copyLastTranscript() -> Bool {
        guard let text = lastCopyFailureTranscript, !text.isEmpty else { return false }
        // A copy retry must not replace the lifecycle state of a live recorder.
        let canShowStatus = canChangeRecognitionEngine
        guard copyExplicitly(text) else {
            copyFailureMessage = settings.texts.copyFailedFeedback
            if canShowStatus { state = .error(settings.texts.copyFailedFeedback) }
            return false
        }
        lastCopyFailureTranscript = nil
        copyFailureMessage = nil
        if canShowStatus {
            state = .copied(settings.texts.copiedFeedback)
            scheduleStatusReset()
        }
        return true
    }

    @discardableResult
    private func copyExplicitly(_ text: String) -> Bool {
        invalidateClipboardRestore()
        let copied = clipboard.writeUserText(text)
        if copied {
            copyFailureMessage = nil
        } else {
            lastCopyFailureTranscript = text
            copyFailureMessage = settings.texts.copyFailedFeedback
        }
        return copied
    }

    private func invalidateClipboardRestore() {
        clipboardRestoreGeneration += 1
        clipboardPlan = nil
        pendingClipboardRestore?.task.cancel()
        pendingClipboardRestore = nil
    }

    func quit() {
        terminateAction()
    }

    func showSettings() {
        NotificationCenter.default.post(name: .dictationShowSettings, object: nil)
    }

    func showAbout() {
        NotificationCenter.default.post(name: .dictationShowAbout, object: nil)
    }

    private struct InsertionOutcome {
        let sent: Bool
        let confirmed: Bool
    }

    /// Puts `text` on the clipboard and posts Cmd+V to the captured target.
    /// The snapshot is taken immediately before the first actual write, never
    /// at recording start, and only an owned temporary write is restored later.
    @discardableResult
    private func insert(_ text: String) async -> InsertionOutcome {
        let failed = InsertionOutcome(sent: false, confirmed: false)
        guard !text.isEmpty, !isTestDictation else {
            return failed
        }
        guard settings.autoPaste else {
            return failed
        }
        guard pasteController.isAccessibilityTrusted else {
            refreshPermissionStatus()
            return failed
        }
        guard !pasteFocusLost, isValidPasteTarget() else {
            if copyFailureMessage == nil {
                copyFailureMessage = pasteTargetElement == nil
                    ? settings.texts.pasteMissingField : settings.texts.pasteInvalidTarget
            }
            pasteFocusLost = true
            return failed
        }

        let generation = insertionGeneration

        if settings.restoreClipboard {
            guard prepareClipboardPlan() else {
                copyFailureMessage = settings.texts.pasteClipboardUnavailable
                return failed
            }
        }

        let expected = clipboardPlan?.expectedChangeCount ?? clipboard.changeCount
        let written: Int
        switch clipboard.writeTransient(text, ifChangeCountMatches: expected) {
        case .written(let count):
            written = count
            clipboardPlan?.expectedChangeCount = count
        case .failedAfterClear(let cleared):
            if let plan = clipboardPlan {
                _ = clipboard.restore(plan.snapshot, ifChangeCountMatches: cleared)
            }
            invalidateClipboardRestore()
            copyFailureMessage = settings.texts.pasteFailedMessage
            return failed
        case .unchanged:
            copyFailureMessage = settings.texts.pasteFailedMessage
            return failed
        }

        // Re-check the target immediately before posting the key event.
        guard generation == insertionGeneration,
              !pasteFocusLost,
              isValidPasteTarget(),
              let pid = pasteTargetProcessIdentifier,
              pid > 0 else {
            pasteFocusLost = true
            return failed
        }

        guard let element = pasteTargetElement else {
            // The window-only route cannot observe AXValueChanged. Never retry
            // a posted shortcut, even if the client does not acknowledge it.
            guard chatGPTWindowID != nil, clipboard.changeCount == written else {
                pasteFocusLost = true
                return failed
            }
            pasteController.paste(to: pid)
            return InsertionOutcome(sent: true, confirmed: false)
        }

        let delivery = await pasteController.pasteAndConfirm(
            to: pid,
            focusedElement: element,
            timeoutMilliseconds: Self.pasteConfirmationTimeoutMilliseconds,
            canSend: {
                generation == self.insertionGeneration && self.isValidPasteTarget()
                    && self.clipboard.changeCount == written
            }
        )
        guard generation == insertionGeneration else { return failed }
        switch delivery {
        case .notSent:
            pasteFocusLost = true
            return failed
        case .unconfirmed:
            return InsertionOutcome(sent: true, confirmed: false)
        case .confirmed:
            return InsertionOutcome(sent: true, confirmed: true)
        }
    }

    /// Prepares the snapshot that the next temporary write will be allowed to
    /// restore. While a previous session's temporary write is still pending,
    /// its original snapshot is carried over instead of capturing our own text.
    private func prepareClipboardPlan() -> Bool {
        let operationID = activeLaunchID ?? UUID()
        let currentCount = clipboard.changeCount

        if let plan = clipboardPlan, plan.expectedChangeCount == currentCount {
            clipboardPlan = ClipboardPlan(
                snapshot: plan.snapshot,
                expectedChangeCount: currentCount,
                operationID: operationID
            )
            return true
        }

        if let pending = pendingClipboardRestore,
           pending.expectedChangeCount == currentCount {
            pending.task.cancel()
            clipboardRestoreGeneration += 1
            pendingClipboardRestore = nil
            clipboardPlan = ClipboardPlan(
                snapshot: pending.snapshot,
                expectedChangeCount: currentCount,
                operationID: operationID
            )
            return true
        }

        pendingClipboardRestore?.task.cancel()
        pendingClipboardRestore = nil
        clipboardRestoreGeneration += 1

        guard let snapshot = clipboard.snapshotCurrent() else {
            clipboardPlan = nil
            return false
        }
        clipboardPlan = ClipboardPlan(
            snapshot: snapshot,
            expectedChangeCount: currentCount,
            operationID: operationID
        )
        return true
    }

    /// Finishes the clipboard part of a session synchronously and schedules
    /// the documented 1200 ms restore. The delayed task owns an immutable
    /// snapshot and only restores if no newer session/copy superseded it and
    /// the pasteboard still has our change count.
    private func scheduleClipboardRestoreIfNeeded() {
        guard let plan = clipboardPlan else { return }
        clipboardPlan = nil
        clipboardRestoreGeneration += 1
        let generation = clipboardRestoreGeneration
        let snapshot = plan.snapshot
        let expected = plan.expectedChangeCount
        let clock = self.clock
        pendingClipboardRestore?.task.cancel()
        let task = Task { @MainActor [weak self] in
            await clock.sleep(milliseconds: 1_200)
            guard !Task.isCancelled,
                  let self,
                  self.clipboardRestoreGeneration == generation,
                  self.pendingClipboardRestore?.generation == generation else {
                return
            }
            self.pendingClipboardRestore = nil
            _ = self.clipboard.restore(snapshot, ifChangeCountMatches: expected)
        }
        pendingClipboardRestore = PendingClipboardRestore(
            snapshot: snapshot,
            expectedChangeCount: expected,
            generation: generation,
            task: task
        )
    }

    private func isValidPasteTarget() -> Bool {
        guard let pid = pasteTargetProcessIdentifier,
              pid > 0,
              let targetApplication = workspace.application(processIdentifier: pid),
              !targetApplication.isTerminated,
              targetApplication.isActive else {
            return false
        }
        if let targetWindow = pasteTargetWindow {
            guard let currentWindow = pasteController.focusedWindow(for: pid),
                  CFEqual(currentWindow, targetWindow) else {
                return false
            }
        }
        if let element = pasteTargetElement {
            return !pasteController.isSecureField(element)
                && pasteController.isFocused(element, processIdentifier: pid)
        }
        guard let id = chatGPTWindowID, targetApplication.bundleIdentifier == "com.openai.codex",
              let app = workspace.frontmostApplication, app.processIdentifier == pid,
              app.isActive, !app.isTerminated, app.bundleIdentifier == targetApplication.bundleIdentifier,
              pasteController.focusedElement(for: pid) == nil else { return false }
        return pasteController.safeChatGPTWindow(for: pid) == id
    }

    // Electron can publish its focused editor asynchronously after AX is enabled.
    // Retry only at startup, while recording audio, never at delivery time.
    private func resolveDelayedChatGPTEditor(launchID: UUID) async {
        guard pasteTargetElement == nil, let window = pasteTargetWindow,
              let pid = pasteTargetProcessIdentifier,
              workspace.frontmostApplication?.bundleIdentifier == "com.openai.codex",
              settings.autoPaste, pasteController.isAccessibilityTrusted else { return }
        isPreparingRecording = false
        for delay in [25, 50, 100] {
            await clock.sleep(milliseconds: delay)
            guard !Task.isCancelled, activeLaunchID == launchID, state == .recording,
                  !pasteFocusLost, pasteTargetElement == nil, pasteTargetProcessIdentifier == pid,
                  let app = workspace.frontmostApplication, app.processIdentifier == pid,
                  app.bundleIdentifier == "com.openai.codex", app.isActive, !app.isTerminated,
                  let current = pasteController.focusedWindow(for: pid), CFEqual(current, window)
            else {
                if activeLaunchID == launchID { chatGPTWindowID = nil }
                return
            }
            if let field = pasteController.focusedElement(for: pid) {
                chatGPTWindowID = nil
                guard !pasteController.isSecureField(field),
                      pasteController.isFocused(field, processIdentifier: pid) else { return }
                pasteTargetElement = field
                return
            }
        }
    }

    private func clearPasteTarget() {
        pasteTargetProcessIdentifier = nil
        pasteTargetElement = nil
        pasteTargetWindow = nil
        chatGPTWindowID = nil
    }

    private func capturePasteTargetApplication(capturesField: Bool = true) {
        clearPasteTarget()

        guard let frontmostApplication = workspace.frontmostApplication,
              frontmostApplication.processIdentifier > 0,
              frontmostApplication.bundleIdentifier != Bundle.main.bundleIdentifier,
              !frontmostApplication.isTerminated else {
            return
        }

        pasteTargetProcessIdentifier = frontmostApplication.processIdentifier
        if capturesField {
            let pid = frontmostApplication.processIdentifier
            if frontmostApplication.bundleIdentifier == "com.openai.codex",
               frontmostApplication.isActive, settings.autoPaste, pasteController.isAccessibilityTrusted {
                chatGPTWindowID = pasteController.safeChatGPTWindow(for: pid)
                pasteController.enableElectronAccessibility(for: pid)
            }
            pasteTargetElement = pasteController.focusedElement(for: pid)
            if pasteTargetElement != nil { chatGPTWindowID = nil }
            pasteTargetWindow = pasteController.focusedWindow(for: pid)
        }
    }

    private func startRecordingSegment(mlxModel: (any MLXSpeechModel)?) throws {
        refreshAudioInputDevices()
        let audioInputDevice = try selectedAudioInputDevice()
        currentSegmentFillerCount = 0
        didFlashFillerThisSegment = false
        let launchID = activeLaunchID
        try recorder.start(
            localeIdentifier: settings.localeIdentifier,
            audioInputDevice: audioInputDevice,
            mlxModel: mlxModel,
            mlxStreaming: mlxModel != nil && selectedDescriptor.mode.isStreaming,
            onPartialTranscript: { [weak self] partial in
                guard let self, self.activeLaunchID == launchID else { return }
                self.updateLivePreview(partial)
            },
            onRecognitionFailure: { [weak self] error in
                guard let self, self.activeLaunchID == launchID, self.state == .recording else { return }
                // Ordinary finalization failures arrive via rotate(). An overflow
                // can arrive independently while the next segment is buffering.
                if self.isSegmentOperationInProgress {
                    guard case RecordingError.audioQueueOverflow = error else { return }
                }
                self.finishWithRecordingError(error)
            }
        )
    }

    private func selectedAudioInputDevice() throws -> AudioInputDevice? {
        try audioInputDeviceManager.resolveDevice(
            selectedUID: settings.audioInputDeviceUID,
            devices: audioInputDevices
        )
    }

    private struct SegmentResult {
        var hasText: Bool
        var pasted: Bool
        var confirmed: Bool
    }

    private func finishCurrentSegment(rotating: Bool, launchID: UUID?) async throws -> SegmentResult {
        isSegmentOperationInProgress = true
        insertionGeneration += 1
        let finishingSegmentID = currentSegmentID
        let operationGeneration = insertionGeneration
        defer {
            if activeLaunchID == launchID, insertionGeneration == operationGeneration {
                isSegmentOperationInProgress = false
            }
        }

        // Rotation keeps the audio engine and the input tap running: the
        // controller buffers audio while the finished segment finalizes and
        // replays it into the next request, so no speech is lost at the seam.
        let transcript: String
        if rotating {
            transcript = try await recorder.rotate()
            guard activeLaunchID == launchID, operationGeneration == insertionGeneration else {
                throw CancellationError()
            }
            // The recorder immediately starts the next segment after rotate().
            currentSegmentID += 1
        } else {
            transcript = try await recorder.stop()
            guard activeLaunchID == launchID, operationGeneration == insertionGeneration else {
                throw CancellationError()
            }
        }

        let bestTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = completedTranscript.isEmpty ? "" : " "

        if !bestTranscript.isEmpty {
            appendCompletedSegment(bestTranscript)

            // Streaming recognition flashes on partials. If the engine only
            // returns a final transcript, fall back to one flash here.
            if !isTestDictation,
               settings.speechHygieneEnabled,
               !didFlashFillerThisSegment,
               FillerAnalyzer().analyze(bestTranscript).fillerCount > 0 {
                statusIndicator.flashFillerAlert(segmentID: finishingSegmentID)
            }
        }

        // The finished chunk is already part of `completedTranscript`, so drop
        // the partial that produced it; otherwise the chip would show the same
        // words twice until the next partial arrives.
        currentSegmentPartial = ""
        currentSegmentFillerCount = 0
        didFlashFillerThisSegment = false
        publishOverlayText()

        guard !bestTranscript.isEmpty else {
            return SegmentResult(hasText: false, pasted: false, confirmed: false)
        }

        // Paste each segment as a finished chunk. Partial results are revised
        // by the recognizer while speaking, so streaming them creates
        // duplicates inside the text field.
        let insertion = await insert(separator + bestTranscript)
        guard activeLaunchID == launchID, operationGeneration == insertionGeneration else {
            throw CancellationError()
        }
        allSegmentsPasted = allSegmentsPasted && insertion.sent
        allSegmentsConfirmed = allSegmentsConfirmed && insertion.confirmed
        return SegmentResult(
            hasText: true,
            pasted: insertion.sent,
            confirmed: insertion.confirmed
        )
    }

    /// Partial results are revised at the tail, so the chip shows them as a
    /// preview only; the target field still receives finished chunks.
    private func updateLivePreview(_ partial: String) {
        guard state == .recording else { return }
        currentSegmentPartial = partial
        publishOverlayText()
        flashFillerIfNew(in: partial)
    }

    /// Watches partial results so the chip reacts as soon as the recognizer
    /// produces a filler word, instead of waiting for the segment to finish.
    private func flashFillerIfNew(in partial: String) {
        guard !isTestDictation,
              settings.speechHygieneEnabled else {
            return
        }

        let count = FillerAnalyzer().analyze(partial).fillerCount
        guard count > currentSegmentFillerCount else { return }

        currentSegmentFillerCount = count
        didFlashFillerThisSegment = true
        statusIndicator.flashFillerAlert(segmentID: currentSegmentID)
    }

    /// Everything already pasted plus the words recognized so far in the
    /// current chunk. Long transcripts are truncated from the head by the chip.
    private var previewText: String {
        [completedTranscript, currentSegmentPartial]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Sends one monotonically versioned full hypothesis to the overlay.
    /// Empty intermediate strings are ignored by the overlay itself; the
    /// original transcript used for insertion/history is never altered here.
    private func publishOverlayText() {
        guard let id = voiceSessionID else { return }
        overlayRevision += 1
        let text = previewText
        let highlights = settings.speechHygieneEnabled && !isTestDictation
            ? FillerAnalyzer().highlightRanges(in: text) : []
        statusIndicator.textUpdated(id, revision: overlayRevision, text: text, highlights: highlights)
    }

    private func appendCompletedSegment(_ text: String) {
        if completedTranscript.isEmpty {
            completedTranscript = text
        } else {
            completedTranscript += " " + text
        }

        lastTranscript = completedTranscript
    }

    private func scheduleStatusReset() {
        statusResetTask?.cancel()
        statusResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            switch self.state {
            case .pasted, .copied:
                self.state = .idle
            default:
                break
            }
            self.statusResetTask = nil
        }
    }

    private enum VoiceSessionOutcome {
        case inserted
        case neutral
        case failed
        case cancelled
    }

    /// Reports the final orb outcome exactly once and clears the session so
    /// duplicate callbacks from the model or a late engine result are ignored.
    private func finishVoiceSession(_ outcome: VoiceSessionOutcome) {
        guard let id = voiceSessionID else { return }
        voiceSessionID = nil
        switch outcome {
        case .inserted:
            statusIndicator.inserted(id)
        case .neutral:
            statusIndicator.finishedNeutral(id)
        case .failed:
            statusIndicator.failed(id)
        case .cancelled:
            statusIndicator.cancelled(id)
        }
    }

    private func recordingOutcome(pasted: Bool) -> VoiceSessionOutcome {
        if !settings.autoPaste {
            return .neutral
        }
        if pasted {
            return allSegmentsConfirmed ? .inserted : .neutral
        }
        if !pasteController.isAccessibilityTrusted {
            return .neutral
        }
        // The original field is gone or focus moved; the transcript is saved
        // in history, so the orb fades neutrally.
        return .neutral
    }

    private func finishRecordingState(pasted: Bool, transcript: String) {
        if !settings.autoPaste {
            if copyExplicitly(transcript) {
                state = .copied("Auto paste is off. The transcript was copied to the clipboard.")
            } else {
                state = .error(settings.texts.copyFailedFeedback)
            }
            finishVoiceSession(.neutral)
        } else if pasted {
            state = .pasted
            if !allSegmentsConfirmed {
                lastCopyFailureTranscript = transcript
                copyFailureMessage = settings.texts.pasteUnconfirmedMessage
            }
            finishVoiceSession(allSegmentsConfirmed ? .inserted : .neutral)
        } else if !pasteController.isAccessibilityTrusted {
            if copyExplicitly(transcript) {
                state = .copied("Auto paste needs Accessibility access. The transcript was copied to the clipboard.")
            } else {
                state = .error(settings.texts.copyFailedFeedback)
            }
            finishVoiceSession(.neutral)
        } else {
            // The original field is gone, the clipboard snapshot was unsafe, or
            // focus moved. Keep history and offer an explicit copy instead of
            // overwriting any clipboard content automatically.
            lastCopyFailureTranscript = transcript
            if copyFailureMessage == nil {
                copyFailureMessage = settings.texts.pasteFailedMessage
            }
            state = .idle
            finishVoiceSession(.neutral)
        }

        scheduleClipboardRestoreIfNeeded()
        scheduleStatusReset()
    }

    private func finishWithRecordingError(_ error: Error) {
        stopSegmentRotationUpdates()
        insertionGeneration += 1
        isSegmentOperationInProgress = false
        clearActiveLaunch(activeLaunchID)
        pasteController.cancelPendingPaste()
        recorder.cancel()
        shouldStopAfterSegment = false
        clearPasteTarget()
        pasteFocusLost = false

        let partialTranscript = completedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partialTranscript.isEmpty {
            lastTranscript = partialTranscript
            if !isTestDictation {
                history.add(partialTranscript)
            }
        }

        if isTestDictation {
            isTestDictation = false
            testDictationResult = .failed
            state = .idle
        } else {
            state = .error(settings.texts.errorText(error))
            finishVoiceSession(.failed)
        }
        scheduleClipboardRestoreIfNeeded()
    }

    private struct PermissionSnapshot: Equatable {
        let accessibilityTrusted: Bool
        let microphoneAuthorized: Bool
        let speechAuthorized: Bool
        let hotkeyRegistered: Bool
        let autoPaste: Bool
        let usesSystemSpeechRecognition: Bool
    }

    private var lastPermissionSnapshot: PermissionSnapshot?

    /// Invalidates permission-dependent UI only when the underlying status
    /// actually changed, or when Settings asks for a forced refresh after the
    /// app becomes active. The previous implementation polled every 3 seconds
    /// and invalidated the whole view hierarchy even though nothing displayed
    /// the message it produced.
    func refreshPermissionStatus(force: Bool = false) {
        let snapshot = PermissionSnapshot(
            accessibilityTrusted: permissions.isAccessibilityTrusted,
            microphoneAuthorized: permissions.isMicrophoneAuthorized,
            speechAuthorized: permissions.isSpeechRecognitionAuthorized,
            hotkeyRegistered: hotkeyManager.isRegistered,
            autoPaste: settings.autoPaste,
            usesSystemSpeechRecognition: usesSystemSpeechRecognition
        )
        guard force || snapshot != lastPermissionSnapshot else { return }
        lastPermissionSnapshot = snapshot
        objectWillChange.send()
    }

    // MARK: - Speech hygiene

    func recordSpeechHygiene(_ text: String) {
        guard settings.speechHygieneEnabled, !text.isEmpty else { return }
        speechHygiene.record(FillerAnalyzer().analyze(text))
    }

    func refreshSpeechReport() {
        yesterdaySpeechReport = speechHygiene.dailyReport()
        hasUnseenSpeechReport = speechHygiene.hasUnseenDailyReport
    }

    func markSpeechReportSeen() {
        speechHygiene.markDailyReportSeen()
        refreshSpeechReport()
    }

    func showSpeechStats() {
        NotificationCenter.default.post(name: .dictationShowSpeechStats, object: nil)
    }

    /// Shared transactional reset used by both the Speech tab and Statistics
    /// window. History and settings are never touched.
    @discardableResult
    func performSpeechReset() -> Bool {
        do {
            try speechHygiene.reset()
            speechResetError = nil
            refreshSpeechReport()
            return true
        } catch {
            speechResetError = settings.texts.errorText(error)
            refreshSpeechReport()
            return false
        }
    }

    func refreshSpeechReportAuthorization() async {
        let status = await currentSpeechReportAuthorization()
        // Never downgrade a completed authorization request to a stale
        // notDetermined status read that raced with it.
        if speechReportAuthorization == .authorized, status == .notDetermined {
            return
        }
        speechReportAuthorization = status
        if status != .denied {
            speechReportPermissionDenied = false
        }
    }

    private func currentSpeechReportAuthorization() async -> SpeechReportAuthorization {
        if let task = speechReportAuthorizationTask {
            return await task.value
        }
        return await speechReportNotifier.authorizationStatus()
    }

    private func requestSpeechReportAuthorizationOnce() async -> SpeechReportAuthorization {
        if let task = speechReportAuthorizationTask {
            return await task.value
        }
        let notifier = speechReportNotifier
        let task = Task { @MainActor [weak self] in
            let result = await notifier.requestAuthorization()
            self?.speechReportAuthorization = result
            return result
        }
        speechReportAuthorizationTask = task
        let result = await task.value
        speechReportAuthorizationTask = nil
        return result
    }

    /// Serialized latest-wins coordinator for daily notification scheduling.
    /// Authorization prompts are shared and never hold the mutation queue;
    /// every await re-checks the desired version so a late grant cannot
    /// resurrect a disabled reminder.
    func updateSpeechReportSchedule() async {
        let entryKey = SpeechReportDesiredKey(
            enabled: settings.speechDailyReportEnabled,
            hygieneEnabled: settings.speechHygieneEnabled,
            hour: settings.speechDailyReportHour,
            minute: settings.speechDailyReportMinute,
            authorization: speechReportAuthorization
        )
        if entryKey != speechReportDesiredKey {
            speechReportDesiredKey = entryKey
            speechReportScheduleVersion &+= 1
        }
        let version = speechReportScheduleVersion

        // Disabling tracking/reminders must take effect immediately even while
        // a system authorization dialog from an older request is still open.
        guard settings.speechDailyReportEnabled, settings.speechHygieneEnabled else {
            await enqueueSpeechReportMutation(version: version)
            return
        }

        let status = await currentSpeechReportAuthorization()
        guard version == speechReportScheduleVersion else { return }
        let resolvedStatus = status == .notDetermined && speechReportAuthorization == .authorized
            ? speechReportAuthorization
            : status
        speechReportAuthorization = resolvedStatus
        if resolvedStatus != .denied {
            speechReportPermissionDenied = false
        }

        if resolvedStatus == .denied {
            speechReportPermissionDenied = true
            await enqueueSpeechReportMutation(version: version)
            // Never leave the switch looking successfully enabled without a
            // schedule. Keep the chosen hour so it is ready if access returns.
            if settings.speechDailyReportEnabled {
                settings.speechDailyReportEnabled = false
            }
            return
        }

        guard settings.speechDailyReportEnabled, settings.speechHygieneEnabled else {
            await enqueueSpeechReportMutation(version: version)
            return
        }

        var finalStatus = resolvedStatus
        if finalStatus == .notDetermined {
            finalStatus = await requestSpeechReportAuthorizationOnce()
            guard version == speechReportScheduleVersion else { return }
            speechReportAuthorization = finalStatus
        }

        if finalStatus != .authorized {
            speechReportPermissionDenied = true
            await enqueueSpeechReportMutation(version: version)
            if settings.speechDailyReportEnabled {
                settings.speechDailyReportEnabled = false
            }
            return
        }

        speechReportPermissionDenied = false
        await enqueueSpeechReportMutation(version: version)
    }

    private func enqueueSpeechReportMutation(version: Int) async {
        if speechReportLastAppliedVersion == version {
            return
        }
        let previous = speechReportMutationTask
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self,
                  version == self.speechReportScheduleVersion,
                  self.speechReportLastAppliedVersion != version else { return }
            await self.applySpeechReportSchedule(version: version)
        }
        speechReportMutationTask = task
        await task.value
    }

    private func applySpeechReportSchedule(version: Int) async {
        guard version == speechReportScheduleVersion,
              speechReportLastAppliedVersion != version else { return }

        let shouldSchedule = settings.speechDailyReportEnabled
            && settings.speechHygieneEnabled
            && speechReportAuthorization == .authorized
        guard shouldSchedule else {
            speechReportNotifier.cancelDailyReport()
            speechReportLastAppliedVersion = version
            return
        }

        do {
            try await speechReportNotifier.scheduleDailyReport(
                hour: settings.speechDailyReportHour,
                minute: settings.speechDailyReportMinute,
                title: settings.texts.speechReportNotificationTitle,
                body: settings.texts.speechReportNotificationBody
            )
            guard version == speechReportScheduleVersion else {
                // A newer state was requested while add was in flight; its
                // queued mutation will re-apply cancellation or the new time.
                return
            }
            speechReportLastAppliedVersion = version
            speechReportScheduleError = nil
        } catch {
            guard version == speechReportScheduleVersion else { return }
            speechReportLastAppliedVersion = version
            speechReportScheduleError = settings.texts.errorText(error)
            speechReportNotifier.cancelDailyReport()
            if settings.speechDailyReportEnabled {
                settings.speechDailyReportEnabled = false
            }
        }
    }

    func dismissSpeechReportScheduleError() {
        speechReportScheduleError = nil
    }

    func openNotificationSettings() {
        speechReportNotifier.openNotificationSettings()
    }

    private func registerHotkey() {
        guard !hotkeyManager.isRegistered else {
            return
        }

        hotkeyManager.register()
    }

    private func reconfigureHotkey() {
        hotkeyManager.reconfigure(hotkey: settings.hotkey)
        refreshPermissionStatus()
    }

    private func schedulePrewarm() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            prewarmIfPossible()
        }
    }

    private func prewarmIfPossible() {
        guard state == .idle,
              usesSystemSpeechRecognition,
              permissions.isMicrophoneAuthorized,
              permissions.isSpeechRecognitionAuthorized else {
            return
        }

        refreshAudioInputDevices()
        recorder.prewarm(localeIdentifier: settings.localeIdentifier, audioInputDevice: try? selectedAudioInputDevice())
    }

    private func startSegmentRotationUpdates() {
        segmentRotationTask?.cancel()
        let segmentSeconds = activeSegmentLength
        segmentRotationTask = Task { @MainActor in
            while !Task.isCancelled {
                let timing = SegmentRotationTiming(
                    segmentSeconds: segmentSeconds,
                    startedAt: Date()
                )
                let chunkDeadline = timing.chunkDeadline

                while Date() < chunkDeadline {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, state == .recording else {
                        return
                    }
                }

                // Rotate in a pause rather than at a fixed instant, so a word
                // is never cut in half between two recognition requests. A
                // segment is capped so continuous speech cannot exceed the
                // recognizer's reliable session length.
                let hardDeadline = timing.hardDeadline

                while recorder.silenceDuration < 0.25, Date() < hardDeadline {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, state == .recording else {
                        return
                    }
                }

                guard !Task.isCancelled, state == .recording else {
                    return
                }

                await rotateRecordingSegment()
            }
        }
    }

    private func stopSegmentRotationUpdates() {
        segmentRotationTask?.cancel()
        segmentRotationTask = nil
    }

    func rotateRecordingSegment() async {
        guard let launchID = activeLaunchID, state == .recording, !isSegmentOperationInProgress else {
            return
        }

        do {
            _ = try await finishCurrentSegment(rotating: true, launchID: launchID)
            guard activeLaunchID == launchID else { return }

            if shouldStopAfterSegment {
                // The hotkey was released while this seam was being finalized.
                // Finalize the segment that rotate() already started so words
                // spoken right before the release are not dropped.
                shouldStopAfterSegment = false
                await stopRecording()
            }
        } catch is CancellationError {
            guard activeLaunchID == launchID else { return }
            // A cancel can land while the seam is finalizing. Clear the queued
            // stop, but honor it if the recording is still active.
            if shouldStopAfterSegment {
                shouldStopAfterSegment = false
                if state == .recording {
                    await stopRecording()
                }
            }
            return
        } catch {
            guard activeLaunchID == launchID else { return }
            finishWithRecordingError(error)
        }
    }

    func setHotkeyPressed(_ isPressed: Bool) async {
        let wasPressed = isHotkeyPressed
        isHotkeyPressed = isPressed

        if isPressed {
            // A press during shortcut capture is suppressed, but it never
            // erases the fact that an earlier accepted press must see its release.
            guard !isHotkeyCaptureActive else { return }
            acceptedHotkeyPress = true
            // Pressing again during a seam cancels a queued stop, otherwise the
            // flag would end the recording after rotation with keys still held.
            shouldStopAfterSegment = false
        } else {
            let accepted = acceptedHotkeyPress || recordingStartedByHotkey
            let stopsNonTrial = state == .recording && !isTestDictation
            if !wasPressed && !recordingStartedByHotkey && !acceptedHotkeyPress && !stopsNonTrial {
                // A stray release (or the release of a press suppressed during
                // capture) must never stop a button-launched trial.
                acceptedHotkeyPress = false
                return
            }
            acceptedHotkeyPress = false
            guard accepted || recordingStartedByHotkey || stopsNonTrial else {
                return
            }
        }

        if isOnboardingActive {
            if isPressed {
                await startTestDictation(
                    requiresHotkey: true,
                    ownerID: onboardingOwnerID
                )
            } else if (recordingStartedByHotkey || !isTestDictation),
                      state == .recording {
                await stopRecording()
            }
            return
        }

        if isPressed {
            switch state {
            case .idle, .pasted, .copied, .error:
                await startRecording(requiresHotkey: true)
            case .recording, .transcribing:
                break
            }
        } else if state == .recording, recordingStartedByHotkey || !isTestDictation {
            await stopRecording()
        }
    }

    private func updateStatusIndicator(
        language: InterfaceLanguage? = nil,
        position: OverlayPosition? = nil
    ) {
        let activeLanguage = language ?? settings.interfaceLanguage
        let activePosition = position ?? settings.overlayPosition
        statusIndicator.setPosition(activePosition)
        statusIndicator.update(state: state, language: activeLanguage)
    }
}
