//
//  DictationModel.swift
//  dictation helper
//

import AppKit
import Combine
import Foundation

@MainActor
final class DictationModel: ObservableObject {
    @Published var state: AppState = .idle {
        didSet {
            updateStatusIndicator()
        }
    }
    @Published var lastTranscript = ""
    @Published var permissionMessage = ""
    @Published var audioInputDevices: [AudioInputDevice] = []
    @Published private(set) var isPreparingRecording = false
    @Published var isHotkeyPressed = false {
        didSet {
            updateStatusIndicator()
        }
    }
    @Published private(set) var testDictationResult: TestDictationResult?
    @Published private var mlxPreparationState: MLXModelState = .idle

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

    enum TestDictationResult {
        case saved
        case failed
    }

    let settings = AppSettings()
    let history: DictationHistory

    private let recorder = RecordingController()
    private var loadedMLXModel: (any MLXSpeechModel)?
    private var mlxLoadTask: Task<Void, Never>?
    private let audioInputDeviceManager = AudioInputDeviceManager()
    private let clipboard = ClipboardManager()
    private let pasteController = PasteController()
    private let permissions = PermissionsManager()
    private lazy var statusIndicator = StatusIndicatorController()
    private var completedTranscript = ""
    private var currentSegmentPartial = ""
    private var segmentRotationTask: Task<Void, Never>?
    private var isSegmentOperationInProgress = false
    private var shouldStopAfterSegment = false
    private var shouldRestoreClipboardAfterRecording = false
    private var clipboardRestoreGeneration = 0
    private var insertionGeneration = 0
    private var allSegmentsPasted = true
    private var pasteTargetProcessIdentifier: pid_t?
    private var pasteTargetElement: AXUIElement?
    private var pasteFocusLost = false
    private var isTestDictation = false
    private var didPromptAccessibilityThisLaunch = false
    /// While the onboarding window is open, the global hotkey drives a test
    /// dictation so it is never pasted into the active field.
    var isOnboardingActive = false
    var showsEmbeddedStatusIndicator = false {
        didSet {
            guard oldValue != showsEmbeddedStatusIndicator else { return }
            updateStatusIndicator()
        }
    }
    /// Suppresses the global hotkey while the onboarding captures a new one.
    var isHotkeyCaptureActive = false
    private lazy var hotkeyManager: HotkeyManager = {
        HotkeyManager(
            hotkey: settings.hotkey,
            activeChanged: { [weak self] isActive in
                Task { @MainActor in
                    await self?.setHotkeyPressed(isActive)
                }
            }
        )
    }()

    var menuTitle: String {
        switch state {
        case .recording:
            return "Dictating"
        case .transcribing:
            return "Transcribing"
        case .pasted:
            return "Pasted"
        case .copied:
            return "Copied"
        case .error:
            return "Dictation Error"
        case .idle:
            return "Dictation Helper"
        }
    }

    var menuIcon: String {
        switch state {
        case .recording:
            return "mic.fill"
        case .transcribing:
            return "waveform"
        case .pasted:
            return "checkmark.circle"
        case .copied:
            return "doc.on.clipboard"
        case .error:
            return "exclamationmark.triangle"
        case .idle:
            return "mic"
        }
    }

    var needsAccessibilityPermission: Bool {
        settings.autoPaste && !permissions.isAccessibilityTrusted
    }

    var canChangeRecognitionEngine: Bool {
        !isPreparingRecording && state != .recording && state != .transcribing
    }

    var usesSystemSpeechRecognition: Bool {
        selectedMLXModel == nil
    }

    private var selectedMLXModel: (any MLXSpeechModel)? {
        guard settings.recognitionEngine == .gigaAM,
              let model = loadedMLXModel, model.isAvailable else { return nil }
        return model
    }

    var mlxModelState: MLXModelState {
        if case .ready = mlxPreparationState, loadedMLXModel?.isAvailable != true {
            return .idle
        }
        return mlxPreparationState
    }

    private var cancellables = Set<AnyCancellable>()

    init(historyStore: DictationHistory? = nil) {
        history = historyStore ?? DictationHistory()
        registerHotkey()
        refreshAudioInputDevices()
        refreshPermissionMessage()
        updateStatusIndicator()
        schedulePrewarm()
        scheduleAccessibilityPrompt()

        settings.$hotkeyModifierFlags
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.reconfigureHotkey()
            }
            .store(in: &cancellables)

