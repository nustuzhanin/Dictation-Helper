//
//  SettingsAndSpeechScenarioTests.swift
//  dictation helperTests
//
//  Automated G01–G09, A01–A06 and R01–R08 scenarios from the v3 plan.
//  System-facing collaborators are fakes; speech statistics use the W7/H12
//  fixtures and a manual calendar/clock.
//

import AppKit
import Carbon
import Foundation
import SwiftUI
import Testing
import UserNotifications
@testable import Dictation_Helper

@MainActor
final class FakeNotificationCenterClient: SpeechNotificationCenterClient {
    var authorization: SpeechReportAuthorization = .authorized
    var requestResult: SpeechReportAuthorization = .authorized
    private(set) var requests: [String: UNNotificationRequest] = [:]
    private(set) var addedRequests: [UNNotificationRequest] = []
    private(set) var removedIdentifierBatches: [[String]] = []
    private(set) var openedSettingsCount = 0
    private(set) var authorizationRequestCount = 0

    func seedForeignRequest(_ identifier: String, hour: Int = 9) {
        let content = UNMutableNotificationContent()
        content.title = "Other"
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: hour, minute: 15),
            repeats: true
        )
        requests[identifier] = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    func notificationAuthorizationStatus() async -> SpeechReportAuthorization {
        authorization
    }

    func requestNotificationAuthorization() async -> SpeechReportAuthorization {
        authorizationRequestCount += 1
        authorization = requestResult
        return requestResult
    }

    func add(_ request: UNNotificationRequest) async throws {
        requests[request.identifier] = request
        addedRequests.append(request)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        removedIdentifierBatches.append(identifiers)
        for identifier in identifiers {
            requests.removeValue(forKey: identifier)
        }
    }

    func openNotificationSettings() {
        openedSettingsCount += 1
    }
}

@MainActor
@Suite("UI v3 settings and speech scenarios")
struct SettingsAndSpeechScenarioTests {
    private let cal = UIv3Fixtures.moscowCalendar()

    private func makeModel(
        _ configure: (TestEnvironment) -> Void = { _ in }
    ) -> (DictationModel, TestEnvironment) {
        let env = TestEnvironment()
        env.routePasteTarget()
        configure(env)
        let model = DictationModel(environment: env.environment)
        return (model, env)
    }

