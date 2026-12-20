//
//  UITestMode.swift
//  dictation helper
//

import AppKit

/// Launch mode for the accessibility UI harness. Unit tests never pass these
/// arguments, so normal app windows keep their usual behavior.
nonisolated enum UITestMode {
    static var isActive: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-") }
        #else
        false
        #endif
    }

    /// UI-hoisted windows still need to exist in the accessibility tree, but
    /// they should not cover the user's desktop or take focus while a smoke
    /// run is in progress.
    static var isCapture: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--ui-capture")
        #else
        false
        #endif
    }

    static var isQuiet: Bool {
        isActive && !isCapture
    }

    @MainActor
    static func quiet(_ window: NSWindow) {
        guard isQuiet else { return }
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
    }
}
