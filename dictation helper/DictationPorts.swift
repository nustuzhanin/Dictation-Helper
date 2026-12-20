//
//  DictationPorts.swift
//  dictation helper
//
//  Seams around the system frameworks that DictationModel talks to. The live
//  implementations wrap AppKit/Carbon/CoreAudio; tests inject fakes so the
//  dictation scenarios run without TCC prompts, a microphone, or real time.
//

import AppKit
import ApplicationServices
import Carbon
import Foundation
import UserNotifications

// MARK: - Permissions

@MainActor
protocol PermissionsProviding: AnyObject {
    var isAccessibilityTrusted: Bool { get }
    var isMicrophoneAuthorized: Bool { get }
    var shouldRequestMicrophone: Bool { get }
    var isSpeechRecognitionAuthorized: Bool { get }
    var shouldRequestSpeechRecognition: Bool { get }

    func requestMicrophone() async throws
    func requestSpeechRecognition() async throws
    @discardableResult func requestAccessibilityPrompt() -> Bool
    func openAccessibilitySettings()
    func openMicrophoneSettings()
    func openSpeechSettings()
}

// MARK: - Recording

@MainActor
protocol RecordingSession: AnyObject {
    var silenceDuration: TimeInterval { get }

    func prewarm(localeIdentifier: String, audioInputDevice: AudioInputDevice?)
    func start(
        localeIdentifier: String,
        audioInputDevice: AudioInputDevice?,
        mlxModel: (any MLXSpeechModel)?,
        mlxStreaming: Bool,
        onPartialTranscript: @escaping (String) -> Void,
        onRecognitionFailure: @escaping (Error) -> Void
    ) throws
    func rotate() async throws -> String
    func stop() async throws -> String
    func cancel()
}

// MARK: - MLX model loading

