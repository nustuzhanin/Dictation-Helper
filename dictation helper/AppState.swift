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
}
