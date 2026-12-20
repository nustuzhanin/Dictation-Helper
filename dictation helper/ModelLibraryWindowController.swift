//
//  ModelLibraryWindowController.swift
//  dictation helper
//

import AppKit
import SwiftUI

extension Notification.Name {
    static let dictationShowModelLibrary = Notification.Name("dictationShowModelLibrary")
}

@MainActor
private final class ModelLibraryCloseProxy {
    weak var controller: ModelLibraryWindowController?
}

@MainActor
final class ModelLibraryWindowController: NSWindowController, NSWindowDelegate {
    private let onClosed: () -> Void
    private var closeProxy: ModelLibraryCloseProxy?
    private var didNotifyClosed = false

    init(model: DictationModel, onClose: @escaping () -> Void) {
        self.onClosed = onClose
        let proxy = ModelLibraryCloseProxy()
        let rootView = ModelLibraryView(
            model: model,
            onClose: { [weak proxy] in
                proxy?.controller?.requestClose()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.safeAreaRegions = []
        hostingView.frame = NSRect(origin: .zero, size: ModelLibraryView.windowSize)
        hostingView.autoresizingMask = [.width, .height]

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: ModelLibraryView.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let backdrop = WindowMaterialBackdropView(size: ModelLibraryView.windowSize)
        backdrop.install(hostingView)
        window.contentView = backdrop
        window.title = model.settings.texts.modelLibraryTitle
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setFrame(NSRect(origin: .zero, size: ModelLibraryView.windowSize), display: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        UITestMode.quiet(window)

        closeProxy = proxy
        super.init(window: window)
        window.delegate = self
        proxy.controller = self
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
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// Shared close path for the in-content Close button, the header X,
    /// Escape and tests. Native window close buttons go straight to
    /// `windowWillClose`, which clears the manager through the same callback.
    func requestClose() {
        guard let window else {
            notifyClosedOnce()
            return
        }
        if window.isVisible {
            window.performClose(nil)
        } else {
            window.close()
            notifyClosedOnce()
        }
    }

    func windowWillClose(_ notification: Notification) {
        notifyClosedOnce()
    }

    private func notifyClosedOnce() {
        guard !didNotifyClosed else { return }
        didNotifyClosed = true
        onClosed()
    }
}

/// Owns at most one model management window (G05).
@MainActor
final class ModelLibraryWindowManager {
    private(set) var controller: ModelLibraryWindowController?

    var windowCount: Int { controller == nil ? 0 : 1 }

    @discardableResult
    func prepare(model: DictationModel) -> ModelLibraryWindowController {
        if let controller { return controller }
        let created = ModelLibraryWindowController(
            model: model,
            onClose: { [weak self] in self?.controller = nil }
        )
        controller = created
        return created
    }

    func present(model: DictationModel) {
        prepare(model: model).present()
    }

    var window: NSWindow? { controller?.window }
}
