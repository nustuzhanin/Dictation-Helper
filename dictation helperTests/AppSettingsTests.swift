//
//  AppSettingsTests.swift
//  dictation helperTests
//

import Carbon
import CoreGraphics
import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("App settings")
struct AppSettingsTests {
    @Test("The dictionary switch persists and a public launch ignores old reminder preferences")
    func dictionaryPreferences() {
        let store = IsolatedDefaults()
        let first = AppSettings(defaults: store.defaults)
        first.speechHygieneEnabled = true
        first.speechDailyReportEnabled = true
        let second = AppSettings(defaults: store.defaults, allowsDailyReports: false)
        #expect(second.speechHygieneEnabled)
        #expect(!second.speechDailyReportEnabled)
        second.speechHygieneEnabled = false
        #expect(!AppSettings(defaults: store.defaults).speechHygieneEnabled)
    }

    @Test("Fresh install uses documented defaults")
    func freshInstallDefaults() {
        let store = IsolatedDefaults()
        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.interfaceLanguage == .en)
        #expect(settings.localeIdentifier == "en-US")
        #expect(settings.hasCompletedOnboarding == false)
        #expect(settings.onboardingDemoEnabled == false)
        #expect(settings.recognitionEngine == .apple)
        #expect(!settings.speechHygieneEnabled)
        #expect(settings.autoPaste == true)
        #expect(settings.restoreClipboard == true)
        #expect(settings.recognitionSegmentSeconds == 5)
        #expect(settings.chipMaxWidth == 190)
        #expect(settings.overlayPosition == .topRight)
        #expect(settings.hotkey == .default)
        #expect(settings.audioInputDeviceUID.isEmpty)
    }

    @Test("Russian macOS defaults to Russian")
    func russianSystemLanguage() {
        let store = IsolatedDefaults()
        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "ru-RU")

        #expect(settings.interfaceLanguage == .ru)
        #expect(settings.localeIdentifier == "ru-RU")
        #expect(settings.texts.historyTitle == "История диктовок")
    }

    @Test("An explicit interface language wins over the system language")
    func storedLanguageWins() {
        let store = IsolatedDefaults()
        store.defaults.set("ru", forKey: "interfaceLanguage")

        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.interfaceLanguage == .ru)
        #expect(settings.localeIdentifier == "ru-RU")
    }

    @Test("Recognition language is stored independently")
    func localeIdentifierIsStored() {
        let store = IsolatedDefaults()
        store.defaults.set("en", forKey: "interfaceLanguage")
        store.defaults.set("ru-RU", forKey: "localeIdentifier")

        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.interfaceLanguage == .en)
        #expect(settings.localeIdentifier == "ru-RU")
    }

    @Test("The legacy nemotron engine migrates to GigaAM")
    func nemotronMigrates() {
        let store = IsolatedDefaults()
        store.defaults.set("nemotron", forKey: "recognitionEngine")

        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.recognitionEngine == .gigaAM)
        #expect(store.defaults.string(forKey: "recognitionEngine") == "gigaAM")
    }

    @Test("Unknown engine falls back to Apple")
    func unknownEngineFallsBack() {
        let store = IsolatedDefaults()
        store.defaults.set("something-else", forKey: "recognitionEngine")

        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.recognitionEngine == .apple)
    }

    @Test("Existing usage marks onboarding as completed")
    func existingUsageMigratesOnboarding() {
        let store = IsolatedDefaults()
        store.defaults.set(Hotkey.default.modifierFlags, forKey: "hotkeyModifierFlags")

        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.hasCompletedOnboarding == true)
    }

    @Test("An explicit onboarding value is not overwritten by migration")
    func explicitOnboardingValueWins() {
        let store = IsolatedDefaults()
        store.defaults.set(false, forKey: "hasCompletedOnboarding")
        store.defaults.set(Hotkey.default.modifierFlags, forKey: "hotkeyModifierFlags")

        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.hasCompletedOnboarding == false)
    }

    @Test("Segment length is clamped to the supported range")
    func segmentLengthIsClamped() {
        let tooShort = IsolatedDefaults()
        tooShort.defaults.set(1.0, forKey: "recognitionSegmentSeconds")
        #expect(AppSettings(defaults: tooShort.defaults, preferredLanguage: "en-US").recognitionSegmentSeconds == 4)

        let tooLong = IsolatedDefaults()
        tooLong.defaults.set(100.0, forKey: "recognitionSegmentSeconds")
        #expect(AppSettings(defaults: tooLong.defaults, preferredLanguage: "en-US").recognitionSegmentSeconds == 40)

        let valid = IsolatedDefaults()
        valid.defaults.set(12.0, forKey: "recognitionSegmentSeconds")
        #expect(AppSettings(defaults: valid.defaults, preferredLanguage: "en-US").recognitionSegmentSeconds == 12)
    }

    @Test("Chip width is clamped to the supported range")
    func chipWidthIsClamped() {
        let tooNarrow = IsolatedDefaults()
        tooNarrow.defaults.set(100.0, forKey: "chipMaxWidth")
        #expect(AppSettings(defaults: tooNarrow.defaults, preferredLanguage: "en-US").chipMaxWidth == 140)

        let tooWide = IsolatedDefaults()
        tooWide.defaults.set(500.0, forKey: "chipMaxWidth")
        #expect(AppSettings(defaults: tooWide.defaults, preferredLanguage: "en-US").chipMaxWidth == 380)

        let valid = IsolatedDefaults()
        valid.defaults.set(240.0, forKey: "chipMaxWidth")
        #expect(AppSettings(defaults: valid.defaults, preferredLanguage: "en-US").chipMaxWidth == 240)
    }

    @Test("The legacy hotkey is normalized and persisted")
    func legacyHotkeyIsNormalized() {
        let store = IsolatedDefaults()
        store.defaults.set(CGEventFlags.maskAlternate.rawValue, forKey: "hotkeyModifierFlags")
        store.defaults.set(Int(Hotkey.default.keyCode), forKey: "hotkeyKeyCode")

        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(settings.hotkey == .default)
        #expect(store.defaults.object(forKey: "hotkeyModifierFlags") as? NSNumber != nil)
    }

    @Test("Changes persist to the injected store")
    func changesPersist() {
        let store = IsolatedDefaults()
        let settings = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        settings.interfaceLanguage = .ru
        settings.autoPaste = false
        settings.restoreClipboard = false
        settings.recognitionSegmentSeconds = 12
        settings.chipMaxWidth = 240
        settings.overlayPosition = .bottomLeft
        settings.recognitionEngine = .gigaAM
        settings.hotkey = Hotkey(modifierFlags: UInt64(cmdKey | optionKey), keyCode: 40)

        let reloaded = AppSettings(defaults: store.defaults, preferredLanguage: "en-US")

        #expect(reloaded.interfaceLanguage == .ru)
        #expect(reloaded.autoPaste == false)
        #expect(reloaded.restoreClipboard == false)
        #expect(reloaded.recognitionSegmentSeconds == 12)
        #expect(reloaded.chipMaxWidth == 240)
        #expect(reloaded.overlayPosition == .bottomLeft)
        #expect(reloaded.recognitionEngine == .gigaAM)
        #expect(reloaded.hotkey.keyCode == 40)
        #expect(reloaded.hotkey.carbonModifierFlags & UInt32(cmdKey) != 0)
        #expect(reloaded.hotkey.carbonModifierFlags & UInt32(optionKey) != 0)
    }
}

/// A throwaway UserDefaults suite so tests never touch the developer's
/// application preferences.
private final class IsolatedDefaults {
    let defaults: UserDefaults
    private let suiteName: String

    init() {
        suiteName = "DictationHelperTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }
}
