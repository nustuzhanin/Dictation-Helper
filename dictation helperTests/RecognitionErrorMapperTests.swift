//
//  RecognitionErrorMapperTests.swift
//  dictation helperTests
//
//  Risk map R4: the Speech framework's error codes keep their documented
//  user-facing meaning.
//

import Foundation
import Testing
@testable import Dictation_Helper

@Suite("Recognition error mapping")
struct RecognitionErrorMapperTests {
    private func map(domain: String, code: Int, locale: String = "ru-RU") -> Error {
        RecognitionErrorMapper.map(
            NSError(domain: domain, code: code),
            localeIdentifier: locale
        )
    }

    @Test("Missing speech assets keep the locale")
    func missingAssets() {
        guard let recording = map(domain: "kLSRErrorDomain", code: 102) as? RecordingError else {
            Issue.record("Expected a RecordingError")
            return
        }

        if case .speechAssetsMissing(let locale) = recording {
            #expect(locale == "ru-RU")
        } else {
            Issue.record("Expected speechAssetsMissing, got \(recording)")
        }
    }

    @Test("Dictation disabled is recognised")
    func dictationDisabled() {
        guard let recording = map(domain: "kLSRErrorDomain", code: 201) as? RecordingError else {
            Issue.record("Expected a RecordingError")
            return
        }

        if case .dictationDisabled = recording {
            return
        }

        Issue.record("Expected dictationDisabled, got \(recording)")
    }

    @Test("Denied speech permission is recognised")
    func speechDenied() {
        guard let permission = map(domain: "kAFAssistantErrorDomain", code: 1700) as? PermissionError else {
            Issue.record("Expected a PermissionError")
            return
        }

        if case .speechDenied = permission {
            return
        }

        Issue.record("Expected speechDenied")
    }

    @Test("Unknown errors preserve the domain and code")
    func unknownError() {
        let original = NSError(domain: "com.example", code: 7)

        guard let recording = RecognitionErrorMapper.map(
            original,
            localeIdentifier: "en-US"
        ) as? RecordingError else {
            Issue.record("Expected a RecordingError")
            return
        }

        if case .recognitionFailed(let locale, let error) = recording {
            #expect(locale == "en-US")
            #expect(error.domain == "com.example")
            #expect(error.code == 7)
        } else {
            Issue.record("Expected recognitionFailed, got \(recording)")
        }
    }
}
