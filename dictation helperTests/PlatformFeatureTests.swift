//
//  PlatformFeatureTests.swift
//  dictation helperTests
//
//  Contract tests with isolated dependencies.
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Permissions feature acceptance")
struct PermissionFeatureTests {

    @Test("The first Apple dictation asks for microphone, then speech")
    func requestsMicrophoneBeforeSpeech() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.permissions.isMicrophoneAuthorized = false
        env.permissions.shouldRequestMicrophone = true
        env.permissions.isSpeechRecognitionAuthorized = false
        env.permissions.shouldRequestSpeechRecognition = true
        env.hotkey.isRegistered = true
        let model = DictationModel(environment: env.environment)

        await model.startRecording()

        #expect(env.permissions.requestLog == ["microphone", "speech"])
        #expect(model.state == .recording)
        #expect(env.recorder.startCount == 1)

        model.cancelRecording()
        await settle()
    }

    @Test("Denying the microphone stops the dictation with an error")
    func microphoneDenialStopsRecording() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.permissions.isMicrophoneAuthorized = false
        env.permissions.shouldRequestMicrophone = true
        env.permissions.microphoneError = PermissionError.microphoneDenied
        let model = DictationModel(environment: env.environment)

        await model.startRecording()

        #expect(model.state.isError)
        #expect(env.recorder.startCount == 0)
        #expect(env.history.entries.isEmpty)
    }

    @Test("Denying speech recognition stops the Apple dictation with an error")
    func speechDenialStopsRecording() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.permissions.isSpeechRecognitionAuthorized = false
        env.permissions.shouldRequestSpeechRecognition = true
        env.permissions.speechError = PermissionError.speechDenied
        let model = DictationModel(environment: env.environment)

        await model.startRecording()

        #expect(model.state.isError)
        #expect(env.recorder.startCount == 0)
        #expect(env.history.entries.isEmpty)
    }

    @Test("Accessibility is prompted once per launch")
    func accessibilityPromptIsNotRepeated() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.permissions.isAccessibilityTrusted = false
        env.settings.autoPaste = true
        env.hotkey.isRegistered = true
        let model = DictationModel(environment: env.environment)

        model.promptForAccessibilityIfNeeded()
        model.promptForAccessibilityIfNeeded()

        #expect(env.permissions.accessibilityPrompts == 1)

        env.permissions.isAccessibilityTrusted = true
        model.refreshPermissionStatus()

        #expect(env.permissions.accessibilityPrompts == 1)
    }

    @Test("A ready third-party model does not request speech recognition")
    func thirdPartyModelSkipsSpeechPermission() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.recognitionEngine = .gigaAM
        env.mlxLoader.result = .success(FakeMLXSpeechModel())
        env.permissions.isSpeechRecognitionAuthorized = false
        env.permissions.shouldRequestSpeechRecognition = true
        let model = DictationModel(environment: env.environment)

        model.prepareMLXModel()
        await waitUntilReady(model)
        await model.startRecording()

        #expect(env.permissions.speechRequests == 0)
        #expect(env.recorder.lastMLXModel != nil)

        model.cancelRecording()
        await settle()
    }

    private func waitUntilReady(_ model: DictationModel) async {
        for _ in 0..<500 {
            if case .ready = model.mlxModelState {
                return
            }
            await Task.yield()
        }
        Issue.record("The model did not become ready")
    }
}

@MainActor
@Suite("Microphone feature acceptance")
struct MicrophoneFeatureTests {

    @Test("An empty selection uses the built-in microphone")
    func defaultSelectionUsesBuiltIn() async {
        let (model, env) = makeModel()
        let builtIn = device(id: "built-in", name: "Mac Microphone", isBuiltIn: true)
        let usb = device(id: "usb", name: "USB Microphone", isBuiltIn: false)
        env.audioDevices.devices = [usb, builtIn]
        env.settings.audioInputDeviceUID = ""

        await model.startRecording()

        #expect(env.recorder.lastDevice == builtIn)
        model.cancelRecording()
        await settle()
    }

    @Test("A selected microphone is used for the next recording")
    func selectedMicrophoneIsUsed() async {
        let (model, env) = makeModel()
        let builtIn = device(id: "built-in", name: "Mac Microphone", isBuiltIn: true)
        let usb = device(id: "usb", name: "USB Microphone", isBuiltIn: false)
        env.audioDevices.devices = [usb, builtIn]
        env.settings.audioInputDeviceUID = usb.id

        await model.startRecording()

        #expect(env.recorder.lastDevice == usb)
        model.cancelRecording()
        await settle()
    }

