//
//  RecordingStartGuardTests.swift
//  dictation helperTests
//

import Foundation
import Testing
@testable import Dictation_Helper

@Suite("Recording start guard")
struct RecordingStartGuardTests {
    @Test("Hotkey starts require the key to still be held after permissions")
    func hotkeyStartRequiresHeldKey() {
        #expect(!RecordingStartGuard.canStart(requiresHotkey: true, isHotkeyPressed: false))
        #expect(RecordingStartGuard.canStart(requiresHotkey: true, isHotkeyPressed: true))
    }

    @Test("Button-driven test dictation does not require a hotkey")
    func testDictationDoesNotRequireHotkey() {
        #expect(RecordingStartGuard.canStart(requiresHotkey: false, isHotkeyPressed: false))
    }

    @Test("Releasing during the permission dialog aborts the start")
    func releaseDuringPermissionsAborts() async {
        var pressed = true
        let canStart = await RecordingStartGuard.canStartAfterPermissions(
            requiresHotkey: true,
            isHotkeyPressed: {
                #expect(Thread.isMainThread)
                return pressed
            }
        ) {
            pressed = false
        }

        #expect(!canStart)
    }

    @Test("A still-held key starts after permissions")
    func heldKeyStartsAfterPermissions() async {
        let canStart = await RecordingStartGuard.canStartAfterPermissions(
            requiresHotkey: true,
            isHotkeyPressed: {
                #expect(Thread.isMainThread)
                return true
            }
        ) {
        }

        #expect(canStart)
    }
}