/// Loads a third-party recognition model. The live implementation downloads
/// and initializes the model; tests inject a fake so progress, failures, and
/// availability can be exercised without a network or a real model.
nonisolated protocol MLXModelLoading: Sendable {
    func load(
        configuration: MLXModelConfiguration,
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> any MLXSpeechModel
}

nonisolated struct LiveMLXModelLoader: MLXModelLoading {
    func load(
        configuration: MLXModelConfiguration,
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> any MLXSpeechModel {
        try await configuration.load(onProgress: onProgress)
    }
}

// MARK: - Clipboard

/// A full representation-preserving copy of the pasteboard. A snapshot with an
/// empty `items` array represents a genuinely empty pasteboard; `nil` from
/// `snapshotCurrent()` means the pasteboard cannot be restored safely (for
/// example concealed content, an oversized item, or a concurrent change).
nonisolated struct ClipboardSnapshotItem: Equatable, Sendable {
    let representations: [String: Data]
}

nonisolated struct ClipboardSnapshot: Equatable, Sendable {
    let items: [ClipboardSnapshotItem]
}

nonisolated enum ClipboardWriteResult: Equatable, Sendable {
    case written(changeCount: Int)
    case failedAfterClear(changeCount: Int)
    case unchanged
}

@MainActor
protocol Clipboard: AnyObject {
    var changeCount: Int { get }
    /// Captures every item and representation, or returns nil when a complete
    /// lossless snapshot is not possible.
    func snapshotCurrent() -> ClipboardSnapshot?
    /// A failed write can only be rolled back using our own clear token.
    @discardableResult
    func writeTransient(_ text: String, ifChangeCountMatches expected: Int) -> ClipboardWriteResult
    /// Explicit user-requested copy; clipboard managers may keep it.
    @discardableResult
    func writeUserText(_ text: String) -> Bool
    /// Restores a captured snapshot only if the pasteboard still belongs to
    /// this app (change count matches). An empty snapshot clears the board.
    @discardableResult
    func restore(_ snapshot: ClipboardSnapshot, ifChangeCountMatches expected: Int) -> Bool
}

// MARK: - Paste targeting

enum PasteDelivery: Equatable {
    /// The target changed or could not be verified; no Cmd+V was posted.
    case notSent
    /// The paste command was posted, but the system gave no confirmation.
    case unconfirmed
    /// The target field reported a value change after the paste command.
    case confirmed
}

@MainActor
protocol PasteTargeting: AnyObject {
    var isAccessibilityTrusted: Bool { get }
    func safeChatGPTWindow(for pid: pid_t) -> CGWindowID?
    func enableElectronAccessibility(for pid: pid_t)
    func focusedElement(for pid: pid_t) -> AXUIElement?
    func focusedWindow(for pid: pid_t) -> AXUIElement?
    /// Validates that the element belongs to the expected process and is the
    /// current focused element.
    func isFocused(_ element: AXUIElement, processIdentifier: pid_t) -> Bool
    /// True for secure text fields whose contents must never be targeted.
    func isSecureField(_ element: AXUIElement) -> Bool
    /// Posts Cmd+V only to the exact target process; never to the global HID tap.
    func paste(to processIdentifier: pid_t)
    /// Cancels any in-flight confirmation attempt, resuming it as not sent and
    /// removing the accessibility observer.
    func cancelPendingPaste()

    /// Posts the paste command and waits briefly for an accessibility value
    /// change on the focused element. Never reads the field's contents.
    func pasteAndConfirm(
        to processIdentifier: pid_t,
        focusedElement: AXUIElement?,
        timeoutMilliseconds: Int,
        canSend: () -> Bool
    ) async -> PasteDelivery
}

extension PasteTargeting {
    func isSecureField(_ element: AXUIElement) -> Bool { false }
    func cancelPendingPaste() {}

    func pasteAndConfirm(
        to processIdentifier: pid_t,
        focusedElement: AXUIElement?,
        timeoutMilliseconds: Int,
        canSend: () -> Bool
    ) async -> PasteDelivery {
        guard let focusedElement, !isSecureField(focusedElement), canSend() else { return .notSent }
        paste(to: processIdentifier)
        return .unconfirmed
    }
}

// MARK: - Hotkey

@MainActor
protocol HotkeyRegistering: AnyObject {
    var isRegistered: Bool { get }
    var registrationError: OSStatus? { get }
    var onActiveChanged: ((Bool) -> Void)? { get set }

    func register()
    func unregister()
    /// Atomically replaces the registered shortcut. Returns false and keeps the
    /// previous registration when the new combination cannot be registered.
    @discardableResult
    func replaceHotkey(with hotkey: Hotkey) -> Bool
    func reconfigure(hotkey: Hotkey)
}

// MARK: - Workspace

/// Snapshot of an application as the paste targeting code needs it. Taking a
/// snapshot keeps `NSRunningApplication` out of the model and the tests.
struct WorkspaceApplication: Equatable {
    let processIdentifier: pid_t
    let bundleIdentifier: String?
    let localizedName: String?
    let isTerminated: Bool
    let isActive: Bool
}

@MainActor
protocol WorkspaceProviding {
    var frontmostApplication: WorkspaceApplication? { get }
    func application(processIdentifier: pid_t) -> WorkspaceApplication?
}

@MainActor
struct SystemWorkspace: WorkspaceProviding {
    var frontmostApplication: WorkspaceApplication? {
        NSWorkspace.shared.frontmostApplication.map(WorkspaceApplication.init)
    }

    func application(processIdentifier: pid_t) -> WorkspaceApplication? {
        NSRunningApplication(processIdentifier: processIdentifier).map(WorkspaceApplication.init)
    }
}

extension WorkspaceApplication {
    @MainActor
    init(_ application: NSRunningApplication) {
        self.init(
            processIdentifier: application.processIdentifier,
            bundleIdentifier: application.bundleIdentifier,
            localizedName: application.localizedName,
            isTerminated: application.isTerminated,
            isActive: application.isActive
        )
    }
}

// MARK: - Audio devices

@MainActor
protocol AudioInputDeviceProviding: AnyObject {
    func inputDevices() -> [AudioInputDevice]
    func defaultBuiltInDevice(from devices: [AudioInputDevice]) -> AudioInputDevice?
    func resolveDevice(selectedUID: String, devices: [AudioInputDevice]) throws -> AudioInputDevice?
}

// MARK: - Time

/// The only wait that the model performs in a user-visible flow is the short
/// pause before the clipboard is restored. Injecting it lets tests skip the
/// pause and interleave the "user copied something" scenario.
@MainActor
protocol Clock: AnyObject {
    func sleep(milliseconds: Int) async
}

@MainActor
final class SystemClock: Clock {
    func sleep(milliseconds: Int) async {
        // Detached so callers cannot cancel the restore wait and leave the
        // user's clipboard replaced by the dictation text.
        let sleeper = Task.detached {
            try? await Task.sleep(for: .milliseconds(milliseconds))
        }
        await sleeper.value
    }
}

// MARK: - Dictation overlay

@MainActor
protocol DictationOverlayPresenting: AnyObject {
    func update(state: AppState, language: InterfaceLanguage)
    func setPosition(_ position: OverlayPosition)
    func sessionStarted(_ id: UUID)
    func textUpdated(
        _ id: UUID,
        revision: Int,
        text: String,
        highlights: [TextHighlightRange]
    )
    func beganProcessing(_ id: UUID)
    func inserted(_ id: UUID)
    func finishedNeutral(_ id: UUID)
    func cancelled(_ id: UUID)
    func failed(_ id: UUID)
    func flashFillerAlert(segmentID: Int)
}

extension DictationOverlayPresenting {
    func setPosition(_ position: OverlayPosition) {}
    func textUpdated(_ id: UUID, revision: Int, text: String) {
        textUpdated(id, revision: revision, text: text, highlights: [])
    }
    func flashFillerAlert(segmentID: Int) {}
}

// MARK: - Speech report notifications

nonisolated enum SpeechReportAuthorization: Equatable, Sendable {
    case notDetermined
    case denied
    case authorized
}

@MainActor
protocol SpeechReportNotifying: AnyObject {
    func authorizationStatus() async -> SpeechReportAuthorization
    func requestAuthorization() async -> SpeechReportAuthorization
    func scheduleDailyReport(hour: Int, minute: Int, title: String, body: String) async throws
    func cancelDailyReport()
    func openNotificationSettings()
}

/// Thin seam over UNUserNotificationCenter so the fixed identifier and
/// replacement behavior can be verified without touching the user's real
/// notification center.
protocol SpeechNotificationCenterClient: AnyObject {
    func notificationAuthorizationStatus() async -> SpeechReportAuthorization
    func requestNotificationAuthorization() async -> SpeechReportAuthorization
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func openNotificationSettings()
}

final class LiveSpeechNotificationCenterClient: SpeechNotificationCenterClient {
    private let center = UNUserNotificationCenter.current()

    func notificationAuthorizationStatus() async -> SpeechReportAuthorization {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .authorized, .provisional, .ephemeral:
            return .authorized
        @unknown default:
            return .denied
        }
    }

    func requestNotificationAuthorization() async -> SpeechReportAuthorization {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        return granted ? .authorized : .denied
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}

@MainActor
final class SystemSpeechReportNotifier: SpeechReportNotifying {
    static let dailyReportIdentifier = "speech-hygiene-daily-report"

    private let client: any SpeechNotificationCenterClient

    init() {
        self.client = LiveSpeechNotificationCenterClient()
    }

    init(client: any SpeechNotificationCenterClient) {
        self.client = client
    }

    func authorizationStatus() async -> SpeechReportAuthorization {
        await client.notificationAuthorizationStatus()
    }

    func requestAuthorization() async -> SpeechReportAuthorization {
        await client.requestNotificationAuthorization()
    }

    func scheduleDailyReport(hour: Int, minute: Int, title: String, body: String) async throws {
        // Replace the single repeating request in place.
        client.removePendingNotificationRequests(withIdentifiers: [Self.dailyReportIdentifier])

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        var components = DateComponents()
        components.hour = min(max(hour, 0), 23)
        components.minute = min(max(minute, 0), 59)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(
            identifier: Self.dailyReportIdentifier,
            content: content,
            trigger: trigger
        )
        try await client.add(request)
    }

    func cancelDailyReport() {
        client.removePendingNotificationRequests(withIdentifiers: [Self.dailyReportIdentifier])
    }

    func openNotificationSettings() {
        client.openNotificationSettings()
    }
}