    private func stringWidth(_ text: String, fontSize: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: weight),
        ]
        return NSAttributedString(string: text, attributes: attributes).size().width
    }

    // MARK: G01–G09

    @Test("G01 Вход")
    func g01Entry() {
        let (model, env) = makeModel()
        let manager = SettingsWindowManager()
        let controller = manager.prepare(model: model)
        let second = manager.prepare(model: model)
        #expect(controller === second)
        #expect(manager.windowCount == 1)
        #expect(controller.window?.frame.size == CGSize(width: 520, height: 560))
        #expect(controller.window?.title == "Dictation settings")
        #expect(controller.settingsModel.tab == .general)
        #expect(SettingsContentCatalog.generalGroupCount == 3)
        #expect(SettingsContentCatalog.generalRowCount == 8)
        #expect(SettingsContentCatalog.generalRows.count == 8)
        #expect(SettingsContentCatalog.generalGroups.count == 3)
        #expect(SettingsTab.allCases.count == 3)
        _ = env
    }

    @Test("G02 Переходы")
    func g02Transitions() {
        let (model, env) = makeModel()
        env.settings.interfaceLanguage = .ru
        let manager = SettingsWindowManager()
        let controller = manager.prepare(model: model)
        let state = controller.settingsModel
        #expect(controller.window?.frame.size == CGSize(width: 520, height: 560))
        let frameBefore = controller.window?.frame
        let testButtonFrame = CGRect(
            x: SettingsLayout.horizontalPadding,
            y: SettingsLayout.windowSize.height - SettingsLayout.footerHeight
                + (SettingsLayout.footerHeight - SettingsLayout.footerButtonSize.height) / 2,
            width: SettingsLayout.footerButtonSize.width,
            height: SettingsLayout.footerButtonSize.height
        )
        let versionRightEdge = SettingsLayout.windowSize.width - SettingsLayout.horizontalPadding
        let tabsCGRect = CGRect(
            x: (SettingsLayout.windowSize.width - SettingsLayout.tabPickerSize.width) / 2,
            y: SettingsLayout.tabPickerTop,
            width: SettingsLayout.tabPickerSize.width,
            height: SettingsLayout.tabPickerSize.height
        )
        #expect(tabsCGRect.origin.x == 97)
        #expect(tabsCGRect.origin.y == 46)
        #expect(SettingsLayout.formTop == 92)
        #expect(SettingsLayout.formBottom == 508)
        #expect(SettingsLayout.footerHeight == 52)
        #expect(SettingsLayout.tabFadeDuration <= 0.15)

        for tab in [SettingsTab.advanced, .speech, .general] {
            state.selectTab(tab)
            #expect(state.tab == tab)
            #expect(SettingsTab.allCases.filter { $0 == state.tab }.count == 1)
            #expect(controller.window?.frame == frameBefore)
            #expect(controller.window?.frame.size == CGSize(width: 520, height: 560))
            #expect(testButtonFrame.width == 166)
            #expect(versionRightEdge == 500)
        }
    }

    @Test("G03 Сочетание")
    func g03Shortcut() {
        let (model, env) = makeModel()
        env.settings.interfaceLanguage = .ru
        let state = SettingsModel(model: model)
        let original = env.settings.hotkey
        #expect(original == .default)

        state.toggleHotkeyCapture()
        #expect(state.isRecordingHotkey)
        env.hotkey.registrationSucceeds = false
        let rejected = Hotkey(modifierFlags: UInt64(optionKey | shiftKey), keyCode: 0)
        #expect(state.captureHotkey(rejected) == false)
        #expect(env.settings.hotkey == original)
        #expect(state.hotkeyFeedback == state.texts.hotkeyFailedFeedback)
        #expect(!state.isRecordingHotkey)

        state.toggleHotkeyCapture()
        env.hotkey.registrationSucceeds = true
        let accepted = Hotkey(modifierFlags: UInt64(optionKey | shiftKey), keyCode: 1)
        #expect(state.captureHotkey(accepted))
        #expect(env.settings.hotkey == accepted)
        #expect(env.hotkey.reconfiguredHotkeys.last == accepted)
        #expect(state.hotkeyFeedback == state.texts.hotkeySavedFeedback)

        // Closing and reopening Settings keeps the persisted shortcut.
        let reopenedState = SettingsModel(model: model)
        #expect(reopenedState.settings.hotkey == accepted)
        #expect(reopenedState.settings.hotkey.displayParts(in: .ru).contains { $0.contains("⇧") })

        // The onboarding uses the same AppSettings value.
        let setup = SetupModel(model: model, isDemo: false, onComplete: {}, onClose: {})
        #expect(Set(setup.hotkeyParts) == Set(accepted.displayParts(in: .ru)))
        #expect(setup.hotkeyParts != original.displayParts(in: .ru))

        // Reload from disk to prove persistence across restart.
        let reloaded = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
        #expect(reloaded.hotkey == accepted)
    }

    @Test("G04 Потеря устройства")
    func g04DeviceLoss() async {
        let (model, env) = makeModel()
        let builtIn = AudioInputDevice(id: "built-in-id", audioDeviceID: 1, name: "USB Mic", isBuiltIn: true)
        let second = AudioInputDevice(id: "second-id", audioDeviceID: 2, name: "USB Mic", isBuiltIn: false)
        env.audioDevices.devices = [builtIn, second]
        model.refreshAudioInputDevices()
        env.settings.audioInputDeviceUID = second.id
        #expect(model.audioInputDevices.map(\.id) == ["built-in-id", "second-id"])

        // The chosen device disappears, then returns.
        env.audioDevices.devices = [builtIn]
        model.refreshAudioInputDevices()
        #expect(model.audioInputDevices.map(\.id) == ["built-in-id"])
        #expect(env.settings.audioInputDeviceUID == "second-id")
        await model.startRecording()
        #expect(model.state.isError)
        #expect(env.recorder.startCount == 0)
        #expect(env.settings.audioInputDeviceUID == "second-id")

        env.audioDevices.devices = [builtIn, second]
        model.refreshAudioInputDevices()
        env.settings.selectedModelID = MLXModelCatalog.appleID
        // Reset error state by starting a fresh session.
        model.cancelRecording()
        await model.startRecording()
        #expect(env.recorder.lastDevice?.id == "second-id")
        model.cancelRecording()
        await settle()
    }

    @Test("G05 Модель и языки")
    func g05ModelAndLanguages() async {
        let installed = InstalledMLXModel(
            descriptor: .gigaAM,
            installedRevision: MLXModelCatalog.gigaAM.revision ?? "",
            installedBytes: 486_294_643,
            installedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let (model, env) = makeModel { env in
            env.settings.interfaceLanguage = .ru
            env.settings.localeIdentifier = "ru-RU"
            env.settings.selectedModelID = MLXModelCatalog.appleID
            env.modelLibraryBox.library = MLXModelLibrary(installedOverride: [installed])
            env.mlxLoader.result = .success(FakeMLXSpeechModel())
        }
        #expect(model.installedModels.map(\.descriptor.id) == [MLXModelCatalog.gigaAMID])
        let state = SettingsModel(model: model)
        #expect(state.availableModels.map(\.id).contains(MLXModelCatalog.gigaAMID))
        #expect(state.modelLabel(for: .gigaAM) == "GigaAM v4")
        #expect(state.languageSummary == "Русский")
        env.settings.selectedModelID = MLXModelCatalog.gigaAMID
        await settle()
        for _ in 0..<500 where model.usesSystemSpeechRecognition {
            await Task.yield()
        }
        #expect(model.selectedDescriptor.id == MLXModelCatalog.gigaAMID)
        #expect(state.languageSummary == "Русский + английский")

        // One management window, reused when opened again.
        let libraryManager = ModelLibraryWindowManager()
        let first = libraryManager.prepare(model: model)
        let second = libraryManager.prepare(model: model)
        #expect(first === second)
        #expect(libraryManager.windowCount == 1)

        var libraryNotifications = 0
        let token = NotificationCenter.default.addObserver(
            forName: .dictationShowModelLibrary,
            object: nil,
            queue: .main
        ) { _ in libraryNotifications += 1 }
        model.showModelLibrary()
        await settle()
        NotificationCenter.default.removeObserver(token)
        #expect(libraryNotifications == 1)
    }

    @Test("G06 Локализация")
    func g06Localization() {
        let installed = InstalledMLXModel(
            descriptor: .gigaAM,
            installedRevision: "rev",
            installedBytes: 486_294_643,
            installedAt: Date()
        )
        let (model, env) = makeModel { env in
            env.settings.interfaceLanguage = .ru
            env.settings.localeIdentifier = "ru-RU"
            env.settings.selectedModelID = MLXModelCatalog.gigaAMID
            env.modelLibraryBox.library = MLXModelLibrary(installedOverride: [installed])
        }
        env.settings.interfaceLanguage = .en
        let reloadedSettings = AppSettings(defaults: env.defaults, preferredLanguage: "ru-RU")
        #expect(reloadedSettings.interfaceLanguage == .en)
        #expect(reloadedSettings.selectedModelID == MLXModelCatalog.gigaAMID)
        #expect(reloadedSettings.localeIdentifier == "ru-RU")
        #expect(model.selectedDescriptor.id == MLXModelCatalog.gigaAMID)
        #expect(model.selectedDescriptor.supportedLanguages == ["ru", "en"])

        // Buttons keep their labels readable in both localizations.
        for language in InterfaceLanguage.allCases {
            let texts = Texts(language: language)
            #expect(stringWidth(texts.testDictationAction, fontSize: 13) <= SettingsLayout.footerButtonSize.width)
            #expect(stringWidth(texts.quitAction, fontSize: 13) <= SettingsLayout.quitButtonSize.width)
            #expect(stringWidth(texts.speechEnabledLabel, fontSize: 13) + 24 <= SettingsLayout.formWidth - 2 * SettingsLayout.groupPadding)
            #expect(stringWidth(texts.generalTab, fontSize: 13) <= SettingsTab.general.width)
            #expect(stringWidth(texts.advancedTab, fontSize: 13) <= SettingsTab.advanced.width)
            #expect(stringWidth(texts.speechTabTitle, fontSize: 13) <= SettingsTab.speech.width)
            #expect(stringWidth(texts.setupChangeShortcut, fontSize: 13) <= 360)
            #expect(stringWidth(texts.setupSkip, fontSize: 13) <= 160)
        }
    }

    @Test("G07 Вставка")
    func g07Paste() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "Старое"
            env.settings.autoPaste = true
            env.settings.restoreClipboard = true
            env.recorder.stopResult = .success("Новое")
            env.paste.confirmationResult = .confirmed
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.paste.pasteCount == 1)
        #expect(env.clipboard.setTexts == ["Новое"])
        #expect(env.clipboard.capturedCount == 1)
        #expect(env.clock.sleeps == [1_200])
        #expect(env.clipboard.restoreCount == 1)
        #expect(env.clipboard.currentText == "Старое")
        #expect(model.state == .pasted)
    }

    @Test("G08 Копирование")
    func g08CopyMode() async {
        let (model, env) = makeModel { env in
            env.settings.autoPaste = false
            env.settings.restoreClipboard = true
            env.recorder.stopResult = .success("Новое")
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.currentText == "Новое")
        #expect(env.clipboard.restoreCount == 0)
        #expect(env.settings.restoreClipboard == true)
        #expect(model.state.isCopied)

        // Turning auto paste back on keeps the saved restore preference.
        env.settings.autoPaste = true
        #expect(env.settings.restoreClipboard == true)
        env.clipboard.currentText = "Старое"
        env.recorder.stopResult = .success("Ещё")
        env.paste.confirmationResult = .confirmed
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(env.paste.pasteCount == 1)
        #expect(env.clipboard.currentText == "Старое")
    }

    @Test("G09 Проверка")
    func g09TestDictationFromAllTabs() async {
        let (model, env) = makeModel { env in
            env.settings.interfaceLanguage = .ru
        }
        let state = SettingsModel(model: model, version: "2.4.1 (19)")
        #expect(state.versionLabel == "Версия 2.4.1 (19)")
        for (index, tab) in SettingsTab.allCases.enumerated() {
            state.selectTab(tab)
            #expect(state.versionLabel == "Версия 2.4.1 (19)")
            env.recorder.stopResult = .success("Проба \(index + 1)")
            await state.performPrimaryActionNow()
            #expect(model.state == .recording)
            #expect(env.settings.hotkey == Hotkey.default)
            await model.stopRecording()
            #expect(model.testDictationResult == .saved)
            #expect(model.state == .idle)
        }
        #expect(env.recorder.startCount == 3)
        #expect(env.paste.pasteCount == 0)
        #expect(env.history.entries.count == 3)
    }

    // MARK: A01–A06

    @Test("Model library window closes from its shared close path")
    func modelLibraryCloseDismissesWindow() {
        let (model, _) = makeModel()
        #expect(ModelLibraryView.windowSize == CGSize(width: 600, height: 500))
        let manager = ModelLibraryWindowManager()
        let controller = manager.prepare(model: model)
        #expect(manager.windowCount == 1)
        #expect(controller.window?.frame.size == CGSize(width: 600, height: 500))

        controller.requestClose()
        #expect(manager.windowCount == 0)
        #expect(controller.window?.isVisible == false)

        let reopened = manager.prepare(model: model)
        #expect(reopened !== controller)
        #expect(manager.windowCount == 1)
        reopened.requestClose()
        #expect(manager.windowCount == 0)
    }

    @Test("A01 Длина")
    func a01ChunkLength() {
        let (model, env) = makeModel { env in
            env.settings.interfaceLanguage = .ru
            env.settings.recognitionSegmentSeconds = 5
        }
        let policy = SegmentLengthPolicy(minimum: 1, maximum: 30, step: 1)
        let state = SettingsModel(model: model, policy: policy)
        #expect(state.chunkLengthText == "5")
        state.incrementChunkLength()
        #expect(state.lastSavedChunkLength == 6)
        #expect(state.chunkLengthText == "6")
        #expect(env.settings.recognitionSegmentSeconds == 6)
        #expect(state.chunkLengthFeedback == nil)

        for invalid in ["0", "31", "текст"] {
            state.chunkLengthText = invalid
            #expect(state.commitChunkLength() == false)
            #expect(state.lastSavedChunkLength == 6)
            #expect(state.chunkLengthText == "6")
            #expect(env.settings.recognitionSegmentSeconds == 6)
            #expect(state.chunkLengthFeedback != nil)
            #expect(state.chunkLengthFeedback?.isEmpty == false)
        }
        let reloaded = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
        #expect(reloaded.recognitionSegmentSeconds == 6)
    }

    @Test("A02 Границы")
    func a02Boundaries() async {
        let (model, env) = makeModel { env in
            env.settings.interfaceLanguage = .ru
            env.settings.recognitionSegmentSeconds = 5
        }
        let policy = SegmentLengthPolicy(minimum: 1, maximum: 30, step: 1)
        let state = SettingsModel(model: model, policy: policy)
        await model.startRecording()
        #expect(model.state == .recording)
        #expect(model.activeSegmentLength == 5)

        state.chunkLengthText = "1"
        #expect(state.commitChunkLength())
        #expect(env.settings.recognitionSegmentSeconds == 1)
        #expect(state.chunkLengthFeedback == nil)
        state.chunkLengthText = "30"
        #expect(state.commitChunkLength())
        #expect(env.settings.recognitionSegmentSeconds == 30)
        #expect(state.chunkLengthFeedback == nil)
        #expect(model.activeSegmentLength == 5)

        model.cancelRecording()
        await settle()
        await model.startRecording()
        #expect(model.activeSegmentLength == 30)
        model.cancelRecording()
        await settle()
    }

    @Test("A03 Справа сверху")
    func a03TopRight() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = DictationOverlayPanel.origin(for: .topRight, in: visible)
        let discLeft = origin.x + DictationStyle.orbOrigin.x
        let discTop = origin.y + DictationStyle.panelSize.height - DictationStyle.orbOrigin.y
        let capsuleRight = origin.x + DictationStyle.capsuleOrigin.x + DictationStyle.maxCapsuleWidth
        #expect(discLeft == 1122)
        #expect(discTop == 884)
        #expect(capsuleRight == 1424)
        #expect(origin.x + DictationStyle.orbOrigin.x - 12 == origin.x)
        // Overflowing line leaves the orb fixed; only capsule text scrolls.
        var overlay = DictationOverlayState()
        let id = UUID()
        overlay.start(id: id, at: 0)
        _ = overlay.updateText(id: id, revision: 1, rawText: "Длинная строка текста", at: 0.1, measure: { _ in 300 })
        let snapshot = overlay.snapshot(at: 0.3, level: 0, measure: { _ in 300 })
        #expect(snapshot.capsuleWidth == 248)
        #expect(DictationStyle.orbOrigin == CGPoint(x: 12, y: 12))
    }

    @Test("A04 Позиции")
    func a04Positions() {
        let visible = NSRect(x: -200, y: 40, width: 1440, height: 900)
        let panelSize = DictationStyle.panelSize
        let (model, env) = makeModel()
        let doorway = DictationOverlayState()

        for position in OverlayPosition.allCases {
            env.settings.overlayPosition = position
            let reloaded = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
            #expect(reloaded.overlayPosition == position)
            let origin = DictationOverlayPanel.origin(for: position, in: visible)
            let group = CGRect(
                x: origin.x + DictationStyle.orbOrigin.x,
                y: origin.y + DictationStyle.orbOrigin.y,
                width: DictationStyle.maxGroupWidth,
                height: panelSize.height - 2 * DictationStyle.canvasPadding
            )
            #expect(group.minX >= visible.minX + DictationStyle.sideEdgeGap - 0.001)
            #expect(group.maxX <= visible.maxX - DictationStyle.sideEdgeGap + 0.001)
            #expect(group.maxY <= visible.maxY - DictationStyle.topEdgeGap + 0.001)
            #expect(group.minY >= visible.minY + DictationStyle.bottomGap - 0.001)
        }
        // One controller owns one panel while switching positions.
        let clock = UITestClock()
        let fakePanel = FakeOverlayPanel()
        let controller = DictationOverlayController(
            panel: fakePanel,
            levelReader: TestAudioLevelReader(),
            scheduler: FakeOverlayScheduler(clock: clock),
            now: { clock.now }
        )
        let session = UUID()
        controller.sessionStarted(session)
        for position in OverlayPosition.allCases {
            controller.setPosition(position)
        }
        #expect(fakePanel.presentCount == 1)
        #expect(fakePanel.positions == Array(OverlayPosition.allCases.dropFirst()))
        #expect(controller.presentation.position == OverlayPosition.allCases.last)
        #expect(controller.activeSessionID == session)
        _ = model
        _ = doorway
    }

    @Test("A05 Разрешения")
    func a05Permissions() async {
        let (model, env) = makeModel { env in
            env.permissions.isAccessibilityTrusted = false
            env.permissions.isMicrophoneAuthorized = true
            env.permissions.shouldRequestMicrophone = false
        }
        let state = SettingsModel(model: model)
        state.refreshPermissions()
        #expect(model.needsAccessibilityPermission)
        #expect(env.permissions.accessibilityPrompts == 0)

        model.openAccessibilitySettings()
        await model.openMicrophoneSettings()
        state.refreshPermissions()
        #expect(env.permissions.openedSettings.filter { $0 == "accessibility" }.count == 1)
        #expect(env.permissions.openedSettings.filter { $0 == "microphone" }.count == 1)
        #expect(env.permissions.accessibilityPrompts == 1)

        // Simulated return from System Settings re-reads state without prompts.
        env.permissions.isAccessibilityTrusted = true
        state.refreshPermissions()
        #expect(!model.needsAccessibilityPermission)
        #expect(env.permissions.accessibilityPrompts == 1)
    }

    @Test("A06 Выход")
    func a06Quit() {
        let (model, env) = makeModel()
        let state = SettingsModel(model: model)
        state.selectTab(.advanced)
        state.quit()
        #expect(env.termination.count == 1)
    }

    // MARK: R01–R08

    @Test("R01 Выключение")
    func r01DisableTracking() async {
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.w7Now },
            speechCalendar: cal,
            speechInitialRecords: UIv3Fixtures.w7Records()
        )
        env.routePasteTarget()
        env.settings.interfaceLanguage = .ru
        env.settings.speechHygieneEnabled = true
        env.settings.speechDailyReportEnabled = true
        env.speechReportNotifier.status = .authorized
        let model = DictationModel(environment: env.environment)
        await model.updateSpeechReportSchedule()
        #expect(env.speechReportNotifier.activeRequests[FakeSpeechReportNotifier.dailyIdentifier] != nil)

        env.settings.speechHygieneEnabled = false
        await model.updateSpeechReportSchedule()
        await settle()
        #expect(env.speechReportNotifier.activeRequests[FakeSpeechReportNotifier.dailyIdentifier] == nil)
        #expect(env.settings.speechDailyReportEnabled)
        #expect(env.speechHygiene.records.count == 8)

        env.recorder.stopResult = .success("ну вот, новая диктовка")
        await model.setHotkeyPressed(true)
        env.recorder.partialHandler?("ну вот")
        await model.setHotkeyPressed(false)
        #expect(env.speechHygiene.records.count == 8)
        #expect(model.history.entries.first?.text == "ну вот, новая диктовка")
        #expect(model.state == .pasted)
        #expect(env.statusIndicator.fillerAlerts == 0)
        #expect(env.speechReportNotifier.foreignRequests["other-notification"] != nil)
    }

    @Test("R02 Цель")
    func r02Goal() async {
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.w7Now },
            speechCalendar: cal,
            speechInitialRecords: UIv3Fixtures.w7Records()
        )
        env.routePasteTarget()
        env.settings.interfaceLanguage = .ru
        env.settings.speechGoalRate = 3.0
        let model = DictationModel(environment: env.environment)
        let state = SpeechStatisticsModel(model: model, calendar: cal)
        await state.reload().value
        let initial = state.statistics
        #expect(initial?.wordCount == 1030)
        #expect(initial?.fillerCount == 34)
        #expect(state.statistics?.chartScale.goal == 3.0)

        env.settings.speechGoalRate = 2.5
        let task = state.reload()
        await task.value
        let updated = state.statistics
        #expect(updated?.wordCount == 1030)
        #expect(updated?.fillerCount == 34)
        #expect(updated?.chartScale.goal == 2.5)
        #expect(abs((updated?.chartScale.goalFraction ?? 0) - 2.5 / (updated?.chartScale.upperBound ?? 1)) < 0.0001)
        #expect(Texts(language: .ru).speechGoalValue(2.5) == "2,5 на 100 слов")

        let reloaded = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
        #expect(reloaded.speechGoalRate == 2.5)
        #expect(env.speechHygiene.records.map(\.wordCount).reduce(0, +) == 2030)
    }

    @Test("R03 Пульс")
    func r03Pulse() throws {
        var state = DictationOverlayState()
        let id = UUID()
        let measure: (String) -> CGFloat = { _ in 100 }
        state.start(id: id, at: 100, measure: measure)
        _ = state.updateText(id: id, revision: 1, rawText: "План на завтра", at: 100.05, measure: measure)
        let before = state.snapshot(at: 100.2, level: 0.5, measure: measure)

        let firstPulse = state.flashFiller(at: 100.2, segmentID: 7)
        #expect(firstPulse)
        // Repeats at 100 ms and 700 ms for the same segment do not restart.
        let repeatAt100 = state.flashFiller(at: 100.3, segmentID: 7)
        let repeatAt700 = state.flashFiller(at: 100.9, segmentID: 7)
        #expect(!repeatAt100)
        #expect(!repeatAt700)
        #expect(state.lastFillerPulseAt == 100.2)

        let at80 = state.snapshot(at: 100.28, level: 0.5, measure: measure)
        #expect(abs(at80.fillerPulse - 1.0) < 0.02)
        #expect(at80.displayedText == before.displayedText)
        #expect(at80.capsuleWidth == before.capsuleWidth)
        #expect(at80.capsuleOffset == before.capsuleOffset)
        #expect(at80.caretX == before.caretX)
        #expect(DictationStyle.fillerPulseLineWidth == 1.5)

        let restored = state.snapshot(at: 100.5, level: 0.5, measure: measure)
        #expect(abs(restored.fillerPulse) < 0.001)
        // A different segment inside the 600 ms window is also ignored.
        _ = state.flashFiller(at: 100.6, segmentID: 8)
        #expect(state.lastFillerPulseAt == 100.2)
        // After 600 ms a new unique segment can pulse again.
        let laterSegment = state.flashFiller(at: 100.8, segmentID: 8)
        #expect(laterSegment)
        // The pulse belongs to the text capsule, not the orb.
        #expect(restored.displayedText == "План на завтра")

        // Reduce Motion uses a static 300 ms highlight on the capsule.
        var reduced = DictationOverlayState()
        reduced.start(id: id, at: 100, measure: measure)
        _ = reduced.updateText(id: id, revision: 1, rawText: "План", at: 100.05, measure: measure)
        _ = reduced.flashFiller(at: 100.2, segmentID: 1)
        #expect(reduced.snapshot(at: 100.32, level: 0, reduceMotion: true, measure: measure).fillerPulse == 1)
        #expect(reduced.snapshot(at: 100.5, level: 0, reduceMotion: true, measure: measure).fillerPulse == 0)

        // Controller forwards the pulse and renders the red capsule highlight;
        // the orb rim stays unchanged.
        let clock = UITestClock()
        let controller = DictationOverlayController(
            panel: FakeOverlayPanel(),
            levelReader: TestAudioLevelReader(),
            scheduler: FakeOverlayScheduler(clock: clock),
            now: { clock.now }
        )
        let session = UUID()
        controller.sessionStarted(session)
        controller.textUpdated(session, revision: 1, text: "План")
        clock.advance(0.2)
        controller.flashFillerAlert(segmentID: 1)
        clock.advance(0.08)
        let live = controller.presentation.renderSnapshot(reduceMotion: false)
        #expect(live.fillerPulse > 0.95)

        let renderer = ImageRenderer(
            content: DictationOverlayRootView(presentation: controller.presentation)
                .frame(width: DictationStyle.panelSize.width, height: DictationStyle.panelSize.height)
                .background(Color.black)
        )
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))

        // Orb center is at (34, 34) pt = (68, 68) px; its right rim is around
        // x=112 px. The orb must not receive the red filler contour.
        var foundOrbRedRim = false
        for x in 106...116 {
            for y in 54...82 {
                if let pixel = rep.colorAt(x: x, y: y),
                   pixel.redComponent > pixel.greenComponent + 0.15,
                   pixel.redComponent > pixel.blueComponent + 0.15,
                   pixel.redComponent > 0.35 {
                    foundOrbRedRim = true
                }
            }
        }
        #expect(!foundOrbRedRim)

        // Capsule is at (66, 19) pt and spans y=38...98 px at 2x. Scan its
        // top border band for the red capsule highlight.
        var foundCapsuleRed = false
        for x in 140...360 {
            for y in 34...46 {
                if let pixel = rep.colorAt(x: x, y: y),
                   pixel.redComponent > pixel.greenComponent + 0.15,
                   pixel.redComponent > pixel.blueComponent + 0.15,
                   pixel.redComponent > 0.35 {
                    foundCapsuleRed = true
                }
            }
        }
        #expect(foundCapsuleRed)

        clock.advance(0.1)
        controller.flashFillerAlert(segmentID: 1)
        #expect(controller.presentation.state.lastFillerPulseAt == 100.2)
    }

    @Test("R04 Отключённый сигнал")
    func r04DisabledPulse() async {
        let (model, env) = makeModel { env in
            env.settings.speechHygieneEnabled = false
            env.recorder.stopResult = .success("ну вот чистое вхождение")
        }
        await model.setHotkeyPressed(true)
        env.recorder.partialHandler?("ну вот")
        await model.setHotkeyPressed(false)
        #expect(env.speechHygiene.records.isEmpty)
        #expect(env.statusIndicator.fillerAlerts == 0)
        #expect(env.statusIndicator.highlightEvents.allSatisfy { $0.highlights.isEmpty })
    }

    @Test("R05 Расписание")
    func r05Schedule() async throws {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.speechReportNotifier.status = .authorized
        env.speechReportNotifier.foreignRequests = [:]
        let model = DictationModel(environment: env.environment)
        env.settings.speechDailyReportEnabled = true
        env.settings.speechDailyReportHour = 20
        env.settings.speechDailyReportMinute = 0
        await model.updateSpeechReportSchedule()
        #expect(env.speechReportNotifier.activeRequests[FakeSpeechReportNotifier.dailyIdentifier]?.hour == 20)
        #expect(env.speechReportNotifier.activeRequests.count == 1)

        env.settings.speechDailyReportHour = 19
        env.settings.speechDailyReportMinute = 30
        await model.updateSpeechReportSchedule()
        let active = env.speechReportNotifier.activeRequests
        #expect(active.count == 1)
        #expect(active[FakeSpeechReportNotifier.dailyIdentifier]?.hour == 19)
        #expect(active[FakeSpeechReportNotifier.dailyIdentifier]?.minute == 30)
        #expect(env.speechReportNotifier.scheduledReports.count == 1)

        // Restart: preferences persist and the real notifier keeps one
        // repeating request with a fixed identifier.
        let reloaded = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
        #expect(reloaded.speechDailyReportEnabled)
        #expect(reloaded.speechDailyReportHour == 19)
        #expect(reloaded.speechDailyReportMinute == 30)

        let client = FakeNotificationCenterClient()
        let notifier = SystemSpeechReportNotifier(client: client)
        try await notifier.scheduleDailyReport(hour: 20, minute: 0, title: "T", body: "B")
        try await notifier.scheduleDailyReport(hour: reloaded.speechDailyReportHour, minute: reloaded.speechDailyReportMinute, title: "T", body: "B")
        #expect(client.requests.keys.sorted() == [SystemSpeechReportNotifier.dailyReportIdentifier])
        let request = try #require(client.requests[SystemSpeechReportNotifier.dailyReportIdentifier])
        let trigger = request.trigger as? UNCalendarNotificationTrigger
        #expect(trigger?.repeats == true)
        #expect(trigger?.dateComponents.hour == 19)
        #expect(trigger?.dateComponents.minute == 30)
        #expect(client.removedIdentifierBatches.count == 2)
        #expect(client.removedIdentifierBatches.allSatisfy { $0 == [SystemSpeechReportNotifier.dailyReportIdentifier] })
    }

    @Test("R06 Нет разрешения")
    func r06Denied() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.speechReportNotifier.status = .denied
        env.speechReportNotifier.foreignRequests = [:]
        let model = DictationModel(environment: env.environment)
        env.settings.speechDailyReportEnabled = true
        await model.updateSpeechReportSchedule()
        await settle()

        #expect(model.speechReportAuthorization == .denied)
        #expect(model.speechReportPermissionDenied)
        #expect(!env.settings.speechDailyReportEnabled)
        #expect(env.speechReportNotifier.activeRequests.isEmpty)
        #expect(env.speechReportNotifier.scheduledReports.isEmpty)
        #expect(!model.settings.texts.speechReportDenied.isEmpty)
    }

    @Test("R07 Повторное открытие")
    func r07Reopen() {
        let (model, _) = makeModel()
        let manager = SpeechStatsWindowManager()
        let first = manager.prepare(model: model)
        let second = manager.prepare(model: model)
        #expect(first === second)
        #expect(manager.windowCount == 1)
        #expect(first.window === second.window)
        manager.present(model: model)
        #expect(manager.windowCount == 1)
        #expect(manager.controller === first)
    }

    @Test("R08 Чужие уведомления")
    func r08ForeignNotifications() async throws {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.speechDailyReportHour = 19
        env.settings.speechDailyReportMinute = 30
        let client = FakeNotificationCenterClient()
        client.seedForeignRequest("other-notification")
        let notifier = SystemSpeechReportNotifier(client: client)
        try await notifier.scheduleDailyReport(hour: 19, minute: 30, title: "T", body: "B")
        #expect(client.requests.keys.sorted() == ["other-notification", SystemSpeechReportNotifier.dailyReportIdentifier])

        notifier.cancelDailyReport()
        #expect(client.requests.keys.sorted() == ["other-notification"])
        #expect(client.removedIdentifierBatches.last == [SystemSpeechReportNotifier.dailyReportIdentifier])

        // Saving time preferences separately from disabling the toggle.
        env.settings.speechDailyReportEnabled = false
        let reloaded = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
        #expect(reloaded.speechDailyReportHour == 19)
        #expect(reloaded.speechDailyReportMinute == 30)
    }
}
