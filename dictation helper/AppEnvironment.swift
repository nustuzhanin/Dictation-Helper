//
//  AppEnvironment.swift
//  dictation helper
//
//  One composition root for the system-facing collaborators. Production uses
//  `.live()`; tests build the same shape with fakes.
//

import Foundation

@MainActor
struct AppEnvironment {
    var settings: AppSettings
    var history: HistoryStore
    var permissions: any PermissionsProviding
    var recorder: any RecordingSession
    var mlxLoader: any MLXModelLoading
    var clipboard: any Clipboard
    var paste: any PasteTargeting
    var hotkey: any HotkeyRegistering
    var workspace: any WorkspaceProviding
    var audioDevices: any AudioInputDeviceProviding
    var clock: any Clock
    var statusIndicator: any DictationOverlayPresenting
    var speechHygiene: SpeechHygieneStore
    var speechReportNotifier: any SpeechReportNotifying
    /// Optional model-library override for deterministic tests.
    var modelLibrary: MLXModelLibrary? = nil
    /// Metal availability port checked before MLX/Memory initialization.
    var metalAvailability: any MetalAvailabilityProviding = SystemMetalAvailability()
    /// Replaces NSApp.terminate(nil) in tests so quitting can be counted.
    var terminate: (() -> Void)? = nil

    static func live(
        defaults: UserDefaults = .standard,
        historyStore: HistoryStore? = nil
    ) -> AppEnvironment {
        let settings = AppSettings(defaults: defaults, allowsDailyReports: false)
        let levelMeter = AudioLevelMeter()

        return AppEnvironment(
            settings: settings,
            history: historyStore ?? HistoryStore(
                defaults: defaults,
                limit: settings.historyLimit,
                isEnabled: settings.historyEnabled
            ),
            permissions: PermissionsManager(),
            recorder: RecordingController(levelMeter: levelMeter),
            mlxLoader: LiveMLXModelLoader(),
            clipboard: ClipboardManager(),
            paste: PasteController(),
            hotkey: HotkeyManager(hotkey: settings.hotkey),
            workspace: SystemWorkspace(),
            audioDevices: AudioInputDeviceManager(),
            clock: SystemClock(),
            statusIndicator: DictationOverlayController(levelReader: levelMeter),
            speechHygiene: SpeechHygieneStore(defaults: defaults),
            speechReportNotifier: SystemSpeechReportNotifier()
        )
    }
}
