//
//  SetupScenarioTests.swift
//  dictation helperTests
//
//  Automated scenarios S01–S08 from the v3 plan. Uses the existing
//  TestEnvironment fakes plus a manually controlled MLX loader to exercise
//  background progress, failures, retry and model selection races.
//

import Carbon
import Foundation
import Testing
@testable import Dictation_Helper

nonisolated final class ManualMLXLoader: MLXModelLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<any MLXSpeechModel, Error>?
    private var progressHandler: (@Sendable (MLXModelProgress) -> Void)?
    private var loads = 0
    private var waiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []

    var loadCount: Int {
        lock.withLock { loads }
    }

    func waitForLoadCount(atLeast target: Int = 1) async {
        let ready: Bool = lock.withLock {
            if loads >= target { return true }
            return false
        }
        if ready { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var shouldResume = false
            lock.lock()
            if loads >= target {
                shouldResume = true
            } else {
                waiters.append((target, continuation))
            }
            lock.unlock()
            if shouldResume {
                continuation.resume()
            }
        }
    }

    func load(
        configuration: MLXModelConfiguration,
        onProgress: @escaping @Sendable (MLXModelProgress) -> Void
    ) async throws -> any MLXSpeechModel {
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<any MLXSpeechModel, Error>) in
                var waitersToResume: [CheckedContinuation<Void, Never>] = []
                lock.lock()
                loads += 1
                progressHandler = onProgress
                self.continuation = continuation
                var remaining: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
                for waiter in waiters {
                    if loads >= waiter.target {
                        waitersToResume.append(waiter.continuation)
                    } else {
                        remaining.append(waiter)
                    }
                }
                waiters = remaining
                lock.unlock()
                for waiter in waitersToResume {
                    waiter.resume()
                }
            }
        } onCancel: {
            self.finish(.failure(CancellationError()))
        }
    }

    func emit(downloaded: Int64, total: Int64, phase: MLXModelProgress.Phase = .downloading) {
        let handler = lock.withLock { progressHandler }
        handler?(MLXModelProgress(phase: phase, downloadedBytes: downloaded, totalBytes: total))
    }

    func emitPreparing() {
        emit(downloaded: 0, total: 0, phase: .initializing)
    }

    func finish(_ result: Result<any MLXSpeechModel, Error>) {
        let pending = lock.withLock { () -> CheckedContinuation<any MLXSpeechModel, Error>? in
            let value = continuation
            continuation = nil
            return value
        }
        pending?.resume(with: result)
    }
}

@MainActor
@Suite("UI v3 setup scenarios")
struct SetupScenarioTests {

    @Test("S01 Первый запуск")
    func s01FirstLaunch() async {
        let env = TestEnvironment()
        env.settings.hasCompletedOnboarding = false
        env.settings.interfaceLanguage = .ru
        env.settings.selectedModelID = MLXModelCatalog.appleID
        env.routePasteTarget()
        let loader = ManualMLXLoader()
        let model = DictationModel(environment: env.environment(mlxLoader: loader))
        let controller = SetupWindowController(
            model: model,
            isDemo: false,
            onComplete: {},
            onClose: {}
        )
        let setup = controller.setupModel
        let windowIdentity = controller.window.map { ObjectIdentifier($0) }

        #expect(setup.step == 1)
        #expect(setup.hotkeyParts == ["правый ⌥", "/"])
        #expect(Set(textsSamples(.ru)) == Set(["Проверяю диктовку.", "Отправить план встречи."]))

        setup.next()
        #expect(setup.step == 2)
        #expect(setup.selectedDescriptor.id == MLXModelCatalog.appleID)
        #expect(setup.isAppleActive)
        #expect(loader.loadCount == 0)
        #expect(controller.window.map { ObjectIdentifier($0) } == windowIdentity)
        #expect(controller.window?.contentView?.bounds.size == NSSize(width: 560, height: 360))
    }

    @Test("S02 Сочетание")
    func s02Shortcut() {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        let setup = makeSetup(model)

        setup.toggleHotkeyCapture()
        #expect(setup.isCapturingHotkey)
        let oldHotkey = env.settings.hotkey
        let rejected = Hotkey(modifierFlags: UInt64(optionKey | shiftKey), keyCode: 0)
        env.hotkey.registrationSucceeds = false
        setup.captureHotkey(rejected)
        #expect(env.settings.hotkey == oldHotkey)
        #expect(!setup.isCapturingHotkey)
        #expect(setup.hotkeyFeedback == setup.texts.hotkeyFailedFeedback)

        setup.toggleHotkeyCapture()
        env.hotkey.registrationSucceeds = true
        let accepted = Hotkey(modifierFlags: UInt64(optionKey | shiftKey), keyCode: 1)
        setup.captureHotkey(accepted)
        #expect(env.settings.hotkey == accepted)
        #expect(setup.hotkeyParts.contains(where: { $0.contains("⇧") }))
        #expect(setup.hotkeyFeedback == setup.texts.hotkeySavedFeedback)
    }

    @Test("S03 Проба")
    func s03TrialDictation() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.interfaceLanguage = .ru
        env.settings.hasCompletedOnboarding = false
        env.recorder.stopResult = .success("Проверка")
        let model = DictationModel(environment: env.environment)
        let setup = makeSetup(model)
        setup.beginSession()
        defer { setup.endSession() }

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(env.history.entries.map(\.text) == ["Проверка"])
        #expect(env.paste.pasteCount == 0)

