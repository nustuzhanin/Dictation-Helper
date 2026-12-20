//
//  HistoryMenuScenarioTests.swift
//  dictation helperTests
//
//  Automated scenarios H01–H09 from the v3 plan. The real status item/popover
//  shell is replaced by a fake host; window presentation is represented by
//  SettingsWindowManager.prepare so tests never cover the desktop with windows.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Dictation_Helper

@MainActor
final class FakeStatusPopoverHost: StatusPopoverPresenting {
    var isShown = false
    var onShow: (() -> Void)?
    var onClose: (() -> Void)?
    private(set) var content: NSViewController?
    private(set) var lastSize: NSSize?

    func show(button: NSStatusBarButton?, content: NSViewController, size: NSSize) {
        self.content = content
        lastSize = size
        isShown = true
        onShow?()
    }

    func close() {
        guard isShown else { return }
        isShown = false
        onClose?()
    }
}

@MainActor
@Suite("UI v3 history menu scenarios")
struct HistoryMenuScenarioTests {

    @Test("H01 Открытие")
    func h01Open() {
        let fixture = makeH12()
        var copied: [DictationEntry] = []
        let state = fixture.state(copy: { entry in
            copied.append(entry)
            return true
        })
        let fakeHost = FakeStatusPopoverHost()
        let controller = StatusMenuController(
            model: fixture.model,
            actions: state.actions,
            installsStatusItem: false,
            popoverHost: fakeHost
        )
        controller.togglePopover()

        #expect(fakeHost.isShown)
        #expect(fakeHost.lastSize?.width == 360)
        #expect(fakeHost.lastSize?.height == 462)
        #expect(HistoryMenuMetrics.naturalHeight(entryCount: 10) == 462)
        #expect(state.visibleEntries.count == 10)
        #expect(state.visibleEntries.map(\.text).prefix(2) == [fixture.d12.text, fixture.d11.text])
        #expect(state.visibleEntries.last?.text == fixture.d03.text)
        #expect(fixture.model.history.entries.count == 12)
        #expect(state.texts.historyTitle == "История диктовок")
        #expect(copied.isEmpty)
        #expect(controller.state.visibleEntries.count == 10)
    }

    @Test("H02 Полный текст")
    func h02FullText() {
        let fixture = makeH12()
        let clock = UITestClock()
        let scheduler = FakeHistoryScheduler(clock: clock)
        var copied: [DictationEntry] = []
        let state = HistoryPopoverModel(
            model: fixture.model,
            actions: HistoryPopoverActions(
                copy: { entry in
                    copied.append(entry)
                    return fixture.model.copyHistoryEntry(entry)
                },
                openSettings: {},
                openAbout: {},
                quit: {},
                openSpeech: {}
            ),
            scheduler: scheduler
        )

        state.copy(fixture.d12)

        #expect(copied == [fixture.d12])
        #expect(fixture.clipboard.currentText == fixture.d12.text)
        #expect(fixture.d12.text.contains("\n"))
        #expect(state.copiedID == fixture.d12.id)
        #expect(state.tooltip(for: fixture.d12) == fixture.d12.text)
        let preview = HistorySearch.plain(fixture.d12.text)
        #expect(!preview.contains("\n"))
        #expect(preview.hasPrefix("План встречи задача"))

        scheduler.advance(by: 0.899)
        #expect(state.copiedID == fixture.d12.id)
        scheduler.advance(by: 0.001)
        #expect(state.copiedID == nil)
    }

    @Test("H03 Удаление")
    func h03Delete() {
        let fixture = makeH12()
        let state = fixture.state()

        let before = state.visibleEntries
        let d09 = before.first { $0.id == fixture.d09.id }
        let d10 = before.first { $0.id == fixture.d10.id }
        #expect(d09?.text == "Повтор")
        #expect(d10?.text == "Повтор")

        state.delete(fixture.d09)

        let after = state.visibleEntries
        #expect(after.count == 10)
        #expect(after.contains(where: { $0.id == fixture.d10.id }))
        #expect(!after.contains(where: { $0.id == fixture.d09.id }))
        #expect(after.last?.id == fixture.d02.id)
        #expect(after.last?.text == fixture.d02.text)
        #expect(fixture.model.history.entries.count == 11)
    }

