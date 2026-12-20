//
//  HotkeyTests.swift
//  dictation helperTests
//

import Carbon
import Testing
@testable import Dictation_Helper

@Suite("Hotkey")
struct HotkeyTests {
    @Test("Default shortcut is right Option + /")
    func defaultShortcut() {
        let hotkey = Hotkey.default

        #expect(hotkey.keyCode == UInt16(kVK_ANSI_Slash))
        #expect(hotkey.modifierFlags & UInt64(rightOptionKey) != 0)
        #expect(hotkey.modifierFlags & UInt64(optionKey) != 0)
        #expect(hotkey.displayName(in: .en) == "Right ⌥ + /")
        #expect(hotkey.displayName(in: .ru) == "правый ⌥ + /")
    }

    @Test("Legacy Option + / upgrades to the right Option default")
    func legacyDefaultIsUpgraded() {
        let normalized = Hotkey.normalized(
            modifierFlags: CGEventFlags.maskAlternate.rawValue,
            keyCode: UInt16(kVK_ANSI_Slash)
        )

        #expect(normalized == .default)
    }

    @Test("CGEvent flags are translated to Carbon flags")
    func cgEventFlagsBecomeCarbonFlags() {
        let rawFlags = CGEventFlags.maskControl.rawValue
            | CGEventFlags.maskAlternate.rawValue
            | CGEventFlags.maskShift.rawValue
            | CGEventFlags.maskCommand.rawValue

        let hotkey = Hotkey.normalized(
            modifierFlags: rawFlags,
            keyCode: UInt16(kVK_ANSI_A)
        )

        #expect(hotkey.carbonModifierFlags & UInt32(controlKey) != 0)
        #expect(hotkey.carbonModifierFlags & UInt32(optionKey) != 0)
        #expect(hotkey.carbonModifierFlags & UInt32(shiftKey) != 0)
        #expect(hotkey.carbonModifierFlags & UInt32(cmdKey) != 0)
    }

    @Test("Right-side modifiers survive normalization and are labelled as right")
    func rightOptionIsLabelled() {
        let hotkey = Hotkey.normalized(
            modifierFlags: UInt64(rightOptionKey),
            keyCode: UInt16(kVK_ANSI_A)
        )

        #expect(hotkey.modifierFlags & UInt64(rightOptionKey) != 0)
        #expect(hotkey.modifierFlags & UInt64(optionKey) != 0)
        #expect(hotkey.displayName(in: .en) == "Right ⌥ + A")
        #expect(hotkey.displayName(in: .ru) == "правый ⌥ + A")
    }

    @Test("Carbon flags stay unchanged")
    func carbonFlagsArePreserved() {
        let hotkey = Hotkey(
            modifierFlags: UInt64(cmdKey | optionKey),
            keyCode: UInt16(kVK_ANSI_K)
        )

        #expect(hotkey.carbonModifierFlags == UInt32(cmdKey | optionKey))
        #expect(hotkey.displayName(in: .en) == "⌥ + ⌘ + K")
    }

    @Test("Known and unknown key codes have readable names")
    func keyNames() {
        #expect(Hotkey(modifierFlags: 0, keyCode: UInt16(kVK_Space)).displayName(in: .en) == "Space")
        #expect(Hotkey(modifierFlags: 0, keyCode: UInt16(kVK_LeftArrow)).displayName(in: .en) == "←")
        #expect(Hotkey(modifierFlags: 0, keyCode: UInt16(kVK_ANSI_Grave)).displayName(in: .en) == "`")
        #expect(Hotkey(modifierFlags: 0, keyCode: 200).displayName(in: .en) == "Key(200)")
    }
}
