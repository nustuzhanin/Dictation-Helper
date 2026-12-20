// Регрессии диктовки.
// Только синтетические данные, без системного буфера, микрофона и отправки клавиш.
import AppKit
import Foundation
import Testing
import AVFoundation
import GigaAMNative
@testable import Dictation_Helper

@MainActor
@Suite("Регрессии диктовки", .serialized)
struct DictationRegressionTests {
    private func fixture() -> TestEnvironment {
        let e = TestEnvironment()
        e.modelLibraryBox.library = MLXModelLibrary(installedOverride: [])
        e.routePasteTarget()
        e.settings.autoPaste = true
        e.settings.restoreClipboard = true
        e.clipboard.currentText = "original"
        return e
    }

    @Test("Ошибка старой ротации не отменяет новую сессию")
    func lateError() async {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        let owner = UUID()
        await m.startTestDictation(ownerID: owner)
        var gate: CheckedContinuation<Void, Never>?
        e.recorder.onRotate = { await withCheckedContinuation { gate = $0 } }
        let old = Task { @MainActor in await m.rotateRecordingSegment() }
        for _ in 0..<100 where gate == nil { try? await Task.sleep(for: .milliseconds(5)) }
        guard let gate else { old.cancel(); Issue.record("Нет ротации A"); return }
        m.cancelRecording(ownedBy: owner)
        await m.setHotkeyPressed(true)
        #expect(m.state == .recording && e.recorder.startCount == 2)
        let before = e.recorder.cancelCount
        e.recorder.rotateResult = .failure(RecordingError.audioConversionFailed)
        gate.resume()
        await old.value
        #expect(m.state == .recording)
        #expect(e.recorder.cancelCount == before)
    }

    @Test("Повтор копирования не мешает отпустить хоткей")
    func retryWhileRecording() async throws {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        e.history.add("previous")
        let item = try #require(e.history.entries.first)
        var stops = 0
        e.recorder.onStop = { stops += 1 }
        await m.setHotkeyPressed(true)
        #expect(m.state == .recording)
        e.clipboard.setTextSucceeds = false
        #expect(!m.copyHistoryEntry(item))
        e.clipboard.setTextSucceeds = true
        _ = m.copyLastTranscript()
        #expect(m.state == .recording)
        await m.setHotkeyPressed(false)
        #expect(stops == 1)
    }

    @Test("Отказ финальной проверки поля блокирует все следующие вставки сессии")
    func focusRejected() async {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        e.paste.confirmationResult = .notSent
        e.recorder.rotateResult = .success("first")
        await m.setHotkeyPressed(true)
        await m.rotateRecordingSegment()
        #expect(e.paste.pasteCount == 0)
        e.paste.confirmationResult = .confirmed
        e.recorder.stopResult = .success("second")
        await m.setHotkeyPressed(false)
        #expect(e.paste.pasteCount == 0)
        #expect(!e.clipboard.setTexts.contains(" second"))
        #expect(e.history.entries.first?.text == "first second")
    }

    @Test("Чужая копия перед самой отправкой исключает Cmd+V и восстановление")
    func externalCopyBeforePost() async {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        e.paste.beforeSend = { [board = e.clipboard] in board.currentText = "external" }
        await m.setHotkeyPressed(true)
        await m.setHotkeyPressed(false)
        await settle()
        #expect(e.paste.pasteCount == 0)
        #expect(e.clipboard.currentText == "external")
        #expect(e.clipboard.restoreCount == 0)
    }

    private final class ConcurrentCopy: Clipboard {
        let board = FakeClipboard()
        var changeCount: Int { board.changeCount }
        func snapshotCurrent() -> ClipboardSnapshot? { board.snapshotCurrent() }
        func writeTransient(_ text: String, ifChangeCountMatches expected: Int) -> ClipboardWriteResult {
            guard expected == changeCount else { return .unchanged }
            board.currentText = nil
            let cleared = board.changeCount
            board.currentText = "external"
            return .failedAfterClear(changeCount: cleared)
        }
        func writeUserText(_ text: String) -> Bool { board.writeUserText(text) }
        func restore(_ snapshot: ClipboardSnapshot, ifChangeCountMatches expected: Int) -> Bool {
            board.restore(snapshot, ifChangeCountMatches: expected)
        }
    }

