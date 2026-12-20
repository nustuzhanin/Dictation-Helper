//
//  ModelAndPrivacyScenarioTests.swift
//  dictation helperTests
//
//  Acceptance coverage for MOD-01/02/03, HIS-01 settings integration,
//  NTF-01 latest-wins scheduling and LOG-01 privacy invariants.
//

import Foundation
import GigaAMNative
import Testing
@testable import Dictation_Helper

@MainActor
private final class AsyncGate {
    var started = false
    private var continuation: CheckedContinuation<Void, Error>?

    func wait() async throws {
        started = true
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func open() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
private func waitUntil(
    turns: Int = 800,
    _ condition: @MainActor () -> Bool
) async {
    for _ in 0..<turns {
        if condition() { return }
        await Task.yield()
    }
}

@MainActor
@Suite("Models, history and notification stability")
struct ModelAndPrivacyScenarioTests {

    private final class TempDirectory {
        let url: URL
        init() {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("dictation-model-tests-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: MOD-01

    @Test("External GigaAM is disconnectable, persists across restart and reconnects without download")
    func externalGigaAMDisconnectAndReconnect() {
        let defaults = TestDefaults()
        let temp = TempDirectory()
        let external = temp.url.appendingPathComponent("external", isDirectory: true)
        try! FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try! Data("weights".utf8).write(to: external.appendingPathComponent("marker"))

        let provider: () -> GigaAMInstallation = {
            GigaAMInstallation(localDirectory: nil, externalDirectory: external)
        }
        let library = MLXModelLibrary(
            defaults: defaults.defaults,
            gigaAMInstallation: provider,
            deleteGigaAMLocal: { false }
        )
        #expect(library.isInstalled(.gigaAM))
        #expect(library.gigaAMOrigin == .external)
        #expect(!library.canReconnectGigaAM)

        library.disconnectGigaAMExternal()
        #expect(!library.isInstalled(.gigaAM))
        #expect(library.gigaAMOrigin == nil)
        #expect(library.canReconnectGigaAM)

        // A fresh library (next launch) keeps the disconnected preference.
        let reloaded = MLXModelLibrary(
            defaults: defaults.defaults,
            gigaAMInstallation: provider,
            deleteGigaAMLocal: { false }
        )
        #expect(!reloaded.isInstalled(.gigaAM))
        #expect(reloaded.canReconnectGigaAM)
        #expect(FileManager.default.fileExists(atPath: external.appendingPathComponent("marker").path))

        reloaded.reconnectGigaAMExternal()
        #expect(reloaded.isInstalled(.gigaAM))
        #expect(reloaded.gigaAMOrigin == .external)
        #expect(!reloaded.canReconnectGigaAM)
    }

    @Test("Deleting with both copies removes only the local copy and keeps external files intact")
    func deleteBothKeepsExternal() async throws {
        let defaults = TestDefaults()
        let temp = TempDirectory()
        let support = temp.url.appendingPathComponent("Support", isDirectory: true)
        let local = support.appendingPathComponent(
            "DictationHelper/Models/GigaAM-v4/\(GigaAMModelStore.revision)",
            isDirectory: true
        )
        let external = temp.url.appendingPathComponent("External", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: local, withIntermediateDirectories: true)
        try manager.createDirectory(at: external, withIntermediateDirectories: true)
        try Data("local".utf8).write(to: local.appendingPathComponent("local-marker"))
        let externalMarker = external.appendingPathComponent("external-marker")
        try Data("external".utf8).write(to: externalMarker)

        let provider: () -> GigaAMInstallation = {
            GigaAMInstallation(
                localDirectory: manager.fileExists(atPath: local.path) ? local : nil,
                externalDirectory: manager.fileExists(atPath: external.path) ? external : nil
            )
        }
        let library = MLXModelLibrary(
            defaults: defaults.defaults,
            gigaAMInstallation: provider,
            deleteGigaAMLocal: {
                try await GigaAMModelStore.deleteLocalInstallation(applicationSupport: support)
            }
        )
        #expect(library.gigaAMOrigin == .both)
        await library.delete(.gigaAM)

        #expect(!manager.fileExists(atPath: local.path))
        #expect(try Data(contentsOf: externalMarker) == Data("external".utf8))
        #expect(library.lastOperationError == nil)
        #expect(library.busyModelIDs.isEmpty)
        #expect(library.isInstalled(.gigaAM))
        #expect(library.gigaAMOrigin == .external)
        #expect(!Texts(language: .ru).deleteLocalGigaAMMessage.isEmpty)
        #expect(!Texts(language: .en).deleteLocalGigaAMMessage.isEmpty)
    }

    @Test("A filesystem delete failure is shown and never reported as removed")
    func deleteFailureIsReported() async throws {
        let defaults = TestDefaults()
        let temp = TempDirectory()
        let local = temp.url.appendingPathComponent("local", isDirectory: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        final class Failure: LocalizedError { var errorDescription: String? { "disk is read-only" } }
        let library = MLXModelLibrary(
            defaults: defaults.defaults,
            gigaAMInstallation: {
                GigaAMInstallation(localDirectory: local, externalDirectory: nil)
            },
            deleteGigaAMLocal: { throw Failure() }
        )
        #expect(library.isInstalled(.gigaAM))
        await library.delete(.gigaAM)
        #expect(library.lastOperationError != nil)
        #expect(library.busyModelIDs.isEmpty)
        #expect(library.isInstalled(.gigaAM))
        #expect(library.gigaAMOrigin == .local)
        library.clearLastOperationError()
        #expect(library.lastOperationError == nil)
    }

    @Test("Removing the active model switches to Apple and cancels an in-flight load")
    func activeModelRemovalCancelsLoad() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        let loader = ManualMLXLoader()
        env.settings.selectedModelID = MLXModelCatalog.gigaAMID
        let model = DictationModel(environment: env.environment(mlxLoader: loader))
        model.prepareMLXModel()
        await loader.waitForLoadCount()
        #expect(model.selectedDescriptor.id == MLXModelCatalog.gigaAMID)

        await model.prepareForModelRemoval(MLXModelCatalog.gigaAMID)
        #expect(env.settings.selectedModelID == MLXModelCatalog.appleID)
        #expect(model.usesSystemSpeechRecognition)
        #expect(model.selectedDescriptor.isApple)
        if case .idle = model.mlxModelState {
            // Expected after cancellation.
        } else {
            Issue.record("Model state should return to idle after removal")
        }
        await settle()
    }

    // MARK: MOD-03

    @Test("Metal availability checks devices and default device before MLX initialization")
    func metalAvailabilityMatrix() {
        #expect(!MetalAvailabilityCheck.isAvailable(deviceCount: 0, hasDefaultDevice: false))
        #expect(!MetalAvailabilityCheck.isAvailable(deviceCount: 0, hasDefaultDevice: true))
        #expect(!MetalAvailabilityCheck.isAvailable(deviceCount: 1, hasDefaultDevice: false))
        #expect(MetalAvailabilityCheck.isAvailable(deviceCount: 1, hasDefaultDevice: true))
    }

    @Test("Without Metal no loader is called, selection is kept and Apple works; retry succeeds")
    func metalUnavailableFallbackAndRetry() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.metal.isAvailable = false
        env.settings.selectedModelID = MLXModelCatalog.gigaAMID
        let model = DictationModel(environment: env.environment)

        model.prepareMLXModel()
        #expect(env.mlxLoader.loadCount == 0)
        #expect(env.settings.selectedModelID == MLXModelCatalog.gigaAMID)
        #expect(model.usesSystemSpeechRecognition)
        if case .failed(let message) = model.mlxModelState {
            #expect(message == env.settings.texts.errorText(MLXModelStoreError.metalUnavailable))
            #expect(message.contains("Metal"))
        } else {
            Issue.record("Metal failure should be visible in the model state")
        }
        #expect(env.settings.texts.errorText(MLXModelStoreError.metalUnavailable)
            != Texts(language: .ru).errorText(MLXModelStoreError.metalUnavailable))

        // Dictation proceeds with the local Apple recognizer.
        await model.startRecording()
        #expect(model.state == .recording)
        #expect(env.recorder.lastMLXModel == nil)
        model.cancelRecording()
        await settle()

        // Once Metal becomes available the same selection retries successfully.
        env.metal.isAvailable = true
        model.prepareMLXModel()
        await waitUntil {
            if case .ready = model.mlxModelState { return true }
            return false
        }
        if case .ready = model.mlxModelState {
            // Expected.
        } else {
            Issue.record("Model did not become ready after Metal returned")
        }
        #expect(env.mlxLoader.loadCount == 1)
        #expect(!model.usesSystemSpeechRecognition)
    }

    // MARK: HIS-01

    @Test("Disabling history blocks dictation, trial and partial-error writes while paste still works")
    func disabledHistoryNeverWrites() async throws {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.historyEnabled = false
        env.settings.historyLimit = 100
        env.recorder.stopResult = .success("Секретная фраза")
        let model = DictationModel(environment: env.environment)

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(model.state == .pasted)
        #expect(env.paste.pasteCount == 1)
        #expect(env.history.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: env.history.fileURL.path))

        await model.startTestDictation()
        await model.stopRecording()
        #expect(model.testDictationResult == .historyDisabled)
        #expect(env.history.entries.isEmpty)

        // Partial text before an error must not bypass the history switch.
        await model.setHotkeyPressed(true)
        env.recorder.rotateResult = .success("Частичная фраза")
        await model.rotateRecordingSegment()
        env.recorder.failureHandler?(RecordingError.recognitionFailed("ru-RU", NSError(domain: "test", code: 1)))
        await settle()
        #expect(env.history.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: env.history.fileURL.path))
        let reloaded = env.reloadHistory(limit: 100, isEnabled: false)
        #expect(reloaded.entries.isEmpty)
    }

    @Test("Limit reduction asks for confirmation with a count and clear keeps settings intact")
    func historySettingsConfirmationAndClear() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.historyLimit = 100
        let base = Date(timeIntervalSince1970: 3_000)
        for index in 0..<12 {
            env.history.add("entry \(index)", createdAt: base.addingTimeInterval(Double(index)))
        }
        let model = DictationModel(environment: env.environment)
        let state = SettingsModel(model: model)
        env.settings.hotkey = Hotkey(modifierFlags: Hotkey.default.modifierFlags, keyCode: 0)
        env.speechHygiene.record(FillerAnalyzer().analyze("ну вот"))
        let recordsBefore = env.speechHygiene.records.count

        state.requestHistoryLimit(10)
        #expect(state.pendingHistoryLimit == 10)
        #expect(state.pendingHistoryLimitRemovedCount == 2)
        #expect(env.settings.historyLimit == 100)
        #expect(env.history.entries.count == 12)

        state.cancelHistoryLimitChange()
        #expect(state.pendingHistoryLimit == nil)
        #expect(env.history.entries.count == 12)

        state.requestHistoryLimit(30)
        #expect(state.pendingHistoryLimit == nil)
        #expect(env.settings.historyLimit == 30)
        #expect(env.history.entries.count == 12)

        state.requestHistoryLimit(10)
        state.confirmHistoryLimitChange()
        #expect(env.settings.historyLimit == 10)
        #expect(env.history.entries.count == 10)
        let reloadedSettings = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
        #expect(reloadedSettings.historyLimit == 10)
        #expect(env.reloadHistory(limit: 10).entries.count == 10)

        state.requestHistoryClear()
        #expect(state.isShowingHistoryClear)
        state.confirmHistoryClear()
        #expect(env.history.entries.isEmpty)
        #expect(env.reloadHistory(limit: 10).entries.isEmpty)
        #expect(env.settings.hotkey.keyCode == 0)
        #expect(env.speechHygiene.records.count == recordsBefore)
    }

    @Test("New installs default to ten entries; existing profiles keep one hundred")
    func historyDefaults() {
        let fresh = TestDefaults()
        let newSettings = AppSettings(defaults: fresh.defaults, preferredLanguage: "en-US")
        #expect(newSettings.historyLimit == 10)
        #expect(newSettings.historyEnabled)

        let existing = TestDefaults()
        existing.defaults.set(Data("[]".utf8), forKey: "dictationHistory")
        let existingSettings = AppSettings(defaults: existing.defaults, preferredLanguage: "en-US")
        #expect(existingSettings.historyLimit == 100)
    }

    // MARK: NTF-01

    @Test("Add errors clear the toggle, show a message and preserve the chosen time")
    func speechScheduleErrorVisible() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.speechReportNotifier.status = .authorized
        env.speechReportNotifier.scheduleError = NSError(
            domain: "test.notifications",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "add failed"]
        )
        env.settings.speechHygieneEnabled = true
        env.settings.speechDailyReportEnabled = true
        env.settings.speechDailyReportHour = 19
        env.settings.speechDailyReportMinute = 30
        let model = DictationModel(environment: env.environment)
        await model.updateSpeechReportSchedule()
        await settle(30)

        #expect(model.speechReportScheduleError != nil)
        #expect(!env.settings.speechDailyReportEnabled)
        #expect(env.settings.speechDailyReportHour == 19)
        #expect(env.settings.speechDailyReportMinute == 30)
        #expect(env.speechReportNotifier.activeRequests[FakeSpeechReportNotifier.dailyIdentifier] == nil)
        model.dismissSpeechReportScheduleError()
        #expect(model.speechReportScheduleError == nil)
    }

