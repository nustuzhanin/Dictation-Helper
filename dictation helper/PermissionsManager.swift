//
//  PermissionsManager.swift
//  dictation helper
//

import AppKit
import ApplicationServices
import AVFoundation
import Foundation
import Speech

enum PermissionError: LocalizedError {
    case microphoneDenied
    case speechDenied
    case speechRestricted

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone permission is required. Check System Settings > Privacy & Security > Microphone and enable it for this app."
        case .speechDenied:
            return "Speech Recognition permission is required. Check System Settings > Privacy & Security > Speech Recognition and enable it for this app."
        case .speechRestricted:
            return "Speech Recognition is restricted on this Mac."
        }
    }
}

@MainActor
final class PermissionsManager: PermissionsProviding {
    var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    var isMicrophoneAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    var shouldRequestMicrophone: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
    }

    var isSpeechRecognitionAuthorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    var shouldRequestSpeechRecognition: Bool {
        SFSpeechRecognizer.authorizationStatus() == .notDetermined
    }

    func requestMicrophone() async throws {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)

        switch status {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            if !granted {
                throw PermissionError.microphoneDenied
            }
        case .denied, .restricted:
            throw PermissionError.microphoneDenied
        @unknown default:
            throw PermissionError.microphoneDenied
        }
    }

    func requestSpeechRecognition() async throws {
        let status = SFSpeechRecognizer.authorizationStatus()

        switch status {
        case .authorized:
            return
        case .notDetermined:
            let grantedStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status)
                }
            }

            if grantedStatus != .authorized {
                throw speechError(for: grantedStatus)
            }
        default:
            throw speechError(for: status)
        }
    }

    @discardableResult
    func requestAccessibilityPrompt() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        openSettingsPane("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openMicrophoneSettings() {
        openSettingsPane("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    func openSpeechSettings() {
        openSettingsPane("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
    }

    private func speechError(for status: SFSpeechRecognizerAuthorizationStatus) -> PermissionError {
        switch status {
        case .restricted:
            return .speechRestricted
        default:
            return .speechDenied
        }
    }

    private func openSettingsPane(_ urlString: String) {
        guard let url = URL(string: urlString) else {
            return
        }

        NSWorkspace.shared.open(url)
    }
}