        setup.next()
        setup.next()
        #expect(setup.step == 3)
        #expect(env.history.entries.map(\.text) == ["Проверка"])
        #expect(setup.texts.onboardingHistorySamples == [
            "Проверяю диктовку.",
            "Отправить план встречи.",
        ])
    }

    @Test("S04 Фоновая загрузка")
    func s04BackgroundDownload() async {
        let env = TestEnvironment()
        env.settings.interfaceLanguage = .ru
        env.settings.selectedModelID = MLXModelCatalog.appleID
        env.routePasteTarget()
        let loader = ManualMLXLoader()
        let model = DictationModel(environment: env.environment(mlxLoader: loader))
        let setup = makeSetup(model)
        setup.next()
        #expect(setup.step == 2)

        setup.select(.gigaAM)
        await loader.waitForLoadCount()
        #expect(loader.loadCount == 1)
        #expect(setup.isAppleActive)

        loader.emit(downloaded: 42, total: 100)
        await waitUntil { setup.downloadFraction != nil }
        #expect(abs((setup.downloadFraction ?? 0) - 0.42) < 0.001)
        let text = setup.downloadStatusText ?? ""
        #expect(text.contains("42"))

        setup.next()
        #expect(setup.step == 3)
        setup.back()
        #expect(setup.step == 2)
        #expect(loader.loadCount == 1)
        #expect(setup.isAppleActive)

        loader.finish(.success(FakeMLXSpeechModel()))
        await waitUntil { !setup.isAppleActive }
        #expect(setup.isAppleActive == false)
    }

    @Test("S05 Смена модели")
    func s05ModelChangeDuringCapture() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.recorder.stopResult = .success("первая")
        let loader = ManualMLXLoader()
        let model = DictationModel(environment: env.environment(mlxLoader: loader))
        model.settings.selectedModelID = MLXModelCatalog.gigaAMID
        await loader.waitForLoadCount()

        await model.startRecording()
        #expect(model.state == .recording)
        #expect(env.recorder.lastMLXModel == nil)

        loader.finish(.success(FakeMLXSpeechModel()))
        await waitUntil { !model.usesSystemSpeechRecognition }
        #expect(!model.usesSystemSpeechRecognition)
        #expect(env.recorder.lastMLXModel == nil)
        #expect(env.recorder.startCount == 1)

        await model.setHotkeyPressed(false)
        await settle()
        env.recorder.stopResult = .success("вторая")
        await model.startRecording()
        #expect(env.recorder.startCount == 2)
        #expect(env.recorder.lastMLXModel != nil)
        model.cancelRecording()
    }

    @Test("S06 Отмена выбора")
    func s06CancelSelection() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        let loader = ManualMLXLoader()
        let model = DictationModel(environment: env.environment(mlxLoader: loader))
        let setup = makeSetup(model)
        setup.next()
        setup.select(.gigaAM)
        await loader.waitForLoadCount()

        setup.select(.apple)
        #expect(model.selectedDescriptor.isApple)
        loader.finish(.success(FakeMLXSpeechModel()))
        await settle()
        #expect(model.selectedDescriptor.isApple)
        #expect(model.usesSystemSpeechRecognition)

        await model.startRecording()
        #expect(env.recorder.lastMLXModel == nil)
        model.cancelRecording()
    }

    @Test("S07 Сбой загрузки")
    func s07DownloadFailureAndRetry() async {
        let env = TestEnvironment()
        env.settings.interfaceLanguage = .ru
        env.routePasteTarget()
        let loader = ManualMLXLoader()
        let model = DictationModel(environment: env.environment(mlxLoader: loader))
        let setup = makeSetup(model)
        setup.next()
        setup.select(.gigaAM)
        await loader.waitForLoadCount()

        loader.emitPreparing()
        loader.finish(.failure(MLXModelStoreError.httpError(500)))
        await waitUntil { setup.canRetryDownload }
        #expect(setup.canRetryDownload)
        #expect(setup.downloadFailedMessage != nil)
        #expect(setup.isAppleActive)
        setup.next()
        #expect(setup.step == 3)
        setup.back()
        #expect(setup.step == 2)

        setup.retryDownload()
        await loader.waitForLoadCount(atLeast: 2)
        #expect(loader.loadCount == 2)
        setup.next()
        setup.back()
        #expect(setup.step == 2)
        #expect(loader.loadCount == 2)
        loader.finish(.success(FakeMLXSpeechModel()))
        await waitUntil { !setup.isAppleActive }
    }

    @Test("S08 Завершение")
    func s08Completion() {
        enum FinishWay: CaseIterable { case skip1, skip2, skip3, done3 }
        for way in FinishWay.allCases {
            let env = TestEnvironment()
            env.routePasteTarget()
            env.settings.hasCompletedOnboarding = false
            let model = DictationModel(environment: env.environment)
            var completed = 0
            let setup = SetupModel(
                model: model,
                isDemo: false,
                onComplete: { completed += 1 },
                onClose: {}
            )

            switch way {
            case .skip1:
                setup.skip()
            case .skip2:
                setup.next()
                setup.skip()
            case .skip3:
                setup.next()
                setup.next()
                setup.skip()
            case .done3:
                setup.next()
                setup.next()
                setup.next()
            }

            #expect(completed == 1)
            #expect(model.settings.hasCompletedOnboarding)
            let restarted = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
            #expect(restarted.hasCompletedOnboarding)
        }
    }

    private func textsSamples(_ language: InterfaceLanguage) -> [String] {
        Texts(language: language).onboardingHistorySamples
    }

    private func makeSetup(_ model: DictationModel) -> SetupModel {
        SetupModel(model: model, isDemo: false, onComplete: {}, onClose: {})
    }

    private func waitUntil(
        turns: Int = 1000,
        _ condition: @MainActor () -> Bool
    ) async {
        for _ in 0..<turns {
            if condition() { return }
            await Task.yield()
        }
    }
}
