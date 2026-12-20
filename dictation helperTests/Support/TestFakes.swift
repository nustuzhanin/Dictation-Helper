//
//  TestFakes.swift
//  dictation helperTests
//
//  Deterministic stand-ins for every system-facing port. Contained in the test
//  target so production code never links them.
//

import ApplicationServices
import Carbon
import Foundation
@testable import Dictation_Helper

// MARK: - Isolated defaults

final class TestDefaults {
    let suiteName: String
    let defaults: UserDefaults

    init() {
        suiteName = "DictationHelperTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

// MARK: - Permissions

@MainActor
final class FakePermissions: PermissionsProviding {
    var isAccessibilityTrusted = true
    var isMicrophoneAuthorized = true
    var shouldRequestMicrophone = false
    var isSpeechRecognitionAuthorized = true
    var shouldRequestSpeechRecognition = false

    var microphoneError: Error?
    var speechError: Error?
    var microphoneRequestHandler: (() async throws -> Void)?
    var speechRequestHandler: (() async throws -> Void)?

    private(set) var microphoneRequests = 0
    private(set) var speechRequests = 0
    private(set) var accessibilityPrompts = 0
    private(set) var openedSettings: [String] = []
    private(set) var requestLog: [String] = []

    func requestMicrophone() async throws {
        microphoneRequests += 1
        requestLog.append("microphone")
        if let microphoneRequestHandler {
            try await microphoneRequestHandler()
        }
        if let microphoneError {
            throw microphoneError
        }
        isMicrophoneAuthorized = true
    }

    func requestSpeechRecognition() async throws {
        speechRequests += 1
        requestLog.append("speech")
        if let speechRequestHandler {
            try await speechRequestHandler()
        }
        if let speechError {
            throw speechError
        }
        isSpeechRecognitionAuthorized = true
    }

    @discardableResult
    func requestAccessibilityPrompt() -> Bool {
        accessibilityPrompts += 1
        return isAccessibilityTrusted
    }

    func openAccessibilitySettings() {
        openedSettings.append("accessibility")
    }

    func openMicrophoneSettings() {
        openedSettings.append("microphone")
    }

    func openSpeechSettings() {
        openedSettings.append("speech")
    }
}

// MARK: - Recording

@MainActor
final class FakeRecorder: RecordingSession {
    var silenceDuration: TimeInterval = 10

    var startError: Error?
    var rotateResult: Result<String, Error> = .success("hello world")
    var stopResult: Result<String, Error> = .success("hello world")

    private(set) var startCount = 0
    private(set) var cancelCount = 0
    private(set) var prewarmCount = 0
    private(set) var lastLocaleIdentifier: String?
    private(set) var lastDevice: AudioInputDevice?
    private(set) var lastMLXModel: (any MLXSpeechModel)?
    private(set) var lastMLXStreaming: Bool?

    var partialHandler: ((String) -> Void)?
    var failureHandler: ((Error) -> Void)?

    var onStop: (() async -> Void)?
    var onRotate: (() async -> Void)?

    func prewarm(localeIdentifier: String, audioInputDevice: AudioInputDevice?) {
        prewarmCount += 1
    }

    func start(
        localeIdentifier: String,
        audioInputDevice: AudioInputDevice?,
        mlxModel: (any MLXSpeechModel)?,
        mlxStreaming: Bool,
        onPartialTranscript: @escaping (String) -> Void,
        onRecognitionFailure: @escaping (Error) -> Void
    ) throws {
        if let startError {
            throw startError
        }
        startCount += 1
        lastLocaleIdentifier = localeIdentifier
        lastDevice = audioInputDevice
        lastMLXModel = mlxModel
        lastMLXStreaming = mlxStreaming
        partialHandler = onPartialTranscript
        failureHandler = onRecognitionFailure
    }

    func rotate() async throws -> String {
        await onRotate?()
        return try rotateResult.get()
    }

    func stop() async throws -> String {
        await onStop?()
        return try stopResult.get()
    }

    func cancel() {
        cancelCount += 1
    }
}

// MARK: - MLX model loading

nonisolated final class FakeMLXLoader: MLXModelLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var storedResult: Result<any MLXSpeechModel, Error> = .success(FakeMLXSpeechModel())
    private var storedProgress: [MLXModelProgress] = []
    private var storedOnLoad: (() async -> Void)?
    private var loads = 0
    private var waiters: [(target: Int, continuation: CheckedContinuation<Bool, Never>)] = []

    var result: Result<any MLXSpeechModel, Error> {
        get { lock.withLock { storedResult } }
        set { lock.withLock { storedResult = newValue } }
    }

    var progress: [MLXModelProgress] {
        get { lock.withLock { storedProgress } }
        set { lock.withLock { storedProgress = newValue } }
    }

    var onLoad: (() async -> Void)? {
        get { lock.withLock { storedOnLoad } }
        set { lock.withLock { storedOnLoad = newValue } }
    }

    var loadCount: Int {
        lock.withLock { loads }
    }

    func waitForLoadCount(atLeast target: Int = 1) async -> Bool {
        await withCheckedContinuation { continuation in
            var alreadyReached = false
            lock.lock()
            if loads >= target {
                alreadyReached = true
            } else {
                waiters.append((target, continuation))
            }
            lock.unlock()
            if alreadyReached {
                continuation.resume(returning: true)
            }
        }
    }

    func load(
        configuration: MLXModelConfiguration,
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> any MLXSpeechModel {
        var resumedWaiters: [CheckedContinuation<Bool, Never>] = []
        let snapshot = lock.withLock {
            loads += 1
            waiters.removeAll { waiter in
                guard loads >= waiter.target else { return false }
                resumedWaiters.append(waiter.continuation)
                return true
            }
            return (storedResult, storedProgress, storedOnLoad)
        }
        for continuation in resumedWaiters {
            continuation.resume(returning: true)
        }
        await snapshot.2?()
        for update in snapshot.1 {
            onProgress(update)
        }
        return try snapshot.0.get()
    }
}

nonisolated final class FakeMLXSpeechModel: MLXSpeechModel, @unchecked Sendable {
    let isAvailable: Bool

    init(isAvailable: Bool = true) {
        self.isAvailable = isAvailable
    }

    func makeStream() throws -> any MLXSpeechStream {
        FakeMLXSpeechStream()
    }
}

nonisolated final class FakeMLXSpeechStream: MLXSpeechStream, @unchecked Sendable {
    func append(_ samples: [Float]) throws -> String { "" }
    func finish() throws -> String { "" }
    func cancel() {}
}

// MARK: - Clipboard

@MainActor
final class FakeClipboard: Clipboard {
    private var storage: String? {
        didSet { capturedText = storage }
    }
    var capturedText: String?
    var setTextSucceeds = true
    private(set) var changeCount = 0
    private(set) var capturedCount = 0
    private(set) var restoreCount = 0
    private(set) var setTexts: [String] = []
    /// Simulates a clipboard whose full contents cannot be restored safely
    /// (concealed data, too large, or changed while reading).
    var snapshotUnavailable = false
    var restoreSucceeds = true
    var attemptSnapshots = 0

    var currentText: String? {
        get { storage }
        set {
            storage = newValue
            changeCount += 1
        }
    }

    init() {
        storage = nil
        capturedText = nil
    }

    func snapshotCurrent() -> ClipboardSnapshot? {
        attemptSnapshots += 1
        guard !snapshotUnavailable else { return nil }
        capturedCount += 1
        capturedText = storage
        if let storage {
            return ClipboardSnapshot(items: [
                ClipboardSnapshotItem(representations: [
                    "public.utf8-plain-text": Data(storage.utf8),
                ]),
            ])
        }
        return ClipboardSnapshot(items: [])
    }

    func writeTransient(_ text: String, ifChangeCountMatches expected: Int) -> ClipboardWriteResult {
        guard expected == changeCount else { return .unchanged }
        setTexts.append(text)
        if !setTextSucceeds {
            // clearContents still changes ownership before the failed write.
            storage = nil
            changeCount += 1
            return .failedAfterClear(changeCount: changeCount)
        }
        storage = text
        changeCount += 1
        return .written(changeCount: changeCount)
    }

    func writeUserText(_ text: String) -> Bool {
        setTexts.append(text)
        guard setTextSucceeds else {
            storage = nil
            changeCount += 1
            return false
        }
        storage = text
        changeCount += 1
        return true
    }

    func restore(_ snapshot: ClipboardSnapshot, ifChangeCountMatches expected: Int) -> Bool {
        guard restoreSucceeds, changeCount == expected else { return false }
        restoreCount += 1
        let restored: String? = snapshot.items.first
            .flatMap { $0.representations["public.utf8-plain-text"] }
            .flatMap { String(data: $0, encoding: .utf8) }
        storage = restored
        changeCount += 1
        return true
    }
}

// MARK: - Paste

@MainActor
final class FakePaste: PasteTargeting {
    var isAccessibilityTrusted = true
    var focusedElementValue: AXUIElement?
    var focusedWindowValue: AXUIElement?
    var isFocusedValue = true
    var isFocusedForProcessValue: Bool?
    var isSecureFieldValue = false
    /// The live controller reports `.confirmed` only after a field change
    /// notification; fakes default to the honest "command sent, no proof".
    var confirmationResult: PasteDelivery = .unconfirmed
    var beforeSend: (() -> Void)?

    private(set) var pasteCount = 0
    private(set) var pastedProcessIdentifiers: [pid_t?] = []
    private(set) var lastConfirmationTimeoutMilliseconds: Int?
    private(set) var cancelledPasteCount = 0

    var safeWindowID: CGWindowID?
    func safeChatGPTWindow(for pid: pid_t) -> CGWindowID? { safeWindowID }

    var onEnableElectron: ((pid_t) -> Void)?
    func enableElectronAccessibility(for pid: pid_t) {
        onEnableElectron?(pid)
    }

    func focusedElement(for pid: pid_t) -> AXUIElement? {
        focusedElementValue
    }

    func focusedWindow(for pid: pid_t) -> AXUIElement? {
        focusedWindowValue
    }

    func isFocused(_ element: AXUIElement) -> Bool {
        guard isFocusedValue else { return false }
        if let focusedElementValue {
            return CFEqual(element, focusedElementValue)
        }
        return true
    }

    func isFocused(_ element: AXUIElement, processIdentifier: pid_t) -> Bool {
        guard processIdentifier > 0 else { return false }
        if let isFocusedForProcessValue { return isFocusedForProcessValue }
        return isFocused(element)
    }

    func isSecureField(_ element: AXUIElement) -> Bool {
        isSecureFieldValue
    }

    func paste(to processIdentifier: pid_t) {
        pasteCount += 1
        pastedProcessIdentifiers.append(processIdentifier)
    }

    func cancelPendingPaste() {
        cancelledPasteCount += 1
    }

    func pasteAndConfirm(
        to processIdentifier: pid_t,
        focusedElement: AXUIElement?,
        timeoutMilliseconds: Int,
        canSend: () -> Bool
    ) async -> PasteDelivery {
        guard processIdentifier > 0,
              let focusedElement,
              !isSecureField(focusedElement),
              isFocused(focusedElement, processIdentifier: processIdentifier) else {
            return .notSent
        }
        lastConfirmationTimeoutMilliseconds = timeoutMilliseconds
        beforeSend?()
        if confirmationResult == .notSent || !canSend() { return .notSent }
        paste(to: processIdentifier)
        return confirmationResult
    }
}

// MARK: - Hotkey

final class FakeHotkey: HotkeyRegistering {
    var isRegistered = false
    var registrationError: OSStatus?
    var onActiveChanged: ((Bool) -> Void)?
    var registrationSucceeds = true
    /// Optional per-replacement hook for simulating conflicts without touching
    /// the existing registration.
    var replaceHandler: ((Hotkey) -> Bool)?
    private(set) var registeredHotkey: Hotkey?
    var currentHotkey: Hotkey = .default
    private(set) var isActive = false

    private(set) var registerCount = 0
    private(set) var unregisterCount = 0
    private(set) var reconfiguredHotkeys: [Hotkey] = []
    private(set) var replaceAttempts: [Hotkey] = []
    private(set) var failedReplacements: [Hotkey] = []

    func register() {
        registerCount += 1
        if registrationSucceeds {
            isRegistered = true
            registeredHotkey = currentHotkey
            registrationError = nil
        } else {
            isRegistered = false
            registeredHotkey = nil
            registrationError = OSStatus(-1)
        }
    }

    func unregister() {
        unregisterCount += 1
        if isActive {
            isActive = false
            onActiveChanged?(false)
        }
        isRegistered = false
        registeredHotkey = nil
    }

    /// Simulates Carbon delivering a press/release for the registered shortcut.
    func simulatePress() {
        guard isRegistered, !isActive else { return }
        isActive = true
        onActiveChanged?(true)
    }

    func simulateRelease() {
        guard isActive else { return }
        isActive = false
        onActiveChanged?(false)
    }

    @discardableResult
    func replaceHotkey(with hotkey: Hotkey) -> Bool {
        if isRegistered, registeredHotkey == hotkey { return true }
        replaceAttempts.append(hotkey)
        let succeeds = replaceHandler?(hotkey) ?? registrationSucceeds
        guard succeeds else {
            failedReplacements.append(hotkey)
            // A failed candidate registration leaves the old registration alone.
            return false
        }
        if isActive {
            isActive = false
            onActiveChanged?(false)
        }
        currentHotkey = hotkey
        registeredHotkey = hotkey
        isRegistered = true
        registrationError = nil
        reconfiguredHotkeys.append(hotkey)
        return true
    }

    func reconfigure(hotkey: Hotkey) {
        _ = replaceHotkey(with: hotkey)
    }
}

// MARK: - Workspace

@MainActor
final class FakeWorkspace: WorkspaceProviding {
    var frontmost: WorkspaceApplication?
    var applications: [pid_t: WorkspaceApplication] = [:]

    var frontmostApplication: WorkspaceApplication? {
        frontmost
    }

    func application(processIdentifier: pid_t) -> WorkspaceApplication? {
        applications[processIdentifier]
    }
}

// MARK: - Audio devices

@MainActor
final class FakeAudioDevices: AudioInputDeviceProviding {
    var devices: [AudioInputDevice] = []
    var resolveError: Error?

    func inputDevices() -> [AudioInputDevice] {
        devices
    }

    func defaultBuiltInDevice(from devices: [AudioInputDevice]) -> AudioInputDevice? {
        devices.first { $0.isBuiltIn } ?? devices.first
    }

    func resolveDevice(selectedUID: String, devices: [AudioInputDevice]) throws -> AudioInputDevice? {
        if let resolveError {
            throw resolveError
        }
        guard !selectedUID.isEmpty else {
            return defaultBuiltInDevice(from: devices)
        }
        guard let device = devices.first(where: { $0.id == selectedUID }) else {
            throw AudioInputDeviceError.selectedDeviceUnavailable(selectedUID)
        }
        return device
    }
}

// MARK: - Clock

@MainActor
final class FakeClock: Clock {
    private(set) var sleeps: [Int] = []
    var onSleep: ((Int) -> Void)?

    func sleep(milliseconds: Int) async {
        sleeps.append(milliseconds)
        onSleep?(milliseconds)
    }
}

// MARK: - Status indicator

@MainActor
final class FakeStatusIndicator: DictationOverlayPresenting {
    enum Event: Equatable {
        case started(UUID)
        case text(UUID, Int, String)
        case processing(UUID)
        case inserted(UUID)
        case neutral(UUID)
        case cancelled(UUID)
        case failed(UUID)
    }

    private(set) var states: [AppState] = []
    private(set) var languages: [InterfaceLanguage] = []
    private(set) var positions: [OverlayPosition] = []
    private(set) var fillerAlertSegments: [Int] = []
    var fillerAlerts: Int { fillerAlertSegments.count }
    private(set) var events: [Event] = []
    private(set) var highlightEvents: [(revision: Int, highlights: [TextHighlightRange])] = []

    var textEvents: [(revision: Int, text: String)] {
        events.compactMap { event in
            if case .text(_, let revision, let text) = event {
                return (revision, text)
            }
            return nil
        }
    }

    func update(state: AppState, language: InterfaceLanguage) {
        states.append(state)
        languages.append(language)
    }

    func setPosition(_ position: OverlayPosition) {
        positions.append(position)
    }

    func sessionStarted(_ id: UUID) {
        events.append(.started(id))
    }

    func textUpdated(
        _ id: UUID,
        revision: Int,
        text: String,
        highlights: [TextHighlightRange]
    ) {
        events.append(.text(id, revision, text))
        highlightEvents.append((revision, highlights))
    }

    func textUpdated(_ id: UUID, revision: Int, text: String) {
        textUpdated(id, revision: revision, text: text, highlights: [])
    }

    func beganProcessing(_ id: UUID) {
        events.append(.processing(id))
    }

    func inserted(_ id: UUID) {
        events.append(.inserted(id))
    }

    func finishedNeutral(_ id: UUID) {
        events.append(.neutral(id))
    }

    func cancelled(_ id: UUID) {
        events.append(.cancelled(id))
    }

    func failed(_ id: UUID) {
        events.append(.failed(id))
    }

    func flashFillerAlert(segmentID: Int) {
        fillerAlertSegments.append(segmentID)
    }
}

nonisolated func highlightedSubstrings(
    in text: String,
    ranges: [TextHighlightRange]
) -> [String] {
    highlightedSubstrings(
        in: text,
        ranges: ranges.map { $0.location..<$0.upperBound }
    )
}

nonisolated func highlightedSubstrings(
    in text: String,
    ranges: [Range<Int>]
) -> [String] {
    let nsText = text as NSString
    return ranges.compactMap { range in
        let nsRange = NSRange(location: range.lowerBound, length: range.upperBound - range.lowerBound)
        guard nsRange.location >= 0,
              nsRange.length > 0,
              nsRange.location + nsRange.length <= nsText.length else {
            return nil
        }
        return nsText.substring(with: nsRange)
    }
}

// MARK: - Speech report notifications

@MainActor
final class FakeSpeechReportNotifier: SpeechReportNotifying {
    var status: SpeechReportAuthorization = .notDetermined
    var requestResult: SpeechReportAuthorization = .authorized
    private(set) var authorizationRequests = 0
    private(set) var scheduledReports: [(hour: Int, minute: Int, title: String, body: String)] = []
    private(set) var activeRequests: [String: DateComponents] = [:]
    var foreignRequests: [String: DateComponents] = [
        "other-notification": DateComponents(hour: 9, minute: 0)
    ]
    private(set) var cancelCount = 0
    private(set) var openSettingsCount = 0

    static let dailyIdentifier = "speech-hygiene-daily-report"

    func authorizationStatus() async -> SpeechReportAuthorization {
        status
    }

    func requestAuthorization() async -> SpeechReportAuthorization {
        authorizationRequests += 1
        status = requestResult
        return requestResult
    }

    var scheduleError: Error?

    func scheduleDailyReport(hour: Int, minute: Int, title: String, body: String) async throws {
        if let scheduleError {
            throw scheduleError
        }
        // Same fixed identifier replaces the previous reminder.
        activeRequests[Self.dailyIdentifier] = DateComponents(hour: hour, minute: minute)
        scheduledReports = [(hour, minute, title, body)]
    }

    func cancelDailyReport() {
        cancelCount += 1
        activeRequests.removeValue(forKey: Self.dailyIdentifier)
    }

    func openNotificationSettings() {
        openSettingsCount += 1
    }
}

nonisolated final class FakeMetalAvailability: MetalAvailabilityProviding, @unchecked Sendable {
    var isAvailable = true
}

final class FakeTermination {
    private(set) var count = 0
    func call() { count += 1 }
}

final class ModelLibraryOverrideBox {
    var library: MLXModelLibrary?
}

// MARK: - Environment

final class HistoryTestStorage {
    let directory: URL
    let keyProvider = InMemoryHistoryKeyProvider()

    init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictation-history-tests-\(UUID().uuidString)", isDirectory: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

@MainActor
struct TestEnvironment {
    let store: TestDefaults
    private let historyStorage: HistoryTestStorage
    let settings: AppSettings
    let history: HistoryStore
    var historyDirectory: URL { historyStorage.directory }
    var historyKeyProvider: InMemoryHistoryKeyProvider { historyStorage.keyProvider }
    let permissions = FakePermissions()
    let recorder = FakeRecorder()
    let mlxLoader = FakeMLXLoader()
    let clipboard = FakeClipboard()
    let paste = FakePaste()
    let hotkey = FakeHotkey()
    let workspace = FakeWorkspace()
    let audioDevices = FakeAudioDevices()
    let clock = FakeClock()
    let statusIndicator = FakeStatusIndicator()
    let speechHygiene: SpeechHygieneStore
    let speechReportNotifier = FakeSpeechReportNotifier()
    let termination = FakeTermination()
    let metal = FakeMetalAvailability()
    let modelLibraryBox = ModelLibraryOverrideBox()
    var modelLibraryOverride: MLXModelLibrary? { modelLibraryBox.library }

    var defaults: UserDefaults { store.defaults }

    init(
        speechNow: @escaping () -> Date = Date.init,
        speechCalendar: Calendar = .current,
        speechResetStorage: (() throws -> Void)? = nil,
        speechInitialRecords: [SpeechHygieneRecord]? = nil
    ) {
        let store = TestDefaults()
        self.store = store
        if let speechInitialRecords,
           let data = try? JSONEncoder().encode(speechInitialRecords) {
            store.defaults.set(data, forKey: "testSpeechHygiene")
        }
        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")
        settings.speechHygieneEnabled = true
        settings.hasCompletedOnboarding = true
        settings.historyLimit = 100
        self.settings = settings
        let historyStorage = HistoryTestStorage()
        self.historyStorage = historyStorage
        history = HistoryStore(
            defaults: store.defaults,
            storageKey: "testHistory",
            directory: historyStorage.directory,
            keyProvider: historyStorage.keyProvider,
            limit: 100,
            isEnabled: true
        )
        speechHygiene = SpeechHygieneStore(
            defaults: store.defaults,
            storageKey: "testSpeechHygiene",
            calendar: speechCalendar,
            now: speechNow,
            resetStorage: speechResetStorage
        )
    }

    func reloadHistory(limit: Int = 100, isEnabled: Bool = true) -> HistoryStore {
        HistoryStore(
            defaults: store.defaults,
            storageKey: "testHistory",
            directory: historyStorage.directory,
            keyProvider: historyStorage.keyProvider,
            limit: limit,
            isEnabled: isEnabled
        )
    }

    var environment: AppEnvironment {
        AppEnvironment(
            settings: settings,
            history: history,
            permissions: permissions,
            recorder: recorder,
            mlxLoader: mlxLoader,
            clipboard: clipboard,
            paste: paste,
            hotkey: hotkey,
            workspace: workspace,
            audioDevices: audioDevices,
            clock: clock,
            statusIndicator: statusIndicator,
            speechHygiene: speechHygiene,
            speechReportNotifier: speechReportNotifier,
            modelLibrary: modelLibraryBox.library,
            metalAvailability: metal,
            terminate: { [termination] in termination.call() }
        )
    }

    func environment(mlxLoader: any MLXModelLoading) -> AppEnvironment {
        AppEnvironment(
            settings: settings,
            history: history,
            permissions: permissions,
            recorder: recorder,
            mlxLoader: mlxLoader,
            clipboard: clipboard,
            paste: paste,
            hotkey: hotkey,
            workspace: workspace,
            audioDevices: audioDevices,
            clock: clock,
            statusIndicator: statusIndicator,
            speechHygiene: speechHygiene,
            speechReportNotifier: speechReportNotifier,
            modelLibrary: modelLibraryBox.library,
            metalAvailability: metal,
            terminate: { [termination] in termination.call() }
        )
    }

    func routePasteTarget(
        pid: pid_t = 42,
        active: Bool = true,
        terminated: Bool = false,
        hasAccessibilityElement: Bool = true
    ) {
        let application = WorkspaceApplication.target(
            pid: pid,
            active: active,
            terminated: terminated
        )
        workspace.frontmost = application
        workspace.applications[pid] = application
        promptForAccessibilityIfNeededForTests()
        if hasAccessibilityElement {
            paste.focusedElementValue = AXUIElementCreateApplication(pid)
            paste.focusedWindowValue = AXUIElementCreateApplication(pid)
        } else {
            paste.focusedElementValue = nil
            paste.focusedWindowValue = nil
        }
        paste.isFocusedValue = true
        paste.isFocusedForProcessValue = nil
        paste.isSecureFieldValue = false
    }

    private func promptForAccessibilityIfNeededForTests() {}
}

extension WorkspaceApplication {
    static func target(
        pid: pid_t = 42,
        active: Bool = true,
        terminated: Bool = false
    ) -> WorkspaceApplication {
        WorkspaceApplication(
            processIdentifier: pid,
            bundleIdentifier: "com.example.target",
            localizedName: "Target",
            isTerminated: terminated,
            isActive: active
        )
    }
}

extension AppState {
    var isCopied: Bool {
        if case .copied = self { return true }
        return false
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

/// Lets fire-and-forget `Task { @MainActor in ... }` work run before asserting.
@MainActor
func settle(_ turns: Int = 5) async {
    for _ in 0..<turns {
        await Task.yield()
    }
}
