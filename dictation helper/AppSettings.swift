//
//  AppSettings.swift
//  dictation helper
//

import Foundation
import Combine

/// Screen corner where the compact dictation overlay is anchored once at
/// session start. Top-right is the historical position of the old chip.
enum OverlayPosition: String, CaseIterable, Identifiable, Sendable {
    case topRight
    case topLeft
    case bottomRight
    case bottomLeft

    var id: String { rawValue }
}

enum RecognitionEngine: String, CaseIterable, Sendable {
    case apple
    case gigaAM
}

@MainActor
final class AppSettings: ObservableObject {
    @Published var interfaceLanguage: InterfaceLanguage {
        didSet {
            defaults.set(interfaceLanguage.rawValue, forKey: Keys.interfaceLanguage)
        }
    }

    @Published var localeIdentifier: String {
        didSet {
            defaults.set(localeIdentifier, forKey: Keys.localeIdentifier)
        }
    }

    /// Set after the user finishes or skips the first-run walkthrough. Existing
    /// installations are migrated as completed so an update does not reopen it.
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding)
        }
    }

    /// Developer-only switch. It is honored in Debug builds and never exposes
    /// the walkthrough on every launch in a release build.
    @Published var onboardingDemoEnabled: Bool {
        didSet {
            defaults.set(onboardingDemoEnabled, forKey: Keys.onboardingDemoEnabled)
        }
    }

    /// The selected recognition model. `MLXModelCatalog.appleID` means the
    /// system recognizer; any other value is a curated or downloaded MLX model.
    @Published var selectedModelID: String {
        didSet {
            defaults.set(selectedModelID, forKey: Keys.selectedModelID)
            defaults.set(recognitionEngine.rawValue, forKey: Keys.recognitionEngine)
        }
    }

    /// Legacy two-state view of the selected model. The app now supports an
    /// arbitrary MLX model, so any non-Apple selection maps to `.gigaAM`.
    var recognitionEngine: RecognitionEngine {
        get { selectedModelID == MLXModelCatalog.appleID ? .apple : .gigaAM }
        set { selectedModelID = newValue == .apple ? MLXModelCatalog.appleID : MLXModelCatalog.gigaAMID }
    }

    var texts: Texts {
        Texts(language: interfaceLanguage)
    }

    @Published var autoPaste: Bool {
        didSet {
            defaults.set(autoPaste, forKey: Keys.autoPaste)
        }
    }

    @Published var restoreClipboard: Bool {
        didSet {
            defaults.set(restoreClipboard, forKey: Keys.restoreClipboard)
        }
    }

    @Published var recognitionSegmentSeconds: Double {
        didSet {
            defaults.set(recognitionSegmentSeconds, forKey: Keys.recognitionSegmentSeconds)
        }
    }

    /// Maximum width of the listening chip in points. Longer text is truncated
    /// from the head so the newest words stay visible.
    @Published var chipMaxWidth: Double {
        didSet {
            defaults.set(chipMaxWidth, forKey: Keys.chipMaxWidth)
        }
    }

    /// Local filler-word statistics. Enabled by default; only aggregates are
    /// stored, never the dictated text.
    /// Screen corner for the dictation overlay; chosen by the user in Settings.
    @Published var overlayPosition: OverlayPosition {
        didSet {
            defaults.set(overlayPosition.rawValue, forKey: Keys.overlayPosition)
        }
    }

    @Published var speechHygieneEnabled: Bool {
        didSet {
            defaults.set(speechHygieneEnabled, forKey: Keys.speechHygieneEnabled)
        }
    }

    /// Daily goal: filler words per 100 words. 3.0 is the calm default.
    @Published var speechGoalRate: Double {
        didSet {
            defaults.set(speechGoalRate, forKey: Keys.speechGoalRate)
        }
    }

    /// Optional once-a-day system notification.
    @Published var speechDailyReportEnabled: Bool {
        didSet {
            defaults.set(speechDailyReportEnabled, forKey: Keys.speechDailyReportEnabled)
        }
    }

    @Published var speechDailyReportHour: Int {
        didSet {
            defaults.set(speechDailyReportHour, forKey: Keys.speechDailyReportHour)
        }
    }

    @Published var speechDailyReportMinute: Int {
        didSet {
            defaults.set(speechDailyReportMinute, forKey: Keys.speechDailyReportMinute)
        }
    }

    /// Maximum number of dictations kept on disk: 10, 30 or 100.
    @Published var historyLimit: Int {
        didSet {
            defaults.set(historyLimit, forKey: Keys.historyLimit)
        }
    }

    /// When off, new dictations are not written to history; existing entries
    /// stay until an explicit clear.
    @Published var historyEnabled: Bool {
        didSet {
            defaults.set(historyEnabled, forKey: Keys.historyEnabled)
        }
    }

    @Published var hotkeyModifierFlags: UInt64 {
        didSet {
            defaults.set(hotkeyModifierFlags, forKey: Keys.hotkeyModifierFlags)
        }
    }

    @Published var hotkeyKeyCode: UInt16 {
        didSet {
            defaults.set(hotkeyKeyCode, forKey: Keys.hotkeyKeyCode)
        }
    }

    @Published var audioInputDeviceUID: String {
        didSet {
            defaults.set(audioInputDeviceUID, forKey: Keys.audioInputDeviceUID)
        }
    }

    private let defaults: UserDefaults

    var hotkey: Hotkey {
        get { Hotkey(modifierFlags: hotkeyModifierFlags, keyCode: hotkeyKeyCode) }
        set {
            hotkeyModifierFlags = newValue.modifierFlags
            hotkeyKeyCode = newValue.keyCode
        }
    }

    init(
        defaults: UserDefaults = .standard,
        preferredLanguage: String? = Locale.preferredLanguages.first,
        allowsDailyReports: Bool = true
    ) {
        self.defaults = defaults

        // First launch follows the macOS language: Russian uses Russian, and
        // anything else defaults to English. The recognition language follows
        // the effective interface language, so an existing install that chose
        // Russian keeps `ru-RU` even when macOS is set to another language.
        let systemLanguage = InterfaceLanguage.matchingSystemLanguage(preferredLanguage)
        let interfaceLanguage = InterfaceLanguage(
            rawValue: defaults.string(forKey: Keys.interfaceLanguage) ?? ""
        ) ?? systemLanguage

        self.interfaceLanguage = interfaceLanguage

        localeIdentifier = defaults.string(forKey: Keys.localeIdentifier)
            ?? (interfaceLanguage == .ru ? "ru-RU" : "en-US")

        let hasExistingUsage = defaults.object(forKey: Keys.hotkeyModifierFlags) != nil
            || defaults.object(forKey: Keys.recognitionEngine) != nil
            || defaults.object(forKey: Keys.selectedModelID) != nil
            || defaults.data(forKey: "dictationHistory") != nil
        if let storedOnboarding = defaults.object(forKey: Keys.hasCompletedOnboarding) as? Bool {
            hasCompletedOnboarding = storedOnboarding
        } else {
            hasCompletedOnboarding = hasExistingUsage
            defaults.set(hasExistingUsage, forKey: Keys.hasCompletedOnboarding)
        }

        onboardingDemoEnabled = defaults.bool(forKey: Keys.onboardingDemoEnabled)

        let resolvedModelID: String
        if let storedModel = defaults.string(forKey: Keys.selectedModelID), !storedModel.isEmpty {
            resolvedModelID = storedModel
        } else {
            // Migrate the two-state engine setting from earlier versions.
            switch defaults.string(forKey: Keys.recognitionEngine) {
            case "gigaAM", "nemotron":
                resolvedModelID = MLXModelCatalog.gigaAMID
            default:
                resolvedModelID = MLXModelCatalog.appleID
            }
            defaults.set(resolvedModelID, forKey: Keys.selectedModelID)
        }
        selectedModelID = resolvedModelID
        defaults.set(
            resolvedModelID == MLXModelCatalog.appleID
                ? RecognitionEngine.apple.rawValue
                : RecognitionEngine.gigaAM.rawValue,
            forKey: Keys.recognitionEngine
        )

        if defaults.object(forKey: Keys.autoPaste) == nil {
            autoPaste = true
        } else {
            autoPaste = defaults.bool(forKey: Keys.autoPaste)
        }

        if defaults.object(forKey: Keys.restoreClipboard) == nil {
            restoreClipboard = true
        } else {
            restoreClipboard = defaults.bool(forKey: Keys.restoreClipboard)
        }

        if defaults.object(forKey: Keys.recognitionSegmentSeconds) == nil {
            recognitionSegmentSeconds = 5.0
        } else {
            recognitionSegmentSeconds = min(
                max(defaults.double(forKey: Keys.recognitionSegmentSeconds), 4.0),
                40.0
            )
        }

        if defaults.object(forKey: Keys.chipMaxWidth) == nil {
            chipMaxWidth = 190.0
        } else {
            chipMaxWidth = min(
                max(defaults.double(forKey: Keys.chipMaxWidth), 140.0),
                380.0
            )
        }

        if let rawOverlay = defaults.string(forKey: Keys.overlayPosition),
           let storedOverlay = OverlayPosition(rawValue: rawOverlay) {
            overlayPosition = storedOverlay
        } else {
            overlayPosition = .topRight
        }

        if defaults.object(forKey: Keys.speechHygieneEnabled) == nil {
            speechHygieneEnabled = false
        } else {
            speechHygieneEnabled = defaults.bool(forKey: Keys.speechHygieneEnabled)
        }

        if defaults.object(forKey: Keys.speechGoalRate) == nil {
            speechGoalRate = 3.0
        } else {
            speechGoalRate = min(max(defaults.double(forKey: Keys.speechGoalRate), 0), 50)
        }

        if !allowsDailyReports || defaults.object(forKey: Keys.speechDailyReportEnabled) == nil {
            speechDailyReportEnabled = false
        } else {
            speechDailyReportEnabled = defaults.bool(forKey: Keys.speechDailyReportEnabled)
        }

        if defaults.object(forKey: Keys.speechDailyReportHour) == nil {
            speechDailyReportHour = 20
        } else {
            speechDailyReportHour = min(max(defaults.integer(forKey: Keys.speechDailyReportHour), 0), 23)
        }

        if defaults.object(forKey: Keys.speechDailyReportMinute) == nil {
            speechDailyReportMinute = 0
        } else {
            speechDailyReportMinute = min(max(defaults.integer(forKey: Keys.speechDailyReportMinute), 0), 59)
        }

        let storedHotkey = Hotkey.normalized(
            modifierFlags: Self.storedUInt64(forKey: Keys.hotkeyModifierFlags, in: defaults) ?? Hotkey.default.modifierFlags,
            keyCode: UInt16(Self.storedUInt64(forKey: Keys.hotkeyKeyCode, in: defaults) ?? UInt64(Hotkey.default.keyCode))
        )
        hotkeyModifierFlags = storedHotkey.modifierFlags
        hotkeyKeyCode = storedHotkey.keyCode
        defaults.set(storedHotkey.modifierFlags, forKey: Keys.hotkeyModifierFlags)
        defaults.set(storedHotkey.keyCode, forKey: Keys.hotkeyKeyCode)

        audioInputDeviceUID = defaults.string(forKey: Keys.audioInputDeviceUID) ?? ""

        let storedHistoryLimit = (defaults.object(forKey: Keys.historyLimit) as? NSNumber)?.intValue
        let resolvedHistoryLimit: Int
        if let storedHistoryLimit, [10, 30, 100].contains(storedHistoryLimit) {
            resolvedHistoryLimit = storedHistoryLimit
        } else {
            resolvedHistoryLimit = hasExistingUsage ? 100 : 10
            defaults.set(resolvedHistoryLimit, forKey: Keys.historyLimit)
        }
        historyLimit = resolvedHistoryLimit

        if defaults.object(forKey: Keys.historyEnabled) == nil {
            historyEnabled = true
        } else {
            historyEnabled = defaults.bool(forKey: Keys.historyEnabled)
        }
    }

    private static func storedUInt64(forKey key: String, in defaults: UserDefaults) -> UInt64? {
        (defaults.object(forKey: key) as? NSNumber)?.uint64Value
    }

    private enum Keys {
        static let interfaceLanguage = "interfaceLanguage"
        static let localeIdentifier = "localeIdentifier"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let onboardingDemoEnabled = "onboardingDemoEnabled"
        static let recognitionEngine = "recognitionEngine"
        static let selectedModelID = "selectedModelID"
        static let autoPaste = "autoPaste"
        static let restoreClipboard = "restoreClipboard"
        static let recognitionSegmentSeconds = "recognitionSegmentSeconds"
        static let chipMaxWidth = "chipMaxWidth"
        static let overlayPosition = "overlayPosition"
        static let speechHygieneEnabled = "speechHygieneEnabled"
        static let speechGoalRate = "speechGoalRate"
        static let speechDailyReportEnabled = "speechDailyReportEnabled"
        static let speechDailyReportHour = "speechDailyReportHour"
        static let speechDailyReportMinute = "speechDailyReportMinute"
        static let hotkeyModifierFlags = "hotkeyModifierFlags"
        static let hotkeyKeyCode = "hotkeyKeyCode"
        static let audioInputDeviceUID = "audioInputDeviceUID"
        static let historyLimit = "historyLimit"
        static let historyEnabled = "historyEnabled"
    }
}
