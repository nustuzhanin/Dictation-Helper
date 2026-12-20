//
//  HotkeyManager.swift
//  dictation helper
//

import Carbon
import CoreGraphics
import Foundation

struct Hotkey: Equatable {
    var modifierFlags: UInt64
    var keyCode: UInt16

    static let `default` = Hotkey(
        modifierFlags: UInt64(optionKey | rightOptionKey),
        keyCode: UInt16(kVK_ANSI_Slash)
    )

    private static let legacyDefaultModifierFlags = CGEventFlags.maskAlternate.rawValue

    static func normalized(modifierFlags: UInt64, keyCode: UInt16) -> Hotkey {
        if modifierFlags == legacyDefaultModifierFlags, keyCode == UInt16(kVK_ANSI_Slash) {
            return .default
        }

        let cgModifierMask = CGEventFlags.maskControl.rawValue
            | CGEventFlags.maskAlternate.rawValue
            | CGEventFlags.maskShift.rawValue
            | CGEventFlags.maskCommand.rawValue

        if modifierFlags & cgModifierMask != 0 {
            return Hotkey(
                modifierFlags: carbonFlags(fromCGFlags: modifierFlags),
                keyCode: keyCode
            )
        }

        return Hotkey(
            modifierFlags: normalizedCarbonFlags(modifierFlags),
            keyCode: keyCode
        )
    }

    var carbonModifierFlags: UInt32 { UInt32(Self.normalizedCarbonFlags(modifierFlags)) }
    var cgKeyCode: CGKeyCode { CGKeyCode(keyCode) }

    var displayName: String {
        displayName(in: .en)
    }

    func displayName(in language: InterfaceLanguage) -> String {
        displayParts(in: language).joined(separator: " + ")
    }

    /// Individual keycaps so the onboarding can show the shortcut as keys
    /// instead of one plain string.
    func displayParts(in language: InterfaceLanguage) -> [String] {
        let flags = carbonModifierFlags
        var parts: [String] = []
        let rightPrefix = language == .ru ? "правый " : "Right "

        if flags.containsCarbon(rightControlKey) {
            parts.append(rightPrefix + "⌃")
        } else if flags.containsCarbon(controlKey) {
            parts.append("⌃")
        }

        if flags.containsCarbon(rightOptionKey) {
            parts.append(rightPrefix + "⌥")
        } else if flags.containsCarbon(optionKey) {
            parts.append("⌥")
        }

        if flags.containsCarbon(rightShiftKey) {
            parts.append(rightPrefix + "⇧")
        } else if flags.containsCarbon(shiftKey) {
            parts.append("⇧")
        }

        if flags.containsCarbon(cmdKey) { parts.append("⌘") }
        parts.append(keyName(for: cgKeyCode))
        return parts
    }

    private static func normalizedCarbonFlags(_ flags: UInt64) -> UInt64 {
        var normalized = flags

        if normalized & UInt64(rightOptionKey) != 0 {
            normalized |= UInt64(optionKey)
        }

        if normalized & UInt64(rightShiftKey) != 0 {
            normalized |= UInt64(shiftKey)
        }

        if normalized & UInt64(rightControlKey) != 0 {
            normalized |= UInt64(controlKey)
        }

        return normalized
    }

    private static func carbonFlags(fromCGFlags flags: UInt64) -> UInt64 {
        var carbonFlags: UInt64 = 0

        if flags & CGEventFlags.maskControl.rawValue != 0 {
            carbonFlags |= UInt64(controlKey)
        }

        if flags & CGEventFlags.maskAlternate.rawValue != 0 {
            carbonFlags |= UInt64(optionKey)
        }

        if flags & CGEventFlags.maskShift.rawValue != 0 {
            carbonFlags |= UInt64(shiftKey)
        }

        if flags & CGEventFlags.maskCommand.rawValue != 0 {
            carbonFlags |= UInt64(cmdKey)
        }

        return normalizedCarbonFlags(carbonFlags)
    }