    @Test("H04 Пустая история")
    func h04EmptyHistory() {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        let state = HistoryPopoverModel(model: model)
        #expect(state.visibleEntries.isEmpty)

        var settingsCount = 0
        var aboutCount = 0
        var quitCount = 0
        let actionState = HistoryPopoverModel(
            model: model,
            actions: HistoryPopoverActions(
                copy: { _ in true },
                openSettings: { settingsCount += 1 },
                openAbout: { aboutCount += 1 },
                quit: { quitCount += 1 },
                openSpeech: {}
            )
        )
        actionState.openSettings()
        actionState.openAbout()
        actionState.quit()
        #expect(settingsCount == 1)
        #expect(aboutCount == 1)
        #expect(quitCount == 1)

        #expect(fakeHostSizeForEmpty() == NSSize(width: 360, height: 190))
        let height = HistoryMenuMetrics.contentHeight(entryCount: 0, availableHeight: 900)
        #expect(height == HistoryMenuMetrics.naturalHeight(entryCount: 0))
        #expect(height == 190)
    }

    @Test("H05 Настройки")
    func h05Settings() {
        let fixture = makeH12()
        let manager = SettingsWindowManager()
        var closeCount = 0
        let fakeHost = FakeStatusPopoverHost()
        let actions = HistoryPopoverActions(
            copy: { _ in true },
            openSettings: { manager.prepare(model: fixture.model) },
            openAbout: {},
            quit: {},
            openSpeech: {}
        )
        let controller = StatusMenuController(
            model: fixture.model,
            actions: actions,
            installsStatusItem: false,
            popoverHost: fakeHost
        )
        // First menu opening and settings click: the view calls
        // state.openSettings() then onClose().
        controller.showPopover()
        #expect(controller.isShown)
        controller.state.openSettings()
        controller.closePopover()
        closeCount += 1
        #expect(!controller.isShown)

        controller.showPopover()
        controller.state.openSettings()
        controller.closePopover()
        closeCount += 1
        #expect(!controller.isShown)
        #expect(closeCount == 2)

        // Manager reuses one window; avoid showing it in a unit test by
        // checking the lazy prepare path as well.
        let first = manager.prepare(model: fixture.model)
        let second = manager.prepare(model: fixture.model)
        #expect(first === second)
        #expect(manager.windowCount == 1)
    }

    @Test("H06 Сведения")
    func h06About() {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        var aboutCount = 0
        var quitCount = 0
        let state = HistoryPopoverModel(
            model: model,
            actions: HistoryPopoverActions(
                copy: { _ in true },
                openSettings: {},
                openAbout: { aboutCount += 1 },
                quit: { quitCount += 1 },
                openSpeech: {}
            )
        )
        state.openAbout()
        #expect(aboutCount == 1)
        #expect(quitCount == 0)
        #expect(AppInfo.displayVersion.contains(AppInfo.shortVersion))
    }

    @Test("H07 Выход")
    func h07Quit() {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        var quitCount = 0
        let state = HistoryPopoverModel(
            model: model,
            actions: HistoryPopoverActions(
                copy: { _ in true },
                openSettings: {},
                openAbout: {},
                quit: { quitCount += 1 },
                openSpeech: {}
            )
        )
        state.quit()
        #expect(quitCount == 1)
        #expect(HistoryMenuShortcuts.quit == KeyboardShortcut("q", modifiers: .command))
        #expect(env.settings.hotkey == Hotkey.default)
        #expect(env.hotkey.reconfiguredHotkeys.isEmpty)
    }

