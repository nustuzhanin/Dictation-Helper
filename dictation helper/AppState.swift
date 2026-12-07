//
//  AppState.swift
//  dictation helper
//

import Foundation

enum AppState: Equatable {
    case idle
    case recording
    case transcribing
    case pasted
    case copied(String)
    case error(String)

    var title: String {
        switch self {
        case .idle:
            return "Ready"
        case .recording:
            return "Recording..."
        case .transcribing:
            return "Transcribing..."
        case .pasted:
            return "Pasted"
        case .copied:
            return "Copied"
        case .error:
            return "Error"
        }
    }

    var detail: String {
        switch self {
        case .idle:
            return "Press Right Option+? to start recording."
        case .recording:
            return "Press Right Option+? again to stop."
        case .transcribing:
            return "Using on-device speech recognition."
        case .pasted:
            return "The last transcription was inserted."
        case .copied(let message):
            return message
        case .error(let message):
            return message
        }
    }
}
