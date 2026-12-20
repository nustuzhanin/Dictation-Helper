//
//  SetupWindowController.swift
//  dictation helper
//

import AppKit
import SwiftUI

extension Notification.Name {
    static let dictationShowOnboarding = Notification.Name("dictationShowOnboarding")
}

@MainActor
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    let setupModel: SetupModel
    private let model: DictationModel

    init(
        model: DictationModel,
        isDemo: Bool,
        onComplete: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.model = model
        let setup = SetupModel(
            model: model,
            isDemo: isDemo,
            onComplete: onComplete,
            onClose: onClose
        )
        setupModel = setup
        let rootView = SetupView(model: model, setup: setup)
        let hosting = NSHostingController(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.title = model.settings.texts.onboardingWindowTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 560, height: 360))
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        UITestMode.quiet(window)
        super.init(window: window)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        setupModel.endSession()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        guard let window else { return }
        if UITestMode.isQuiet {
            window.orderFront(nil)
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
