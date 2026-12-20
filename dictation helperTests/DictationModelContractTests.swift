//
//  DictationModelContractTests.swift
//  dictation helperTests
//
//  User-visible orchestration invariants (risk map R1 and R3). These run with
//  fakes only: no microphone, no TCC prompts, no real clipboard, no waiting.
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Dictation model contract")
struct DictationModelContractTests {

    // MARK: - R1: state machine

    @Test("Hotkey press records and release pastes the finished chunk")
    func hotkeyHappyPath() async {
        let (model, env) = makeModel()

        await model.setHotkeyPressed(true)
        #expect(model.state == .recording)
        #expect(env.recorder.startCount == 1)

        await model.setHotkeyPressed(false)

        #expect(model.state == .pasted)
        #expect(env.paste.pasteCount == 1)
        #expect(env.paste.pastedProcessIdentifiers.last == 42)
        #expect(env.clipboard.setTexts.last == "hello world")
        #expect(env.history.entries.first?.text == "hello world")
        #expect(model.lastTranscript == "hello world")
    }

    @Test("A second press during recording is ignored")
    func repeatedPressDoesNotStartSecondSegment() async {
        let (model, env) = makeModel()

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(true)

        #expect(env.recorder.startCount == 1)
        model.cancelRecording()
    }

    @Test("Empty recognition ends in a no-speech error, not a stuck state")
    func emptyTranscriptReportsNoSpeech() async {
        let (model, env) = makeModel()
        env.recorder.stopResult = .success("   \n")

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(model.state.isError)
        #expect(env.history.entries.isEmpty)
    }

    @Test("A recognition failure cancels the recorder and reports the error")
    func recognitionFailureStopsRecording() async {
        let (model, env) = makeModel()

        await model.setHotkeyPressed(true)
        env.recorder.failureHandler?(RecordingError.noSpeechDetected)
        await settle()

        #expect(model.state.isError)
        #expect(env.recorder.cancelCount == 1)
    }

    @Test("Test dictation saves history but never pastes or captures the clipboard")
    func testDictationNeverPastes() async {
        let (model, env) = makeModel()

        await model.startTestDictation()
        #expect(model.state == .recording)
        #expect(env.clipboard.capturedCount == 0)

        // A release without an accepted hotkey press must not stop a
        // button-launched trial; the explicit Stop action does.
        await model.setHotkeyPressed(false)
        #expect(model.state == .recording)
        await model.stopRecording()

        #expect(model.testDictationResult == .saved)
        #expect(model.state == .idle)
        #expect(env.paste.pasteCount == 0)
        #expect(env.history.entries.first?.text == "hello world")
    }

    @Test("Cancel returns to idle without pasting or saving history")
    func cancelDiscardsRecording() async {
        let (model, env) = makeModel()
        env.clipboard.currentText = "user clipboard"

        await model.setHotkeyPressed(true)
        env.clipboard.currentText = "dictation in progress"

        model.cancelRecording()
        await settle()

        #expect(model.state == .idle)
        #expect(env.paste.pasteCount == 0)
        #expect(env.history.entries.isEmpty)
        // No temporary write happened, so the cancelled session must not touch
        // the clipboard at all.
        #expect(env.clipboard.currentText == "dictation in progress")
        #expect(env.clipboard.restoreCount == 0)
    }

    @Test("Startup registers the hotkey and enumerates audio devices")
    func startupMovesSideEffectsOutOfInit() {
        let env = TestEnvironment()
        let device = AudioInputDevice(
            id: "built-in",
            audioDeviceID: 1,
            name: "Mac Microphone",
            isBuiltIn: true
        )
        env.audioDevices.devices = [device]
        env.hotkey.isRegistered = false

        let model = DictationModel(environment: env.environment)
        #expect(env.hotkey.registerCount == 0)

        model.start()

        #expect(env.hotkey.registerCount == 1)
        #expect(model.audioInputDevices == [device])
    }

    @Test("Rejected hotkey keeps the previous shortcut")
    func rejectedHotkeyIsReverted() {
        let (model, env) = makeModel()
        let previous = env.settings.hotkey
        env.hotkey.registrationSucceeds = false

        let proposed = Hotkey(modifierFlags: previous.modifierFlags, keyCode: 0)
        let applied = model.applyHotkey(proposed)

        #expect(applied == false)
        #expect(env.settings.hotkey == previous)
    }

    // MARK: - R3: clipboard and paste

    @Test("Auto paste off copies the transcript to the clipboard")
    func autoPasteOffCopies() async {
        let (model, env) = makeModel()
        env.settings.autoPaste = false

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(model.state.isCopied)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.currentText == "hello world")
    }

    @Test("Missing Accessibility falls back to the clipboard")
    func missingAccessibilityCopies() async {
        let (model, env) = makeModel()
        env.permissions.isAccessibilityTrusted = false
        env.paste.isAccessibilityTrusted = false

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(model.state.isCopied)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.currentText == "hello world")
    }

    @Test("Losing focus stops pasting later chunks but keeps them in history")
    func focusLossStopsFurtherPastes() async {
        let (model, env) = makeModel()
        await model.setHotkeyPressed(true)

        env.recorder.rotateResult = .success("first")
        await model.rotateRecordingSegment()
        #expect(env.paste.pasteCount == 1)
        #expect(model.lastTranscript == "first")

        env.workspace.applications[42] = .target(active: false)
        env.recorder.rotateResult = .success("second")
        await model.rotateRecordingSegment()
        #expect(env.paste.pasteCount == 1)

        env.recorder.stopResult = .success("third")
        await model.setHotkeyPressed(false)

        #expect(model.state == .idle)
        #expect(env.history.entries.first?.text == "first second third")
        #expect(env.paste.pasteCount == 1)
    }

    @Test("Copying during the restore window keeps the user's clipboard")
    func copyDuringRestoreWins() async {
        let (model, env) = makeModel()
        env.clipboard.currentText = "before dictation"
        await model.setHotkeyPressed(true)

        var copied = false
        env.clock.onSleep = { _ in
            guard !copied else { return }
            copied = true
            _ = model.copyHistoryEntry(DictationEntry(text: "user copy"))
        }

        await model.setHotkeyPressed(false)

        #expect(env.clipboard.restoreCount == 0)
        #expect(env.clipboard.currentText == "user copy")
    }

    @Test("Disabling clipboard restore leaves the clipboard untouched")
    func restoreDisabledSkipsCapture() async {
        let (model, env) = makeModel()
        env.settings.restoreClipboard = false

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.clipboard.capturedCount == 0)
        #expect(env.clipboard.restoreCount == 0)
    }

    // MARK: - Helpers

    private func makeModel() -> (DictationModel, TestEnvironment) {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        return (model, env)
    }
}
