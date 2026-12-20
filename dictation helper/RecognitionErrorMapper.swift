//
//  RecognitionErrorMapper.swift
//  dictation helper
//
//  Maps Speech framework error codes to the messages the user sees. Kept pure
//  so the mapping can be tested without an SFSpeechRecognitionTask.
//

import Foundation

enum RecognitionErrorMapper {
    static func map(_ error: NSError, localeIdentifier: String) -> Error {
        switch (error.domain, error.code) {
        case ("kLSRErrorDomain", 102):
            return RecordingError.speechAssetsMissing(localeIdentifier)
        case ("kLSRErrorDomain", 201):
            return RecordingError.dictationDisabled
        case ("kAFAssistantErrorDomain", 1700):
            return PermissionError.speechDenied
        default:
            return RecordingError.recognitionFailed(localeIdentifier, error)
        }
    }
}
