// Dictation Helper. Диагностические тесты диктовки.
// Для запуска добавить в dictation helperTests рядом с Support/TestFakes.swift.
// На проверенной ревизии эти проверки намеренно красные. Системный микрофон,
// буфер, глобальные хоткеи и уведомления не используются.
import AppKit
import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Dictation lifecycle", .serialized)
struct DictationAuditTests {
    private func fixture() -> TestEnvironment {
        let env = TestEnvironment()
        env.modelLibraryBox.library = MLXModelLibrary(installedOverride: [])
        env.routePasteTarget()
        env.settings.autoPaste = true
        env.settings.restoreClipboard = true
        env.clipboard.currentText = "original"
        return env
    }

    @Test("Закрытие настроек останавливает пробную запись")
    func closeDuringTrial() async {
        let env = fixture()
        let model = DictationModel(environment: env.environment)
        let controller = SettingsWindowController(model: model)
        defer { model.cancelRecording() }
        await controller.settingsModel.performPrimaryActionNow()
        #expect(model.state == .recording)
        controller.window?.close()
        await settle(30)
        #expect(model.state != .recording)
        #expect(env.paste.pasteCount == 0)
    }

    @Test("Редактор сочетания не теряет отпускание уже нажатых клавиш")
    func releaseDuringCapture() async {
        let env = fixture()
        let model = DictationModel(environment: env.environment)
        defer { model.cancelRecording() }
        await model.setHotkeyPressed(true)
        model.isHotkeyCaptureActive = true
        await model.setHotkeyPressed(false)
        model.isHotkeyCaptureActive = false
        #expect(!model.isHotkeyPressed)
        #expect(model.state != .recording)
    }

    @Test("Копирование в другой программе во время ожидания сохраняется")
    func externalCopy() async {
        let env = fixture()
        let model = DictationModel(environment: env.environment)
        env.clock.onSleep = { [clipboard = env.clipboard] _ in
            clipboard.currentText = "new"
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(env.paste.pasteCount == 1)
        #expect(env.clipboard.currentText == "new")
    }

    @Test("При потере фокуса до первой вставки буфер не меняется")
    func noWriteNoRestore() async {
        let env = fixture()
        let model = DictationModel(environment: env.environment)
        await model.setHotkeyPressed(true)
        env.workspace.applications[42] = .target(active: false)
        env.clipboard.currentText = "new"
        await model.setHotkeyPressed(false)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.currentText == "new")
    }

    @Test("Отказ буфера не даёт ложного успеха")
    func failedCopy() async {
        let env = fixture()
        env.settings.autoPaste = false
        env.clipboard.setTextSucceeds = false
        let model = DictationModel(environment: env.environment)
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(!model.state.isCopied)
        #expect(env.history.entries.count == 1)
    }

    @Test("O12. Новое нажатие через 50 мс после сохранения результата")
    func immediateRestart() async throws {
        let env = fixture()
        var config = env.environment
        config.clock = SystemClock()
        let model = DictationModel(environment: config)
        defer { model.cancelRecording() }
        await model.setHotkeyPressed(true)
        let release = Task { @MainActor in await model.setHotkeyPressed(false) }
        for _ in 0..<200 where env.history.entries.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!env.history.entries.isEmpty)
        try await Task.sleep(for: .milliseconds(50))
        await model.setHotkeyPressed(true)
        await release.value
        #expect(env.recorder.startCount == 2)
        #expect(model.state == .recording)
    }

    @Test("Позднее разрешение уведомлений не возвращает отключённое напоминание")
    func lateNotificationPermission() async throws {
        let env = fixture()
        env.settings.speechDailyReportEnabled = true
        env.settings.speechHygieneEnabled = true
        let notifier = AuditNotifier()
        var config = env.environment
        config.speechReportNotifier = notifier
        let model = DictationModel(environment: config)
        let pending = Task { @MainActor in await model.updateSpeechReportSchedule() }
        for _ in 0..<200 where notifier.gate == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let gate = try #require(notifier.gate)
        env.settings.speechHygieneEnabled = false
        await model.updateSpeechReportSchedule()
        await settle(30)
        gate.resume(returning: .authorized)
        await pending.value
        await settle(30)
        #expect(!notifier.scheduled)
    }
}

@MainActor
private final class AuditNotifier: SpeechReportNotifying {
    var gate: CheckedContinuation<SpeechReportAuthorization, Never>?
    var scheduled = false
    func authorizationStatus() async -> SpeechReportAuthorization { .notDetermined }
    func requestAuthorization() async -> SpeechReportAuthorization {
        await withCheckedContinuation { gate = $0 }
    }
    func scheduleDailyReport(hour: Int, minute: Int, title: String, body: String) async throws {
        scheduled = true
    }
    func cancelDailyReport() { scheduled = false }
    func openNotificationSettings() {}
}
