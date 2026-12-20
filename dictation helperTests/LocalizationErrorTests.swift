//
//  LocalizationErrorTests.swift
//  dictation helperTests
//

import Testing
@testable import Dictation_Helper

@Suite("Localized errors")
struct LocalizationErrorTests {
    @Test("Model errors follow the interface language")
    func modelErrorsFollowLanguage() {
        let ru = Texts(language: .ru).errorText(MLXModelStoreError.notInstalled)
        let en = Texts(language: .en).errorText(MLXModelStoreError.notInstalled)

        #expect(ru.contains("не установлена"))
        #expect(en.contains("not installed"))
    }

    @Test("Recording errors follow the interface language")
    func recordingErrorsFollowLanguage() {
        let ru = Texts(language: .ru).errorText(RecordingError.noSpeechDetected)
        let en = Texts(language: .en).errorText(RecordingError.noSpeechDetected)

        #expect(ru.contains("Речь не распознана"))
        #expect(en.contains("No speech"))
    }

    @Test("Permission errors follow the interface language")
    func permissionErrorsFollowLanguage() {
        let ru = Texts(language: .ru).errorText(PermissionError.microphoneDenied)
        let en = Texts(language: .en).errorText(PermissionError.microphoneDenied)

        #expect(ru.contains("Требуется разрешение на микрофон"))
        #expect(en.contains("Microphone permission is required"))
    }
}