    @Test("Rapid time changes apply only the latest schedule after older add finishes")
    func speechScheduleLatestWins() async {
        let notifier = DelayedSpeechNotifier()
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.speechHygieneEnabled = true
        env.settings.speechDailyReportEnabled = true
        env.settings.speechDailyReportHour = 20
        env.settings.speechDailyReportMinute = 0
        var config = env.environment
        config.speechReportNotifier = notifier
        let model = DictationModel(environment: config)

        let first = Task { @MainActor in await model.updateSpeechReportSchedule() }
        await waitUntil { notifier.pending.contains { $0.hour == 20 } }
        env.settings.speechDailyReportHour = 19
        env.settings.speechDailyReportMinute = 30
        let second = Task { @MainActor in await model.updateSpeechReportSchedule() }
        await settle()
        env.settings.speechDailyReportHour = 8
        env.settings.speechDailyReportMinute = 15
        let third = Task { @MainActor in await model.updateSpeechReportSchedule() }
        await settle()

        notifier.finish(hour: 20, minute: 0, error: nil)
        await waitUntil { notifier.pending.contains { $0.hour == 8 && $0.minute == 15 } }
        notifier.finish(hour: 8, minute: 15, error: nil)
        await first.value
        await second.value
        await third.value
        await settle(20)

        #expect(notifier.finishedAdds == ["20:0", "8:15"])
        #expect(notifier.activeHour == 8)
        #expect(notifier.activeMinute == 15)
        #expect(notifier.activeIdentifier == "speech-hygiene-daily-report")
    }

