//
//  SettingsWindowController.swift
//  dictation helper
//

import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    let settingsModel: SettingsModel
    var onWindowClosed: (() -> Void)?

    init(model: DictationModel, settingsModel: SettingsModel? = nil, initialTab: SettingsTab = .general) {
        let state = settingsModel ?? SettingsModel(model: model, ownerID: UUID(), initialTab: initialTab)
        self.settingsModel = state
        let hostingView = NSHostingView(rootView: SettingsView(model: model, state: state))
        hostingView.safeAreaRegions = []
        hostingView.frame = NSRect(origin: .zero, size: SettingsLayout.windowSize)
        hostingView.autoresizingMask = [.width, .height]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsLayout.windowSize.width, height: SettingsLayout.windowSize.height),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let backdrop = WindowMaterialBackdropView(size: SettingsLayout.windowSize)
        backdrop.install(hostingView)
        window.contentView = backdrop
        window.title = model.settings.texts.settingsTitle
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setFrame(
            NSRect(origin: .zero, size: SettingsLayout.windowSize),
            display: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        UITestMode.quiet(window)
        super.init(window: window)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        settingsModel.endSession()
        onWindowClosed?()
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

    var lastTab: SettingsTab { settingsModel.tab }
}

/// Owns at most one settings window. Repeated menu actions bring the same
/// window to the front instead of opening duplicates.
@MainActor
final class SettingsWindowManager {
    private(set) var controller: SettingsWindowController?

    var windowCount: Int {
        controller == nil ? 0 : 1
    }

    @discardableResult
    func prepare(model: DictationModel, initialTab: SettingsTab = .general) -> SettingsWindowController {
        if controller == nil {
            let created = SettingsWindowController(model: model, initialTab: initialTab)
            created.onWindowClosed = { [weak self, weak created] in
                guard let self, self.controller === created else { return }
                self.controller = nil
            }
            controller = created
        }
        return controller!
    }

    func present(model: DictationModel) {
        prepare(model: model).present()
    }

    var window: NSWindow? {
        controller?.window
    }
}