        settings.$hotkeyKeyCode
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.reconfigureHotkey()
            }
            .store(in: &cancellables)

        settings.$autoPaste
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.refreshPermissionMessage()
                    if self.settings.autoPaste {
                        self.promptForAccessibilityIfNeeded(force: true)
                    }
                }
            }
            .store(in: &cancellables)

        settings.$chipMaxWidth
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusIndicator()
            }
            .store(in: &cancellables)

        settings.$recognitionEngine
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshPermissionMessage()
                    self?.prewarmIfPossible()
                }
            }
            .store(in: &cancellables)

        settings.$interfaceLanguage
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusIndicator()
            }
            .store(in: &cancellables)
    }

    func toggleRecording() async {
        switch state {
        case .idle, .pasted, .copied, .error:
            await startRecording(requiresHotkey: false)
        case .recording:
            await stopRecording()
        case .transcribing:
            break
        }
    }

    var defaultAudioInputDeviceName: String {
        let texts = settings.texts
        guard let defaultDevice = audioInputDeviceManager.defaultBuiltInDevice(from: audioInputDevices) else {
            return texts.defaultMicrophone
        }

        return settings.interfaceLanguage == .ru
            ? "\(defaultDevice.name) (по умолчанию)"
            : "\(defaultDevice.name) (default)"
    }

    var selectedAudioInputDeviceName: String {
        do {
            return try selectedAudioInputDevice()?.name ?? defaultAudioInputDeviceName
        } catch {
            return settings.texts.unavailableMicrophone
        }
    }

    func refreshAudioInputDevices() {
        audioInputDevices = audioInputDeviceManager.inputDevices()
    }

    func startTestDictation() async {
        switch state {
        case .recording, .transcribing:
            return
        case .idle, .pasted, .copied, .error:
            break
        }

        testDictationResult = nil
        await startRecording(requiresHotkey: false, isTest: true)
    }

    func prepareMLXModel() {
        guard let configuration = settings.recognitionEngine.modelConfiguration,
              selectedMLXModel == nil, mlxLoadTask == nil else { return }

        loadedMLXModel = nil
        mlxPreparationState = .preparing(nil)
        let (progress, continuation) = AsyncStream<MLXModelProgress>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        mlxLoadTask = Task { [weak self] in
            let displayProgress = Task { [weak self] in
                for await update in progress {
                    self?.mlxPreparationState = .preparing(update)
                }
            }
            let result: Result<any MLXSpeechModel, Error>
            do {
                result = .success(try await configuration.load { continuation.yield($0) })
            } catch {
                result = .failure(error)
            }

            continuation.finish()
            await displayProgress.value
            guard let self else { return }
            mlxLoadTask = nil
            switch result {
            case .success(let model):
                loadedMLXModel = model
                mlxPreparationState = .ready
            case .failure(let error):
                mlxPreparationState = .failed(error.localizedDescription)
            }
            refreshPermissionMessage()
        }
    }

    /// Applies a shortcut chosen in onboarding or settings. If macOS cannot
    /// register it, the previous shortcut is restored and the change is rejected.
    @discardableResult
    func applyHotkey(_ hotkey: Hotkey) -> Bool {
        let previous = settings.hotkey
        settings.hotkey = hotkey
        hotkeyManager.reconfigure(hotkey: hotkey)

        guard hotkeyManager.isRegistered else {
            settings.hotkey = previous
            hotkeyManager.reconfigure(hotkey: previous)
            refreshPermissionMessage()
            return false
        }

        refreshPermissionMessage()
        return true
    }

    /// Opens the walkthrough from the developer section in Settings.
    func showOnboarding() {
        NotificationCenter.default.post(name: .dictationShowOnboarding, object: nil)
    }

    func startRecording(requiresHotkey: Bool = false, isTest: Bool = false) async {
        guard canChangeRecognitionEngine else { return }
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
            isPreparingRecording = false
            refreshPermissionMessage()
        }

        do {
            try await permissions.requestMicrophone()
            if mlxModel == nil {
                try await permissions.requestSpeechRecognition()
            }
            promptForAccessibilityIfNeeded()

            guard !requiresHotkey || isHotkeyPressed else {
                state = .idle
                return
            }

            capturePasteTargetApplication(capturesField: !isTest)

            if !isTest {
                captureClipboardForRecordingIfNeeded()
            }
            try startRecordingSegment(mlxModel: mlxModel)
            completedTranscript = ""
            currentSegmentPartial = ""
            statusIndicator.setLiveText("")
            lastTranscript = ""
            allSegmentsPasted = true
            pasteFocusLost = false
            state = .recording
            startSegmentRotationUpdates()
        } catch {
            await restoreClipboardAfterRecordingIfNeeded()
            if isTest {
                testDictationResult = .failed
                isTestDictation = false
            }
            state = .error(error.localizedDescription)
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

        state = .transcribing
        stopSegmentRotationUpdates()
        insertionGeneration += 1

        do {
            let segment = try await finishCurrentSegment(rotating: false)
            let bestTranscript = completedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            await restoreClipboardAfterRecordingIfNeeded()

            guard !bestTranscript.isEmpty, segment.hasText || !lastTranscript.isEmpty else {
                if isTestDictation {
                    isTestDictation = false
                    testDictationResult = .failed
                    state = .idle
                } else {
                    state = .error(RecordingError.noSpeechDetected.localizedDescription)
                }
                return
            }

            lastTranscript = bestTranscript
            history.add(bestTranscript)

            if isTestDictation {
                isTestDictation = false
                testDictationResult = .saved
                state = .idle
                return
            }

            finishRecordingState(pasted: allSegmentsPasted, transcript: bestTranscript)
        } catch is CancellationError {
            return
        } catch {
            finishWithRecordingError(error)
        }
    }

    func cancelRecording() {
        stopSegmentRotationUpdates()
        insertionGeneration += 1
        recorder.cancel()
        completedTranscript = ""
        currentSegmentPartial = ""
        statusIndicator.setLiveText("")
        isSegmentOperationInProgress = false
        shouldStopAfterSegment = false
        isTestDictation = false
        testDictationResult = nil
        pasteTargetElement = nil
        pasteFocusLost = false
        Task { @MainActor in
            await restoreClipboardAfterRecordingIfNeeded()
        }
        state = .idle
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
        refreshPermissionMessage()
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
            refreshPermissionMessage()
        } else {
            permissions.openMicrophoneSettings()
        }
    }

    func openSpeechSettings() async {
        if permissions.shouldRequestSpeechRecognition {
            try? await permissions.requestSpeechRecognition()
            refreshPermissionMessage()
        } else {
            permissions.openSpeechSettings()
        }
    }

    func copyLastTranscript() {
        guard !lastTranscript.isEmpty else {
            return
        }

        clipboardRestoreGeneration += 1
        clipboard.setText(lastTranscript)
        state = .copied("The last transcript was copied to the clipboard.")
        scheduleStatusReset()
    }

    /// Copies a finished dictation from history without touching the clipboard
    /// restore flow of an active recording.
    @discardableResult
    func copyHistoryEntry(_ entry: DictationEntry) -> Bool {
        clipboardRestoreGeneration += 1
        return clipboard.setText(entry.text)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    /// Puts `text` on the clipboard and posts Cmd+V to the paste target.
    @discardableResult
    private func insert(_ text: String) async -> Bool {
        guard !text.isEmpty, !isTestDictation else {
            return false
        }

        guard settings.autoPaste else {
            return false
        }

        guard pasteController.isAccessibilityTrusted else {
            refreshPermissionMessage()
            return false
        }

        // The design keeps the text in history when the original field is gone
        // or focus moved. Once that happens, later chunks are not pasted either,
        // so the target never receives a partial out-of-order tail.
        guard !pasteFocusLost, isPasteTargetStillFocused() else {
            pasteFocusLost = true
            return false
        }

        let generation = insertionGeneration
        guard generation == insertionGeneration, clipboard.setText(text) else {
            return false
        }

        pasteController.paste(to: resolvedPasteTarget())
        return true
    }

    private func isPasteTargetStillFocused() -> Bool {
        guard let pasteTargetProcessIdentifier,
              let targetApplication = NSRunningApplication(processIdentifier: pasteTargetProcessIdentifier),
              !targetApplication.isTerminated,
              targetApplication.isActive else {
            return false
        }

        if let pasteTargetElement {
            return pasteController.isFocused(pasteTargetElement)
        }

        return true
    }

    private func resolvedPasteTarget() -> pid_t? {
        guard let pasteTargetProcessIdentifier,
              let targetApplication = NSRunningApplication(processIdentifier: pasteTargetProcessIdentifier),
              !targetApplication.isTerminated else {
            return nil
        }

        return pasteTargetProcessIdentifier
    }

    private func capturePasteTargetApplication(capturesField: Bool = true) {
        pasteTargetProcessIdentifier = nil
        pasteTargetElement = nil

        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication,
              frontmostApplication.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return
        }

        pasteTargetProcessIdentifier = frontmostApplication.processIdentifier
        if capturesField {
            pasteTargetElement = pasteController.focusedElement()
        }
        print("[DictationModel] Paste target: \(frontmostApplication.localizedName ?? "unknown") (pid \(frontmostApplication.processIdentifier))")
    }

    private func captureClipboardForRecordingIfNeeded() {
        clipboardRestoreGeneration += 1
        shouldRestoreClipboardAfterRecording = settings.autoPaste
            && settings.restoreClipboard
            && pasteController.isAccessibilityTrusted

        if shouldRestoreClipboardAfterRecording {
            clipboard.captureCurrent()
        }
    }

    private func restoreClipboardAfterRecordingIfNeeded() async {
        guard shouldRestoreClipboardAfterRecording else {
            return
        }

        let generation = clipboardRestoreGeneration
        shouldRestoreClipboardAfterRecording = false
        await sleepIgnoringCancellation(milliseconds: 1_200)
        guard generation == clipboardRestoreGeneration else {
            return
        }

        clipboard.restoreCaptured()
    }

    private func sleepIgnoringCancellation(milliseconds: Int) async {
        let sleeper = Task.detached {
            try? await Task.sleep(for: .milliseconds(milliseconds))
        }

        await sleeper.value
    }

    private func startRecordingSegment(mlxModel: (any MLXSpeechModel)?) throws {
        refreshAudioInputDevices()
        let audioInputDevice = try selectedAudioInputDevice()
        try recorder.start(
            localeIdentifier: settings.localeIdentifier,
            audioInputDevice: audioInputDevice,
            mlxModel: mlxModel,
            onPartialTranscript: { [weak self] partial in
                self?.updateLivePreview(partial)
            },
            onRecognitionFailure: { [weak self] error in
                guard let self, self.state == .recording, !self.isSegmentOperationInProgress else { return }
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
    }

    private func finishCurrentSegment(rotating: Bool) async throws -> SegmentResult {
        isSegmentOperationInProgress = true
        insertionGeneration += 1
        defer {
            isSegmentOperationInProgress = false
        }

        // Rotation keeps the audio engine and the input tap running: the
        // controller buffers audio while the finished segment finalizes and
        // replays it into the next request, so no speech is lost at the seam.
        let transcript: String
        if rotating {
            transcript = try await recorder.rotate()
        } else {
            transcript = try await recorder.stop()
        }

        let bestTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = completedTranscript.isEmpty ? "" : " "

        if !bestTranscript.isEmpty {
            appendCompletedSegment(bestTranscript)
        }

        // The finished chunk is already part of `completedTranscript`, so drop
        // the partial that produced it; otherwise the chip would show the same
        // words twice until the next partial arrives.
        currentSegmentPartial = ""
        statusIndicator.setLiveText(previewText)

        guard !bestTranscript.isEmpty else {
            return SegmentResult(hasText: false, pasted: false)
        }

        // Paste each segment as a finished chunk. Partial results are revised
        // by the recognizer while speaking, so streaming them creates
        // duplicates inside the text field.
        let pasted = await insert(separator + bestTranscript)
        allSegmentsPasted = allSegmentsPasted && pasted
        return SegmentResult(hasText: true, pasted: pasted)
    }

    /// Partial results are revised at the tail, so the chip shows them as a
    /// preview only; the target field still receives finished chunks.
    private func updateLivePreview(_ partial: String) {
        currentSegmentPartial = partial
        statusIndicator.setLiveText(previewText)
    }

    /// Everything already pasted plus the words recognized so far in the
    /// current chunk. Long transcripts are truncated from the head by the chip.
    private var previewText: String {
        [completedTranscript, currentSegmentPartial]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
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
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            switch state {
            case .pasted, .copied:
                state = .idle
            default:
                break
            }
        }
    }

    private func finishRecordingState(pasted: Bool, transcript: String) {
        if !settings.autoPaste {
            clipboardRestoreGeneration += 1
            clipboard.setText(transcript)
            state = .copied("Auto paste is off. The transcript was copied to the clipboard.")
        } else if pasted {
            state = .pasted
        } else if !pasteController.isAccessibilityTrusted {
            clipboardRestoreGeneration += 1
            clipboard.setText(transcript)
            state = .copied("Auto paste needs Accessibility access. The transcript was copied to the clipboard.")
        } else {
            // The original field is gone or focus moved. The transcript is
            // already saved in history, so the clipboard is left untouched.
            state = .idle
        }

        scheduleStatusReset()
    }

    private func finishWithRecordingError(_ error: Error) {
        stopSegmentRotationUpdates()
        insertionGeneration += 1
        recorder.cancel()
        shouldStopAfterSegment = false
        pasteTargetElement = nil
        pasteFocusLost = false

        let partialTranscript = completedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partialTranscript.isEmpty {
            lastTranscript = partialTranscript
            history.add(partialTranscript)
        }

        if isTestDictation {
            isTestDictation = false
            testDictationResult = .failed
            state = .idle
        } else {
            state = .error(error.localizedDescription)
        }

        Task { @MainActor in
            await restoreClipboardAfterRecordingIfNeeded()
        }
    }

    private var permissionPollTask: Task<Void, Never>?

    func refreshPermissionMessage() {
        var messages: [String] = []

        let needsAccessibility = settings.autoPaste && !permissions.isAccessibilityTrusted

        if needsAccessibility {
            messages.append("Accessibility permission needed for auto paste: enable this app in System Settings > Privacy & Security > Accessibility.")
        }

        if !hotkeyManager.isRegistered {
            if let registrationError = hotkeyManager.registrationError {
                messages.append("Global hotkey \(settings.hotkey.displayName) could not be registered (status \(registrationError)). It may be used by another app or system shortcut.")
            } else {
                messages.append("Global hotkey \(settings.hotkey.displayName) is not registered.")
            }
        }

        if !permissions.isMicrophoneAuthorized {
            messages.append(permissions.shouldRequestMicrophone
                ? "Allow microphone access when you start your first recording."
                : "Microphone permission needed: enable it in System Settings > Privacy & Security > Microphone.")
        }

        let needsSpeechRecognition = usesSystemSpeechRecognition
            && !permissions.isSpeechRecognitionAuthorized
        if needsSpeechRecognition {
            messages.append(permissions.shouldRequestSpeechRecognition
                ? "Allow Speech Recognition access when you start your first recording."
                : "Speech Recognition permission needed: enable it in System Settings > Privacy & Security > Speech Recognition.")
        }

        permissionMessage = messages.joined(separator: "\n")

        let needsPoll = needsAccessibility
            || !permissions.isMicrophoneAuthorized
            || needsSpeechRecognition
        if needsPoll {
            startPermissionPolling()
        } else {
            stopPermissionPolling()
        }
    }

    private func startPermissionPolling() {
        guard permissionPollTask == nil else { return }
        permissionPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await MainActor.run {
                    guard let self else {
                        return
                    }
                    self.refreshPermissionMessage()
                }
            }
        }
    }

    private func stopPermissionPolling() {
        permissionPollTask?.cancel()
        permissionPollTask = nil
    }

    private func registerHotkey() {
        guard !hotkeyManager.isRegistered else {
            return
        }

        hotkeyManager.register()
    }

    private func reconfigureHotkey() {
        hotkeyManager.reconfigure(hotkey: settings.hotkey)
        refreshPermissionMessage()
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
        segmentRotationTask = Task { @MainActor in
            while !Task.isCancelled {
                let chunkSeconds = min(max(4.0, settings.recognitionSegmentSeconds), 40)
                let chunkDeadline = Date().addingTimeInterval(chunkSeconds)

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
                let graceSeconds = max(0, min(8.0, chunkSeconds * 0.6, 40 - chunkSeconds))
                let hardDeadline = chunkDeadline.addingTimeInterval(graceSeconds)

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

    private func rotateRecordingSegment() async {
        guard state == .recording, !isSegmentOperationInProgress else {
            return
        }

        do {
            _ = try await finishCurrentSegment(rotating: true)

            if shouldStopAfterSegment {
                // The hotkey was released while this seam was being finalized.
                // Finalize the segment that rotate() already started so words
                // spoken right before the release are not dropped.
                shouldStopAfterSegment = false
                await stopRecording()
            }
        } catch is CancellationError {
            return
        } catch {
            finishWithRecordingError(error)
        }
    }

    private func setHotkeyPressed(_ isPressed: Bool) async {
        isHotkeyPressed = isPressed

        guard !isHotkeyCaptureActive else {
            return
        }

        if isOnboardingActive {
            if isPressed {
                await startTestDictation()
            } else if state == .recording {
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
        } else if state == .recording {
            await stopRecording()
        }
    }

    private func updateStatusIndicator() {
        statusIndicator.update(
            state: showsEmbeddedStatusIndicator ? .idle : state,
            maxChipWidth: CGFloat(settings.chipMaxWidth),
            language: settings.interfaceLanguage
        )
    }
}