    private func keyName(for code: CGKeyCode) -> String {
        switch code {
        case CGKeyCode(kVK_Space): return "Space"
        case CGKeyCode(kVK_Return): return "Return"
        case CGKeyCode(kVK_Tab): return "Tab"
        case CGKeyCode(kVK_Delete): return "Delete"
        case CGKeyCode(kVK_Escape): return "Escape"
        case CGKeyCode(kVK_ForwardDelete): return "Forward Delete"
        case CGKeyCode(kVK_UpArrow): return "↑"
        case CGKeyCode(kVK_DownArrow): return "↓"
        case CGKeyCode(kVK_LeftArrow): return "←"
        case CGKeyCode(kVK_RightArrow): return "→"
        case CGKeyCode(kVK_ANSI_Slash): return "/"
        case CGKeyCode(kVK_ANSI_Period): return "."
        case CGKeyCode(kVK_ANSI_Comma): return ","
        case CGKeyCode(kVK_ANSI_Quote): return "'"
        case CGKeyCode(kVK_ANSI_Semicolon): return ";"
        case CGKeyCode(kVK_ANSI_Minus): return "-"
        case CGKeyCode(kVK_ANSI_Equal): return "="
        case CGKeyCode(kVK_ANSI_Backslash): return "\\"
        case CGKeyCode(kVK_ANSI_LeftBracket): return "["
        case CGKeyCode(kVK_ANSI_RightBracket): return "]"
        case CGKeyCode(kVK_ANSI_Grave): return "`"
        default:
            let chars: [CGKeyCode: String] = [
                CGKeyCode(kVK_ANSI_A): "A", CGKeyCode(kVK_ANSI_B): "B",
                CGKeyCode(kVK_ANSI_C): "C", CGKeyCode(kVK_ANSI_D): "D",
                CGKeyCode(kVK_ANSI_E): "E", CGKeyCode(kVK_ANSI_F): "F",
                CGKeyCode(kVK_ANSI_G): "G", CGKeyCode(kVK_ANSI_H): "H",
                CGKeyCode(kVK_ANSI_I): "I", CGKeyCode(kVK_ANSI_J): "J",
                CGKeyCode(kVK_ANSI_K): "K", CGKeyCode(kVK_ANSI_L): "L",
                CGKeyCode(kVK_ANSI_M): "M", CGKeyCode(kVK_ANSI_N): "N",
                CGKeyCode(kVK_ANSI_O): "O", CGKeyCode(kVK_ANSI_P): "P",
                CGKeyCode(kVK_ANSI_Q): "Q", CGKeyCode(kVK_ANSI_R): "R",
                CGKeyCode(kVK_ANSI_S): "S", CGKeyCode(kVK_ANSI_T): "T",
                CGKeyCode(kVK_ANSI_U): "U", CGKeyCode(kVK_ANSI_V): "V",
                CGKeyCode(kVK_ANSI_W): "W", CGKeyCode(kVK_ANSI_X): "X",
                CGKeyCode(kVK_ANSI_Y): "Y", CGKeyCode(kVK_ANSI_Z): "Z",
                CGKeyCode(kVK_ANSI_0): "0", CGKeyCode(kVK_ANSI_1): "1",
                CGKeyCode(kVK_ANSI_2): "2", CGKeyCode(kVK_ANSI_3): "3",
                CGKeyCode(kVK_ANSI_4): "4", CGKeyCode(kVK_ANSI_5): "5",
                CGKeyCode(kVK_ANSI_6): "6", CGKeyCode(kVK_ANSI_7): "7",
                CGKeyCode(kVK_ANSI_8): "8", CGKeyCode(kVK_ANSI_9): "9",
            ]
            return chars[code] ?? "Key(\(code))"
        }
    }
}

private extension UInt32 {
    func containsCarbon(_ flag: Int) -> Bool {
        self & UInt32(flag) != 0
    }
}

final class HotkeyManager: HotkeyRegistering {
    private static let hotkeySignature = OSType(0x4448544B) // DHTK
    private static let firstHotkeyID: UInt32 = 1
    private static let secondHotkeyID: UInt32 = 2

    var onActiveChanged: ((Bool) -> Void)?
    private(set) var isRegistered = false
    private(set) var registrationError: OSStatus?
    private var registeredHotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var hotkey: Hotkey
    private var activeHotkeyID: UInt32 = 0
    private var isShortcutActive = false