    @Test("H08 Закрытие")
    func h08Close() {
        let fixture = makeH12()
        let fakeHost = FakeStatusPopoverHost()
        let controller = StatusMenuController(
            model: fixture.model,
            actions: fixture.state().actions,
            installsStatusItem: false,
            popoverHost: fakeHost
        )
        let entriesBefore = fixture.model.history.entries

        // Second click closes.
        controller.togglePopover()
        #expect(controller.isShown)
        controller.togglePopover()
        #expect(!controller.isShown)
        #expect(fixture.model.history.entries == entriesBefore)

        // Escape closes.
        controller.togglePopover()
        #expect(controller.isShown)
        controller.handleEscape()
        #expect(!controller.isShown)
        #expect(fixture.model.history.entries == entriesBefore)

        // Outside click (transient close / delegate) closes.
        controller.togglePopover()
        #expect(controller.isShown)
        controller.handleOutsideClick()
        #expect(!controller.isShown)
        #expect(fixture.model.history.entries == entriesBefore)
    }

    @Test("H09 Низкий экран")
    func h09LowScreen() {
        let fixture = makeH12()
        let state = fixture.state()
        let count = state.visibleEntries.count
        #expect(count == 10)
        let available: CGFloat = 500
        let contentHeight = HistoryMenuMetrics.contentHeight(entryCount: count, availableHeight: available)
        let listHeight = HistoryMenuMetrics.listHeight(entryCount: count, availableHeight: available)
        #expect(contentHeight == 400)
        #expect(contentHeight <= 400)
        #expect(listHeight > 0)
        #expect(listHeight < CGFloat(count) * HistoryMenuMetrics.rowHeight)
        let header = HistoryMenuMetrics.headerHeight
        let footer = HistoryMenuMetrics.footerRowHeight * 2 + HistoryMenuMetrics.bottomPadding
        #expect(header + listHeight + footer == contentHeight)
    }

    private func fakeHostSizeForEmpty() -> NSSize {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        let host = FakeStatusPopoverHost()
        let controller = StatusMenuController(
            model: model,
            installsStatusItem: false,
            popoverHost: host
        )
        controller.showPopover()
        return host.lastSize ?? .zero
    }

    // MARK: Fixture H12

    private struct H12Fixture {
        let model: DictationModel
        let clipboard: FakeClipboard
        let d01: DictationEntry
        let d02: DictationEntry
        let d03: DictationEntry
        let d09: DictationEntry
        let d10: DictationEntry
        let d11: DictationEntry
        let d12: DictationEntry

        @MainActor
        func state(copy: ((DictationEntry) -> Bool)? = nil) -> HistoryPopoverModel {
            HistoryPopoverModel(
                model: model,
                actions: HistoryPopoverActions(
                    copy: copy ?? { _ in true },
                    openSettings: {},
                    openAbout: {},
                    quit: {},
                    openSpeech: {}
                ),
                scheduler: FakeHistoryScheduler(clock: UITestClock())
            )
        }
    }

    private func makeH12() -> H12Fixture {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.interfaceLanguage = .ru
        let model = DictationModel(environment: env.environment)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        var entries: [DictationEntry] = []
        for index in 1...12 {
            let text: String
            if index == 12 {
                text = "План встречи\n" + String(repeating: "задача ", count: 80)
            } else if index == 9 || index == 10 {
                text = "Повтор"
            } else {
                text = String(format: "D%02d", index)
            }
            let date = base.addingTimeInterval(Double(index) * 60)
            model.history.add(text, createdAt: date)
            let entry = model.history.entries.first { $0.createdAt == date }!
            entries.append(entry)
        }
        return H12Fixture(
            model: model,
            clipboard: env.clipboard,
            d01: entries[0],
            d02: entries[1],
            d03: entries[2],
            d09: entries[8],
            d10: entries[9],
            d11: entries[10],
            d12: entries[11]
        )
    }
}