    @Test("После неудачной записи восстановление не затирает новую чужую копию")
    func clipboardRace() async {
        let e = fixture()
        let c = ConcurrentCopy()
        c.board.currentText = "original"
        var env = e.environment
        env.clipboard = c
        let m = DictationModel(environment: env)
        defer { m.cancelRecording() }
        await m.setHotkeyPressed(true)
        await m.setHotkeyPressed(false)
        #expect(e.paste.pasteCount == 0)
        #expect(c.board.currentText == "external")
        #expect(c.board.restoreCount == 0)
    }

    @Test("После отказа очистки история согласована с диском и доступна для повтора")
    func failedClear() {
        let e = fixture()
        e.history.add("old")
        #expect(e.history.entries.count == 1)
        e.historyKeyProvider.readError = HistoryStoreError.keyUnavailable
        #expect(!e.history.clearAll())
        e.historyKeyProvider.readError = nil
        let disk = e.reloadHistory()
        #expect(disk.entries.count == 1)
        #expect(e.history.entries == disk.entries)
        e.history.add("new")
        #expect(e.reloadHistory().entries.map(\.text) == ["new", "old"])
        #expect(e.history.clearAll())
        for _ in 0..<2 { #expect(e.reloadHistory().entries.isEmpty) }
    }

    @Test("Проба без записи в историю не сообщает об успешном сохранении", arguments: [true, false])
    func unsavedTrial(disabled: Bool) async {
        let e = fixture()
        e.settings.historyEnabled = !disabled
        if !disabled { e.historyKeyProvider.readError = HistoryStoreError.keyUnavailable }
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        await m.startTestDictation(ownerID: UUID())
        await m.stopRecording()
        #expect(e.history.entries.isEmpty)
        #expect(m.testDictationResult == (disabled ? .historyDisabled : .saveFailed))
        if !disabled {
            #expect(m.copyLastTranscript())
            #expect(e.clipboard.currentText == "hello world")
        }
    }

    @Test("Переполнение AudioSink при ротации завершает запись с ошибкой")
    func overflowAtSeam() async throws {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        let sink = RecordingController.AudioSink()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
        buffer.frameLength = 16000
        buffer.floatChannelData?[0].initialize(repeating: 0, count: 16000)
        await m.setHotkeyPressed(true)
        var errors = 0
        let callback = try #require(e.recorder.failureHandler)
        sink.setOverflowHandler {
            errors += 1
            callback(RecordingError.audioQueueOverflow)
        }
        e.recorder.onRotate = {
            sink.beginBuffering()
            for _ in 0..<16 { sink.append(buffer) }
            #expect(!sink.switchTo { _, _ in })
        }
        await m.rotateRecordingSegment()
        e.recorder.onRotate = nil
        await settle(20)
        #expect(errors == 1)
        #expect(e.recorder.cancelCount == 1)
        #expect(e.paste.pasteCount == 0)
        guard case .error = m.state else {
            Issue.record("Переполнение проигнорировано, состояние \(m.state)")
            return
        }
        await m.setHotkeyPressed(false)
        await m.setHotkeyPressed(true)
        #expect(m.state == .recording)
        callback(RecordingError.audioQueueOverflow)
        #expect(m.state == .recording)
    }

    @Test("Отключённая внешняя GigaAM не используется при следующем запуске диктовки")
    func disconnectActiveModel() async throws {
        let e = fixture()
        let external = e.historyDirectory.appendingPathComponent("fake-snapshot")
        let lib = MLXModelLibrary(defaults: e.defaults, gigaAMInstallation: {
            GigaAMInstallation(localDirectory: nil, externalDirectory: external)
        })
        e.modelLibraryBox.library = lib
        e.settings.selectedModelID = MLXModelCatalog.gigaAMID
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        m.prepareMLXModel()
        for _ in 0..<100 where m.usesSystemSpeechRecognition { try? await Task.sleep(for: .milliseconds(5)) }
        try #require(!m.usesSystemSpeechRecognition)
        lib.disconnectGigaAMExternal()
        #expect(m.usesSystemSpeechRecognition)
        await settle(40)
        #expect(!lib.isInstalled(.gigaAM))
        await m.setHotkeyPressed(true)
        #expect(e.recorder.startCount == 1)
        #expect(e.recorder.lastMLXModel == nil)
        await m.setHotkeyPressed(false)
        e.settings.selectedModelID = MLXModelCatalog.gigaAMID
        let restarted = DictationModel(environment: e.environment)
        #expect(restarted.selectedDescriptor.isApple)
        #expect(lib.canReconnectGigaAM)
    }

    @Test("Отказ уменьшения лимита не оставляет в настройках неприменённый лимит")
    func failedLimit() {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        let s = SettingsModel(model: m)
        for id in 1...12 { e.history.add("item-\(id)") }
        e.historyKeyProvider.readError = HistoryStoreError.keyUnavailable
        s.requestHistoryLimit(10)
        s.confirmHistoryLimitChange()
        #expect(e.history.entries.count == 12)
        #expect(e.settings.historyLimit == e.history.limit)
        e.historyKeyProvider.readError = nil
        let reopened = e.reloadHistory(limit: e.settings.historyLimit)
        #expect(reopened.entries.count == 12)
    }

    @Test("Длинная первая гипотеза после анимации оставляет в слое отрисовки только хвост")
    func longInitialHypothesis() {
        var state = DictationOverlayState()
        let id = UUID()
        let text = String(repeating: "абвгд", count: 6000)
        let measure: (String) -> CGFloat = { CGFloat($0.count) * 9 }
        state.start(id: id, at: 100, measure: measure)
        _ = state.updateText(id: id, revision: 1, rawText: text, at: 100.1, measure: measure)
        let frame = state.snapshot(at: 102, level: 0, measure: measure)
        #expect(frame.displayedText.count == text.count)
        #expect(!frame.renderText.isEmpty)
        #expect(text.hasSuffix(frame.renderText))
        // 248 pt при 9 pt на букву. 100 символов покрывают более трёх ширин.
        #expect(frame.renderText.count <= 100)
    }

    @Test("Закрытие настроек отменяет ещё не начавшуюся пробу")
    func closeBeforeStart() async {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        defer { m.cancelRecording() }
        let controller = SettingsWindowController(model: m)
        controller.settingsModel.performPrimaryAction()
        controller.window?.close()
        await settle(40)
        #expect(e.recorder.startCount == 0)
        #expect(e.permissions.microphoneRequests == 0)
        #expect(m.state == .idle)
    }

    @Test("Настройки и первое знакомство показывают реальный результат пробы", arguments: InterfaceLanguage.allCases)
    func trialWindows(language: InterfaceLanguage) async throws {
        let e = fixture()
        e.settings.interfaceLanguage = language
        e.settings.historyEnabled = false
        let m = DictationModel(environment: e.environment)
        let settings = SettingsWindowController(model: m)
        let setup = SetupWindowController(model: m, isDemo: true, onComplete: {}, onClose: {})
        let library = ModelLibraryWindowController(model: m, onClose: {})
        defer {
            settings.window?.close()
            setup.window?.close()
            library.window?.close()
            m.cancelRecording()
        }
        let form = settings.settingsModel
        let onboarding = setup.setupModel
        let controllers: [NSWindowController] = [settings, setup, library]
        for controller in controllers {
            let window = try #require(controller.window)
            let view = try #require(window.contentView)
            view.layoutSubtreeIfNeeded()
            #expect(view.bounds.width > 0 && view.bounds.height > 0)
            #expect(!window.isVisible)
        }
        #expect(settings.window?.frame.size == SettingsLayout.windowSize)
        for tab in SettingsTab.allCases {
            form.selectTab(tab)
            settings.window?.contentView?.layoutSubtreeIfNeeded()
            #expect(form.tab == tab)
        }
        form.selectTab(.general)
        await form.performPrimaryActionNow()
        await form.performPrimaryActionNow()
        #expect(form.feedbackText == e.settings.texts.dictationHistoryDisabledFeedback)
        #expect(onboarding.shortcutMessage() == e.settings.texts.dictationHistoryDisabledFeedback)

        e.settings.historyEnabled = true
        e.historyKeyProvider.readError = HistoryStoreError.keyUnavailable
        await form.performPrimaryActionNow()
        await form.performPrimaryActionNow()
        #expect(onboarding.shortcutMessage() == e.settings.texts.dictationSaveFailedFeedback)
        #expect(m.copyFailureMessage == e.settings.texts.dictationSaveFailedFeedback)
        #expect(form.feedbackText != m.copyFailureMessage)
        #expect(m.copyLastTranscript())
        #expect(m.copyFailureMessage == nil)
        #expect(form.feedbackText == e.settings.texts.dictationSaveFailedFeedback)
    }
}
