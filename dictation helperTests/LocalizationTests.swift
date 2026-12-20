//
//  LocalizationTests.swift
//  dictation helperTests
//

import Testing
@testable import Dictation_Helper

@Suite("Localization")
struct LocalizationTests {
    @Test("System language maps Russian to Russian and everything else to English")
    func systemLanguageMapping() {
        #expect(InterfaceLanguage.matchingSystemLanguage("ru-RU") == .ru)
        #expect(InterfaceLanguage.matchingSystemLanguage("ru") == .ru)
        #expect(InterfaceLanguage.matchingSystemLanguage("en-US") == .en)
        #expect(InterfaceLanguage.matchingSystemLanguage("uk-UA") == .en)
        #expect(InterfaceLanguage.matchingSystemLanguage(nil) == .en)
    }

    @Test("Language labels and toggling")
    func languageMetadata() {
        #expect(InterfaceLanguage.ru.displayName == "Русский")
        #expect(InterfaceLanguage.en.displayName == "English")
        #expect(InterfaceLanguage.ru.next == .en)
        #expect(InterfaceLanguage.en.next == .ru)
    }

    @Test("Texts switch together with the interface language")
    func textsFollowLanguage() {
        #expect(Texts(language: .ru).historyTitle == "История диктовок")
        #expect(Texts(language: .en).historyTitle == "Dictation history")
        #expect(Texts(language: .ru).interfaceLanguageShort == "EN")
        #expect(Texts(language: .en).interfaceLanguageShort == "РУ")
    }

    @Test("Formatted strings use the active language")
    func formattedStrings() {
        #expect(Texts(language: .ru).onboardingStep(2, of: 4) == "Шаг 2 из 4")
        #expect(Texts(language: .en).onboardingStep(2, of: 4) == "Step 2 of 4")
        #expect(Texts(language: .ru).chunkLengthValue(5) == "5 с")
        #expect(Texts(language: .en).chunkLengthValue(5) == "5 s")
        #expect(Texts(language: .ru).chipWidthValue(190) == "190 pt")
    }

    @Test("Onboarding samples are localized")
    func onboardingSamples() {
        #expect(Texts(language: .ru).onboardingHistorySamples == [
            "Проверяю диктовку.",
            "Отправить план встречи.",
        ])
        #expect(Texts(language: .en).onboardingHistorySamples == [
            "Checking dictation.",
            "Send the meeting agenda.",
        ])
    }
}
