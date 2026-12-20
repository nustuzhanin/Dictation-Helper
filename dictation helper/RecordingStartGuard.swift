//
//  RecordingStartGuard.swift
//  dictation helper
//

import Foundation

/// Pure guard for the post-permission start check. A hotkey-initiated start must
/// still be held after the system permission dialog returns, otherwise the
/// recording would begin with the keys already released and never stop.
nonisolated enum RecordingStartGuard {
    static func canStart(requiresHotkey: Bool, isHotkeyPressed: Bool) -> Bool {
        !requiresHotkey || isHotkeyPressed
    }

    /// Awaits permission work, then re-checks the hotkey. The closure form keeps
    /// the post-dialog decision testable without a full DictationModel DI seam.
    /// MainActor-pinned: the hotkey state and the permission UI work are both
    /// main-actor isolated.
    @MainActor
    static func canStartAfterPermissions(
        requiresHotkey: Bool,
        isHotkeyPressed: @MainActor () -> Bool,
        permissions: @MainActor () async throws -> Void
    ) async rethrows -> Bool {
        try await permissions()
        return canStart(requiresHotkey: requiresHotkey, isHotkeyPressed: isHotkeyPressed())
    }
}
