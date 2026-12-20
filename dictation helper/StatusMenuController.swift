//
//  StatusMenuController.swift
//  dictation helper
//
//  NSStatusItem microphone button and transient NSPopover for the history
//  menu. The popover opens below the button, closes on a second click, Escape
//  or an outside click, and never activates a persistent panel.
//

import AppKit
import Combine
import SwiftUI

@MainActor
protocol StatusPopoverPresenting: AnyObject {
    var isShown: Bool { get }
    var onShow: (() -> Void)? { get set }
    var onClose: (() -> Void)? { get set }
    func show(
        button: NSStatusBarButton?,
        content: NSViewController,
        size: NSSize
    )
    func close()
}

@MainActor
final class SystemStatusPopoverHost: NSObject, StatusPopoverPresenting, NSPopoverDelegate {
    private let popover = NSPopover()
    var onShow: (() -> Void)?
    var onClose: (() -> Void)?

    override init() {
        super.init()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    var isShown: Bool { popover.isShown }

    func show(
        button: NSStatusBarButton?,
        content: NSViewController,
        size: NSSize
    ) {
        guard let button else { return }
        popover.contentViewController = content
        popover.contentSize = size
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func close() {
        popover.performClose(nil)
    }

    func updateContentSize(_ size: NSSize) {
        popover.contentSize = size
    }

    func popoverWillShow(_ notification: Notification) {
        onShow?()
    }

    func popoverDidClose(_ notification: Notification) {
        onClose?()
    }
}

@MainActor
final class StatusMenuController: NSObject {
    let model: DictationModel
    let state: HistoryPopoverModel

    private let statusItem: NSStatusItem?
    private let popoverHost: any StatusPopoverPresenting
    private var cancellables = Set<AnyCancellable>()

    init(
        model: DictationModel,
        actions: HistoryPopoverActions? = nil,
        installsStatusItem: Bool = true,
        popoverHost: (any StatusPopoverPresenting)? = nil
    ) {
        self.model = model
        self.state = HistoryPopoverModel(model: model, actions: actions)
        statusItem = installsStatusItem
            ? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            : nil
        self.popoverHost = popoverHost ?? SystemStatusPopoverHost()
        super.init()

        self.popoverHost.onShow = { [weak self] in self?.setHighlight(true) }
        self.popoverHost.onClose = { [weak self] in self?.setHighlight(false) }

        if installsStatusItem {
            configureStatusItem()
        }

        model.history.$entries
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateContentSize() }
            }
            .store(in: &cancellables)

        model.$startFailure
            .sink { [weak self] failure in
                self?.updateStatusButton(for: failure)
            }
            .store(in: &cancellables)
    }

    var isShown: Bool { popoverHost.isShown }

    private func configureStatusItem() {
        guard let button = statusItem?.button else { return }
        let image: NSImage?
        if let asset = NSImage(named: "DesignMic") {
            asset.isTemplate = true
            asset.size = NSSize(width: 16, height: 16)
            image = asset
        } else {
            let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            let symbol = NSImage(
                systemSymbolName: "mic",
                accessibilityDescription: model.settings.texts.historyTitle
            )?.withSymbolConfiguration(configuration)
            symbol?.isTemplate = true
            symbol?.size = NSSize(width: 16, height: 16)
            image = symbol
        }
        button.image = image
        button.imageScaling = .scaleNone
        button.imagePosition = .imageOnly
        button.toolTip = model.settings.texts.historyTitle
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp])
        button.setAccessibilityIdentifier("status.mic")
        updateStatusButton(for: model.startFailure)
    }

    /// The menu bar icon exposes the latest start failure through VoiceOver
    /// and its tooltip without activating the app or moving keyboard focus.
    private func updateStatusButton(for failure: DictationStartFailure?) {
        guard let button = statusItem?.button else { return }
        let title = model.settings.texts.historyTitle
        if let failure {
            let message = model.settings.texts.startFailureMessage(failure)
            button.toolTip = message
            button.setAccessibilityLabel(message)
            button.setAccessibilityHelp(message)
        } else {
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.setAccessibilityHelp(title)
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        togglePopover()
    }

    func togglePopover() {
        if popoverHost.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    func showPopover() {
        let button = statusItem?.button
        state.prepareForPresentation()

        let visibleHeight = button?.window?.screen?.visibleFrame.height
            ?? NSScreen.main?.visibleFrame.height
            ?? 900
        let entries = state.visibleEntries
        let height = HistoryMenuMetrics.contentHeight(
            entryCount: entries.count,
            availableHeight: visibleHeight
        )
        let root = HistoryPopoverView(
            state: state,
            availableHeight: visibleHeight,
            onClose: { [weak self] in self?.closePopover() },
            showsBackground: false
        )
        let controller = NSHostingController(rootView: root)
        popoverHost.show(
            button: button,
            content: controller,
            size: NSSize(width: HistoryMenuMetrics.width, height: height)
        )
        setHighlight(popoverHost.isShown)
    }

    func closePopover() {
        popoverHost.close()
        setHighlight(false)
    }

    func handleEscape() {
        closePopover()
    }

    func handleOutsideClick() {
        closePopover()
    }

    private func setHighlight(_ highlighted: Bool) {
        statusItem?.button?.highlight(highlighted)
    }

    private func updateContentSize() {
        guard popoverHost.isShown else { return }
        let visibleHeight = statusItem?.button?.window?.screen?.visibleFrame.height
            ?? NSScreen.main?.visibleFrame.height
            ?? 900
        let entries = state.visibleEntries
        let height = HistoryMenuMetrics.contentHeight(
            entryCount: entries.count,
            availableHeight: visibleHeight
        )
        if let hosting = (popoverHost as? SystemStatusPopoverHost) {
            hosting.updateContentSize(NSSize(width: HistoryMenuMetrics.width, height: height))
        }
    }
}