    @Test("Disabling while an old add is in flight still cancels after that add completes")
    func speechScheduleDisableDuringAdd() async {
        let notifier = DelayedSpeechNotifier()
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.speechHygieneEnabled = true
        env.settings.speechDailyReportEnabled = true
        env.settings.speechDailyReportHour = 20
        var config = env.environment
        config.speechReportNotifier = notifier
        let model = DictationModel(environment: config)

        let first = Task { @MainActor in await model.updateSpeechReportSchedule() }
        await waitUntil { notifier.pending.contains { $0.hour == 20 } }
        env.settings.speechHygieneEnabled = false
        let disable = Task { @MainActor in await model.updateSpeechReportSchedule() }
        await settle()
        notifier.finish(hour: 20, minute: 0, error: nil)
        await first.value
        await disable.value
        await settle(20)

        #expect(notifier.activeIdentifier == nil)
        #expect(env.settings.speechDailyReportEnabled)
        #expect(env.settings.speechDailyReportHour == 20)
    }
}

@MainActor
private final class DelayedSpeechNotifier: SpeechReportNotifying {
    struct Pending {
        let hour: Int
        let minute: Int
        let continuation: CheckedContinuation<Void, Error>
    }

    var pending: [Pending] = []
    var finishedAdds: [String] = []
    var activeIdentifier: String?
    var activeHour: Int?
    var activeMinute: Int?
    var status: SpeechReportAuthorization = .authorized

    func authorizationStatus() async -> SpeechReportAuthorization { status }
    func requestAuthorization() async -> SpeechReportAuthorization { status }

    func scheduleDailyReport(hour: Int, minute: Int, title: String, body: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            pending.append(Pending(hour: hour, minute: minute, continuation: continuation))
        }
    }

    func finish(hour: Int, minute: Int, error: Error?) {
        guard let index = pending.firstIndex(where: { $0.hour == hour && $0.minute == minute }) else {
            Issue.record("No pending add for \(hour):\(minute)")
            return
        }
        let item = pending.remove(at: index)
        if let error {
            item.continuation.resume(throwing: error)
        } else {
            finishedAdds.append("\(hour):\(minute)")
            activeIdentifier = "speech-hygiene-daily-report"
            activeHour = hour
            activeMinute = minute
            item.continuation.resume()
        }
    }

    func cancelDailyReport() {
        activeIdentifier = nil
        activeHour = nil
        activeMinute = nil
    }

    func openNotificationSettings() {}
}