    init(hotkey: Hotkey, activeChanged: ((Bool) -> Void)? = nil) {
        self.hotkey = hotkey
        self.onActiveChanged = activeChanged
    }

    @discardableResult
    func replaceHotkey(with hotkey: Hotkey) -> Bool {
        if isRegistered, self.hotkey == hotkey {
            registrationError = nil
            return true
        }

        let candidateID = activeHotkeyID == Self.firstHotkeyID
            ? Self.secondHotkeyID
            : Self.firstHotkeyID
        let candidate = install(hotkey: hotkey, id: candidateID)
        guard candidate.status == noErr, let candidateRef = candidate.ref else {
            registrationError = candidate.status
            return false
        }

        // The new combination is registered. Switch handlers atomically on the
        // main actor and only then tear the previous registration down.
        setShortcutActive(false)
        removeRegistration()
        self.hotkey = hotkey
        registeredHotKey = candidateRef
        eventHandler = candidate.handler
        activeHotkeyID = candidateID
        isRegistered = true
        registrationError = nil
        return true
    }

    func reconfigure(hotkey: Hotkey) {
        _ = replaceHotkey(with: hotkey)
    }

    func register() {
        unregister()
        let candidate = install(hotkey: hotkey, id: Self.firstHotkeyID)
        guard candidate.status == noErr, let candidateRef = candidate.ref else {
            registrationError = candidate.status
            isRegistered = false
            return
        }
        registeredHotKey = candidateRef
        eventHandler = candidate.handler
        activeHotkeyID = Self.firstHotkeyID
        isRegistered = true
        registrationError = nil
    }

    private func install(
        hotkey: Hotkey,
        id: UInt32
    ) -> (status: OSStatus, ref: EventHotKeyRef?, handler: EventHandlerRef?) {
        let hotKeyID = EventHotKeyID(signature: Self.hotkeySignature, id: id)
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        var hotKeyRef: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            UInt32(hotkey.keyCode),
            hotkey.carbonModifierFlags,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard registerStatus == noErr, let hotKeyRef else {
            return (registerStatus, nil, nil)
        }

        let eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        var handler: EventHandlerRef?
        let handlerStatus = eventTypes.withUnsafeBufferPointer { eventTypesPointer in
            InstallEventHandler(
                GetApplicationEventTarget(),
                hotkeyEventHandler,
                eventTypesPointer.count,
                eventTypesPointer.baseAddress,
                selfPointer,
                &handler
            )
        }
        guard handlerStatus == noErr, let handler else {
            UnregisterEventHotKey(hotKeyRef)
            return (handlerStatus, nil, nil)
        }
        return (noErr, hotKeyRef, handler)
    }

    func unregister() {
        // Notify release before clearing state so a held shortcut can stop its
        // recording when registration is removed.
        setShortcutActive(false)
        removeRegistration()
        isRegistered = false
        activeHotkeyID = 0
    }

    private func removeRegistration() {
        if let registeredHotKey {
            UnregisterEventHotKey(registeredHotKey)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
        registeredHotKey = nil
        eventHandler = nil
    }

    fileprivate func handle(event: EventRef) -> OSStatus {
        var eventHotKeyID = EventHotKeyID()
        let parameterStatus = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &eventHotKeyID
        )

        guard parameterStatus == noErr,
              eventHotKeyID.signature == Self.hotkeySignature,
              eventHotKeyID.id == activeHotkeyID else {
            return OSStatus(eventNotHandledErr)
        }

        switch GetEventKind(event) {
        case UInt32(kEventHotKeyPressed):
            setShortcutActive(true)
        case UInt32(kEventHotKeyReleased):
            setShortcutActive(false)
        default:
            return OSStatus(eventNotHandledErr)
        }

        return noErr
    }

    private func setShortcutActive(_ isActive: Bool) {
        guard isShortcutActive != isActive else {
            return
        }
        isShortcutActive = isActive
        onActiveChanged?(isActive)
    }
}

private let hotkeyEventHandler: EventHandlerUPP = { _, event, userInfo in
    guard let event, let userInfo else {
        return OSStatus(eventNotHandledErr)
    }

    let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
    return manager.handle(event: event)
}
