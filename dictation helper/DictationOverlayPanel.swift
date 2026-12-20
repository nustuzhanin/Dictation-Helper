//
//  DictationOverlayPanel.swift
//  dictation helper
//
//  Transparent click-through 326×68 panel for the compact overlay. It stays
//  above normal windows without becoming key/main, joins all Spaces and
//  full-screen apps, and centers once on the display under the pointer when
//  the capture starts. It never follows the mouse afterwards.
//

import AppKit
import SwiftUI

@MainActor
protocol DictationOverlayPanelPresenting: AnyObject {
    func present(presentation: DictationOverlayPresentation)
    func dismiss()
    func announce(_ text: String)
    func repositionIfVisible()
    func positionChanged(_ position: OverlayPosition)
}

extension DictationOverlayPanelPresenting {
    func repositionIfVisible() {}
    func positionChanged(_ position: OverlayPosition) {}
}

@MainActor
final class DictationOverlayPanel: DictationOverlayPanelPresenting {
    private final class OverlayWindow: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let panel: OverlayWindow
    private var hostingView: NSHostingView<DictationOverlayRootView>?
    private var preferredDisplayID: CGDirectDisplayID?
    private var position: OverlayPosition = .topRight
    private var screenObserver: NSObjectProtocol?

    init() {
        panel = OverlayWindow(
            contentRect: NSRect(origin: .zero, size: DictationStyle.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = .floating
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle,
        ]
        panel.isFloatingPanel = true
        UITestMode.quiet(panel)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.screenConfigurationChanged()
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    func present(presentation: DictationOverlayPresentation) {
        position = presentation.position
        if hostingView == nil {
            let host = NSHostingView(rootView: DictationOverlayRootView(presentation: presentation))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            host.frame = NSRect(origin: .zero, size: DictationStyle.panelSize)
            hostingView = host
        }
        panel.contentView = hostingView
        panel.setContentSize(DictationStyle.panelSize)

        let screen = Self.screenUnderPointer() ?? NSScreen.main ?? NSScreen.screens.first
        preferredDisplayID = screen.flatMap(Self.displayID)
        positionPanel(on: screen)
        panel.orderFrontRegardless()
    }

    func repositionIfVisible() {
        guard panel.isVisible else { return }
        let screen = preferredScreen()
            ?? Self.screenUnderPointer()
            ?? NSScreen.main
            ?? NSScreen.screens.first
        preferredDisplayID = screen.flatMap(Self.displayID)
        positionPanel(on: screen)
    }

    func dismiss() {
        panel.orderOut(nil)
        panel.contentView = nil
        hostingView = nil
        preferredDisplayID = nil
    }

    func positionChanged(_ position: OverlayPosition) {
        self.position = position
        guard panel.isVisible else { return }
        let target = preferredScreen()
            ?? Self.screenUnderPointer()
            ?? NSScreen.main
            ?? NSScreen.screens.first
        preferredDisplayID = target.flatMap(Self.displayID)
        positionPanel(on: target)
    }

    func announce(_ text: String) {
        guard !text.isEmpty else { return }
        let element: Any = panel.contentView ?? panel
        NSAccessibility.post(
            element: element,
            notification: .announcementRequested,
            userInfo: [
                .announcement: text,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ]
        )
    }

    #if DEBUG
    /// Exposed for geometry/panel contract tests without ordering the window.
    var configuredWindow: NSWindow { panel }
    #endif

    static func origin(for position: OverlayPosition, in visibleFrame: NSRect) -> NSPoint {
        let size = DictationStyle.panelSize
        // The insets are measured to the visible edges of the maximum group:
        // left/right of the widest capsule and the disc, top/bottom of the
        // disc. The transparent canvas padding is compensated here.
        let leftX = visibleFrame.minX + DictationStyle.sideEdgeGap - DictationStyle.canvasPadding
        let rightX = visibleFrame.maxX - DictationStyle.sideEdgeGap
            + DictationStyle.canvasPadding - size.width
        let topY = visibleFrame.maxY - DictationStyle.topEdgeGap
            + DictationStyle.canvasPadding - size.height
        let bottomY = visibleFrame.minY + DictationStyle.bottomGap - DictationStyle.canvasPadding
        switch position {
        case .topRight:
            return NSPoint(x: rightX, y: topY)
        case .topLeft:
            return NSPoint(x: leftX, y: topY)
        case .bottomRight:
            return NSPoint(x: rightX, y: bottomY)
        case .bottomLeft:
            return NSPoint(x: leftX, y: bottomY)
        }
    }

    private func preferredScreen() -> NSScreen? {
        guard let preferredDisplayID else { return nil }
        return NSScreen.screens.first { Self.displayID($0) == preferredDisplayID }
    }

    private func positionPanel(on screen: NSScreen?) {
        guard let screen else { return }
        panel.setFrameOrigin(Self.origin(for: position, in: screen.visibleFrame))
    }

    private func screenConfigurationChanged() {
        guard panel.isVisible else { return }
        guard !NSScreen.screens.isEmpty else { return }
        let target = preferredScreen()
            ?? Self.screenUnderPointer()
            ?? NSScreen.main
            ?? NSScreen.screens[0]
        preferredDisplayID = Self.displayID(target)
        positionPanel(on: target)
    }

    private static func screenUnderPointer() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .uint32Value
    }
}
