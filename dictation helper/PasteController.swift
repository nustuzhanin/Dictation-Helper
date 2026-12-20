//
//  PasteController.swift
//  dictation helper
//

import ApplicationServices
import Foundation
import Carbon

@MainActor
final class PasteController: PasteTargeting {
    private final class ObserverRef {
        weak var controller: PasteController?
        let attempt: Int
        init(controller: PasteController, attempt: Int) {
            self.controller = controller
            self.attempt = attempt
        }
    }

    private var observer: AXObserver?
    private var observedElement: AXUIElement?
    private var observerRef: Unmanaged<ObserverRef>?
    private var pendingConfirmation: CheckedContinuation<PasteDelivery, Never>?
    private var confirmationTimeoutTask: Task<Void, Never>?
    private var attemptSequence = 0
    private var activeAttempt: Int?
    private var observerAttempt: Int?

    var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    // WindowServer lists visible windows front to back. Only compare the ID and
    // owner of the first ordinary window. No screenshots or window titles.
    func safeChatGPTWindow(for pid: pid_t) -> CGWindowID? {
        guard pid > 0, isAccessibilityTrusted, !IsSecureEventInputEnabled(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]],
              let first = windows.first(where: {
                  ($0[kCGWindowLayer as String] as? Int) == 0 &&
                  ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0
              }),
              first[kCGWindowOwnerPID as String] as? pid_t == pid,
              let id = first[kCGWindowNumber as String] as? CGWindowID, id != kCGNullWindowID
        else { return nil }
        return id
    }

    func enableElectronAccessibility(for pid: pid_t) {
        guard pid > 0, isAccessibilityTrusted else { return }
        // Electron may expose only its top-level window until assistive
        // technology explicitly requests the browser accessibility tree.
        let app = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private func element(_ attribute: String, on source: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(source, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func focusedElement(for pid: pid_t) -> AXUIElement? {
        guard pid > 0, isAccessibilityTrusted else { return nil }
        // Never replace a different system-wide focus with an app's stale focus.
        return element(kAXFocusedUIElementAttribute, on: AXUIElementCreateSystemWide())
            ?? element(kAXFocusedUIElementAttribute, on: AXUIElementCreateApplication(pid))
    }

    func focusedWindow(for pid: pid_t) -> AXUIElement? {
        guard pid > 0, isAccessibilityTrusted else { return nil }
        return element(kAXFocusedWindowAttribute, on: AXUIElementCreateApplication(pid))
    }

    func isFocused(_ element: AXUIElement, processIdentifier: pid_t) -> Bool {
        guard processIdentifier > 0 else { return false }
        var elementPID: pid_t = 0
        guard AXUIElementGetPid(element, &elementPID) == .success,
              elementPID == processIdentifier,
              let current = focusedElement(for: processIdentifier) else {
            return false
        }
        return CFEqual(current, element)
    }

    func isSecureField(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSubroleAttribute as CFString,
            &value
        ) == .success,
            let role = value as? String else {
            return false
        }
        return role == "AXSecureTextField"
    }

    func paste(to processIdentifier: pid_t) {
        guard processIdentifier > 0 else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        let keyV: CGKeyCode = 9
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false)
        keyUp?.flags = .maskCommand
        keyDown?.postToPid(processIdentifier)
        keyUp?.postToPid(processIdentifier)
    }

    func cancelPendingPaste() {
        attemptSequence += 1
        let hadPending = pendingConfirmation != nil || observer != nil
        activeAttempt = nil
        if hadPending {
            finishConfirmation(.notSent, attempt: nil)
        }
    }

    /// Installs a value-changed observer on the captured field before posting
    /// the paste command. The notification proves that the field changed
    /// without reading its text; if no notification arrives before the short
    /// timeout the paste is reported as unconfirmed.
    func pasteAndConfirm(
        to processIdentifier: pid_t,
        focusedElement: AXUIElement?,
        timeoutMilliseconds: Int,
        canSend: () -> Bool
    ) async -> PasteDelivery {
        guard processIdentifier > 0,
              let focusedElement,
              !isSecureField(focusedElement),
              isFocused(focusedElement, processIdentifier: processIdentifier) else {
            return .notSent
        }

        // Finish any older attempt first so its continuation is never lost.
        cancelPendingPaste()
        attemptSequence += 1
        let attempt = attemptSequence
        activeAttempt = attempt

        let hasObserver = installObserver(pid: processIdentifier, element: focusedElement, attempt: attempt)
        // AX observer installation can block while the pasteboard or focus changes.
        guard canSend() else {
            activeAttempt = nil
            cleanupObserver()
            return .notSent
        }
        if !hasObserver {
            paste(to: processIdentifier)
            activeAttempt = nil
            return .unconfirmed
        }

        return await withCheckedContinuation { (continuation: CheckedContinuation<PasteDelivery, Never>) in
            pendingConfirmation = continuation
            paste(to: processIdentifier)
            confirmationTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(max(timeoutMilliseconds, 1)))
                guard !Task.isCancelled else { return }
                self?.finishConfirmation(.unconfirmed, attempt: attempt)
            }
        }
    }

    private func installObserver(pid: pid_t, element: AXUIElement, attempt: Int) -> Bool {
        cleanupObserver()

        var newObserver: AXObserver?
        let createResult = AXObserverCreate(pid, { _, _, _, refcon in
            guard let refcon else { return }
            let box = Unmanaged<ObserverRef>.fromOpaque(refcon).takeUnretainedValue()
            let attempt = box.attempt
            Task { @MainActor in
                box.controller?.observerDidFire(attempt: attempt)
            }
        }, &newObserver)
        guard createResult == .success, let newObserver else {
            return false
        }

        let box = Unmanaged.passRetained(ObserverRef(controller: self, attempt: attempt))
        let addResult = AXObserverAddNotification(
            newObserver,
            element,
            kAXValueChangedNotification as CFString,
            box.toOpaque()
        )
        guard addResult == .success || addResult == .notificationAlreadyRegistered else {
            box.release()
            return false
        }

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(newObserver),
            .commonModes
        )
        observer = newObserver
        observedElement = element
        observerAttempt = attempt
        observerRef = box
        return true
    }

    private func observerDidFire(attempt: Int) {
        guard attempt == activeAttempt, attempt == observerAttempt else { return }
        finishConfirmation(.confirmed, attempt: attempt)
    }

    private func finishConfirmation(_ result: PasteDelivery, attempt: Int?) {
        if let attempt, attempt != activeAttempt {
            return
        }
        let continuation = pendingConfirmation
        pendingConfirmation = nil
        activeAttempt = nil
        confirmationTimeoutTask?.cancel()
        confirmationTimeoutTask = nil
        cleanupObserver()
        continuation?.resume(returning: result)
    }

    private func cleanupObserver() {
        observerAttempt = nil
        guard let observer else {
            observedElement = nil
            observerRef?.release()
            observerRef = nil
            return
        }
        if let observedElement {
            AXObserverRemoveNotification(
                observer,
                observedElement,
                kAXValueChangedNotification as CFString
            )
        }
        CFRunLoopRemoveSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(observer),
            .commonModes
        )
        self.observer = nil
        observedElement = nil
        observerRef?.release()
        observerRef = nil
    }

}
