//
//  PasteController.swift
//  dictation helper
//

import ApplicationServices
import Foundation

final class PasteController {
    var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// The focused element of the frontmost application. Captured when a
    /// dictation starts and compared before each chunk is pasted.
    func focusedElement() -> AXUIElement? {
        guard isAccessibilityTrusted else {
            return nil
        }

        let systemWide = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &value
        ) == .success,
            let value,
            CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }

        return (value as! AXUIElement)
    }

    func isFocused(_ element: AXUIElement) -> Bool {
        guard let current = focusedElement() else {
            return false
        }

        return CFEqual(current, element)
    }

    func paste(to processIdentifier: pid_t?) {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyV: CGKeyCode = 9

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true)
        keyDown?.flags = .maskCommand

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false)
        keyUp?.flags = .maskCommand

        if let processIdentifier {
            keyDown?.postToPid(processIdentifier)
            keyUp?.postToPid(processIdentifier)
        } else {
            keyDown?.post(tap: .cghidEventTap)
            keyUp?.post(tap: .cghidEventTap)
        }
    }
}
