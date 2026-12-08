//
//  AppSettings.swift
//  dictation helper
//

import Foundation
import Combine

@MainActor
final class AppSettings: ObservableObject {
    @Published var interfaceLanguage: InterfaceLanguage {
        didSet {
            UserDefaults.standard.set(interfaceLanguage.rawValue, forKey: Keys.interfaceLanguage)
        }
    }

    @Published var localeIdentifier: String {
        didSet {
            UserDefaults.standard.set(localeIdentifier, forKey: Keys.localeIdentifier)
        }
    }

    /// Set after the user finishes or skips the first-run walkthrough. Existing
    /// installations are migrated as completed so an update does not reopen it.
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            UserDefaults.standard.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding)
        }
    }

    /// Developer-only switch. It is honored in Debug builds and never exposes
    /// the walkthrough on every launch in a release build.
    @Published var onboardingDemoEnabled: Bool {
        didSet {
            UserDefaults.standard.set(onboardingDemoEnabled, forKey: Keys.onboardingDemoEnabled)
        }
    }

    @Published var recognitionEngine: RecognitionEngine {
        didSet {
            UserDefaults.standard.set(recognitionEngine.rawValue, forKey: Keys.recognitionEngine)
        }
    }

    var texts: Texts {
        Texts(language: interfaceLanguage)
    }

    @Published var autoPaste: Bool {
        didSet {
            UserDefaults.standard.set(autoPaste, forKey: Keys.autoPaste)
        }
    }

    @Published var restoreClipboard: Bool {
        didSet {
            UserDefaults.standard.set(restoreClipboard, forKey: Keys.restoreClipboard)
        }
    }

    @Published var recognitionSegmentSeconds: Double {
        didSet {
            UserDefaults.standard.set(recognitionSegmentSeconds, forKey: Keys.recognitionSegmentSeconds)
        }
    }

    /// Maximum width of the listening chip in points. Longer text is truncated
    /// from the head so the newest words stay visible.
    @Published var chipMaxWidth: Double {
        didSet {
            UserDefaults.standard.set(chipMaxWidth, forKey: Keys.chipMaxWidth)
        }
    }

    @Published var hotkeyModifierFlags: UInt64 {
        didSet {
            UserDefaults.standard.set(hotkeyModifierFlags, forKey: Keys.hotkeyModifierFlags)
        }
    }

    @Published var hotkeyKeyCode: UInt16 {
        didSet {
            UserDefaults.standard.set(hotkeyKeyCode, forKey: Keys.hotkeyKeyCode)
        }
    }

    @Published var audioInputDeviceUID: String {
        didSet {
            UserDefaults.standard.set(audioInputDeviceUID, forKey: Keys.audioInputDeviceUID)
        }
    }

    var hotkey: Hotkey {
        get { Hotkey(modifierFlags: hotkeyModifierFlags, keyCode: hotkeyKeyCode) }
        set {
            hotkeyModifierFlags = newValue.modifierFlags
            hotkeyKeyCode = newValue.keyCode
        }
    }

    init() {
        // First launch follows the macOS language: Russian uses Russian, and
        // anything else defaults to English. The recognition language follows
        // the effective interface language, so an existing install that chose
        // Russian keeps `ru-RU` even when macOS is set to another language.
        let systemLanguage = InterfaceLanguage.matchingSystemLanguage(Locale.preferredLanguages.first)
        let interfaceLanguage = InterfaceLanguage(
            rawValue: UserDefaults.standard.string(forKey: Keys.interfaceLanguage) ?? ""
        ) ?? systemLanguage

        self.interfaceLanguage = interfaceLanguage

        localeIdentifier = UserDefaults.standard.string(forKey: Keys.localeIdentifier)
            ?? (interfaceLanguage == .ru ? "ru-RU" : "en-US")

        if let storedOnboarding = UserDefaults.standard.object(forKey: Keys.hasCompletedOnboarding) as? Bool {
            hasCompletedOnboarding = storedOnboarding
        } else {
            let hasExistingUsage = UserDefaults.standard.object(forKey: Keys.hotkeyModifierFlags) != nil
                || UserDefaults.standard.object(forKey: Keys.recognitionEngine) != nil
                || UserDefaults.standard.data(forKey: "dictationHistory") != nil
            hasCompletedOnboarding = hasExistingUsage
            UserDefaults.standard.set(hasExistingUsage, forKey: Keys.hasCompletedOnboarding)
        }

        onboardingDemoEnabled = UserDefaults.standard.bool(forKey: Keys.onboardingDemoEnabled)

        let savedEngine = UserDefaults.standard.string(forKey: Keys.recognitionEngine)
        if savedEngine == "nemotron" {
            recognitionEngine = .gigaAM
            UserDefaults.standard.set(RecognitionEngine.gigaAM.rawValue, forKey: Keys.recognitionEngine)
        } else {
            recognitionEngine = RecognitionEngine(rawValue: savedEngine ?? "") ?? .apple
        }

        if UserDefaults.standard.object(forKey: Keys.autoPaste) == nil {
            autoPaste = true
        } else {
            autoPaste = UserDefaults.standard.bool(forKey: Keys.autoPaste)
        }

        if UserDefaults.standard.object(forKey: Keys.restoreClipboard) == nil {
            restoreClipboard = true
        } else {
            restoreClipboard = UserDefaults.standard.bool(forKey: Keys.restoreClipboard)
        }

        if UserDefaults.standard.object(forKey: Keys.recognitionSegmentSeconds) == nil {
            recognitionSegmentSeconds = 5.0
        } else {
            recognitionSegmentSeconds = min(
                max(UserDefaults.standard.double(forKey: Keys.recognitionSegmentSeconds), 4.0),
                40.0
            )
        }

        if UserDefaults.standard.object(forKey: Keys.chipMaxWidth) == nil {
            chipMaxWidth = 190.0
        } else {
            chipMaxWidth = min(
                max(UserDefaults.standard.double(forKey: Keys.chipMaxWidth), 140.0),
                380.0
            )
        }

        let storedHotkey = Hotkey.normalized(
            modifierFlags: Self.storedUInt64(forKey: Keys.hotkeyModifierFlags) ?? Hotkey.default.modifierFlags,
            keyCode: UInt16(Self.storedUInt64(forKey: Keys.hotkeyKeyCode) ?? UInt64(Hotkey.default.keyCode))
        )
        hotkeyModifierFlags = storedHotkey.modifierFlags
        hotkeyKeyCode = storedHotkey.keyCode
        UserDefaults.standard.set(storedHotkey.modifierFlags, forKey: Keys.hotkeyModifierFlags)
        UserDefaults.standard.set(storedHotkey.keyCode, forKey: Keys.hotkeyKeyCode)

        audioInputDeviceUID = UserDefaults.standard.string(forKey: Keys.audioInputDeviceUID) ?? ""
    }

    private static func storedUInt64(forKey key: String) -> UInt64? {
        (UserDefaults.standard.object(forKey: key) as? NSNumber)?.uint64Value
    }

    private enum Keys {
        static let interfaceLanguage = "interfaceLanguage"
        static let localeIdentifier = "localeIdentifier"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let onboardingDemoEnabled = "onboardingDemoEnabled"
        static let recognitionEngine = "recognitionEngine"
        static let autoPaste = "autoPaste"
        static let restoreClipboard = "restoreClipboard"
        static let recognitionSegmentSeconds = "recognitionSegmentSeconds"
        static let chipMaxWidth = "chipMaxWidth"
        static let hotkeyModifierFlags = "hotkeyModifierFlags"
        static let hotkeyKeyCode = "hotkeyKeyCode"
        static let audioInputDeviceUID = "audioInputDeviceUID"
    }
}