    @Test("A missing selected microphone fails with a readable error")
    func missingMicrophoneFails() async {
        let (model, env) = makeModel()
        env.audioDevices.resolveError = AudioInputDeviceError.selectedDeviceUnavailable("USB Microphone")

        await model.startRecording()

        #expect(model.state.isError)
        #expect(env.recorder.startCount == 0)
        #expect(env.history.entries.isEmpty)
    }

    private func makeModel() -> (DictationModel, TestEnvironment) {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        return (model, env)
    }

    private func device(id: String, name: String, isBuiltIn: Bool) -> AudioInputDevice {
        AudioInputDevice(id: id, audioDeviceID: 1, name: name, isBuiltIn: isBuiltIn)
    }
}

@MainActor
@Suite("Recognition engine feature acceptance")
struct EngineFeatureTests {

    @Test("Apple is the default recognition engine")
    func appleIsDefault() {
        let env = TestEnvironment()
        let model = DictationModel(environment: env.environment)

        #expect(env.settings.recognitionEngine == .apple)
        #expect(model.usesSystemSpeechRecognition)
    }

    @Test("A ready third-party model is used for the next dictation")
    func thirdPartyModelIsUsed() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.recognitionEngine = .gigaAM
        env.mlxLoader.result = .success(FakeMLXSpeechModel())
        let model = DictationModel(environment: env.environment)

        model.prepareMLXModel()
        await waitUntilReady(model)
        #expect(env.mlxLoader.loadCount == 1)

        await model.startRecording()

        #expect(env.recorder.lastMLXModel != nil)
        #expect(!model.usesSystemSpeechRecognition)

        model.cancelRecording()
        await settle()
    }

    @Test("A third-party model ready during recording applies to the next session")
    func modelReadyDuringRecordingAppliesToNextSession() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.recognitionEngine = .gigaAM
        env.mlxLoader.result = .success(FakeMLXSpeechModel())
        let model = DictationModel(environment: env.environment)

        await model.startRecording()
        #expect(env.recorder.lastMLXModel == nil)

        await waitUntilReady(model)
        #expect(model.state == .recording)
        #expect(!model.usesSystemSpeechRecognition)

        model.cancelRecording()
        await settle()

        await model.startRecording()
        #expect(env.recorder.lastMLXModel != nil)

        model.cancelRecording()
        await settle()
    }

    @Test("A model load failure falls back to Apple and can be retried")
    func modelLoadFailureFallsBackToApple() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.recognitionEngine = .gigaAM
        env.mlxLoader.result = .failure(ModelLoadFailure())
        let model = DictationModel(environment: env.environment)

        model.prepareMLXModel()
        await waitUntilFailed(model)
        #expect(model.usesSystemSpeechRecognition)

        await model.startRecording()
        #expect(env.recorder.lastMLXModel == nil)
        model.cancelRecording()
        await settle()

        env.mlxLoader.result = .success(FakeMLXSpeechModel())
        model.prepareMLXModel()
        await waitUntilReady(model)

        #expect(!model.usesSystemSpeechRecognition)
    }

    @Test("An unavailable third-party model falls back to Apple")
    func unavailableModelFallsBackToApple() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.recognitionEngine = .gigaAM
        env.mlxLoader.result = .success(FakeMLXSpeechModel(isAvailable: false))
        let model = DictationModel(environment: env.environment)

        model.prepareMLXModel()
        _ = await env.mlxLoader.waitForLoadCount()
        await settle()

        #expect(model.usesSystemSpeechRecognition)

        await model.startRecording()
        #expect(env.recorder.lastMLXModel == nil)

        model.cancelRecording()
        await settle()
    }

    @Test("The engine cannot be changed while recording")
    func engineIsLockedWhileRecording() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)

        await model.setHotkeyPressed(true)
        #expect(!model.canChangeRecognitionEngine)

        model.cancelRecording()
        #expect(model.canChangeRecognitionEngine)
    }

    private func waitUntilReady(_ model: DictationModel) async {
        for _ in 0..<500 {
            if case .ready = model.mlxModelState {
                return
            }
            await Task.yield()
        }
        Issue.record("The model did not become ready")
    }

    private func waitUntilFailed(_ model: DictationModel) async {
        for _ in 0..<500 {
            if case .failed = model.mlxModelState {
                return
            }
            await Task.yield()
        }
        Issue.record("The model did not report a failure")
    }
}

private struct ModelLoadFailure: Error {}
