//
//  OnboardingWindowController.swift
//  dictation helper
//

import AppKit
import SwiftUI

extension Notification.Name {
    static let dictationShowOnboarding = Notification.Name("dictationShowOnboarding")
}

@MainActor
final class OnboardingWindowController: NSWindowController {
    init(
        model: DictationModel,
        isDemo: Bool,
        onComplete: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        let rootView = OnboardingView(
            model: model,
            isDemo: isDemo,
            onComplete: onComplete,
            onClose: onClose
        )
        let hosting = NSHostingController(rootView: rootView)
        let panel = OnboardingPanel(
            contentRect: NSRect(origin: .zero, size: OnboardingView.windowSize),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        panel.contentViewController = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.title = model.settings.texts.onboardingWindowTitle
        panel.center()

        super.init(window: panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        guard let window else {
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window.orderFrontRegardless()
        window.makeKey()
    }
}

/// Borderless panels do not become key by default, but the walkthrough needs
/// keyboard focus for the shortcut capture and Escape handling.
private final class OnboardingPanel: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
