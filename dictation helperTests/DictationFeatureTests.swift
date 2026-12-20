//
//  DictationFeatureTests.swift
//  dictation helperTests
//
//  Contract tests with isolated dependencies.
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Dictation feature acceptance")
struct DictationFeatureTests {

    @Test("A completed dictation can be followed by a new one")
    func newSessionAfterCompletion() async {
        let (model, env) = makeModel()
        env.recorder.stopResult = .success("first")

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(model.state == .pasted)
        #expect(env.history.entries.map(\.text) == ["first"])

        env.recorder.stopResult = .success("second")
        await model.setHotkeyPressed(true)
        #expect(model.state == .recording)

        await model.setHotkeyPressed(false)

        #expect(env.recorder.startCount == 2)
        #expect(env.history.entries.map(\.text) == ["second", "first"])
    }

    @Test("Releasing the hotkey while a segment finalizes keeps the tail")
    func releaseDuringFinalization() async {
        let (model, env) = makeModel()
        await model.setHotkeyPressed(true)
        env.recorder.rotateResult = .success("first")
        env.recorder.stopResult = .success("second")

        let rotateStarted = AsyncStream<Void>.makeStream()
        let allowRotateToFinish = AsyncStream<Void>.makeStream()
        env.recorder.onRotate = {
            rotateStarted.continuation.yield()
            _ = await allowRotateToFinish.stream.first { _ in true }
        }

        let rotation = Task { await model.rotateRecordingSegment() }
        for await _ in rotateStarted.stream { break }

        // The hotkey is released while rotate() is still in flight.
        await model.stopRecording()
        #expect(model.state == .recording)

        allowRotateToFinish.continuation.yield()
        await rotation.value

        #expect(model.state == .pasted)
        #expect(env.recorder.startCount == 1)
        #expect(env.paste.pasteCount == 2)
        #expect(env.history.entries.first?.text == "first second")
    }

    @Test("Closing the target app stops pasting and keeps the transcript")
    func closingTargetAppStopsPasting() async {
        let (model, env) = makeModel()
        await model.setHotkeyPressed(true)

        env.recorder.rotateResult = .success("first")
        await model.rotateRecordingSegment()
        #expect(env.paste.pasteCount == 1)

        env.workspace.applications[42] = .target(active: true, terminated: true)
        env.recorder.rotateResult = .success("second")
        await model.rotateRecordingSegment()
        #expect(env.paste.pasteCount == 1)

        env.recorder.stopResult = .success("third")
        await model.setHotkeyPressed(false)

        #expect(model.state == .idle)
        #expect(env.paste.pasteCount == 1)
        #expect(env.history.entries.first?.text == "first second third")
    }

    @Test("The app never pastes into its own history or settings")
    func doesNotPasteIntoItself() async {
        let (model, env) = makeModel()
        let selfPID: pid_t = 99
        let selfApp = WorkspaceApplication(
            processIdentifier: selfPID,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            localizedName: "Dictation Helper",
            isTerminated: false,
            isActive: true
        )
        env.workspace.frontmost = selfApp
        env.workspace.applications[selfPID] = selfApp

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.paste.pasteCount == 0)
        #expect(model.state == .idle)
        #expect(env.history.entries.first?.text == "hello world")
    }

    @Test("The onboarding hotkey runs a test dictation without pasting")
    func onboardingHotkeyRunsTestDictation() async {
        let (model, env) = makeModel()
        model.isOnboardingActive = true

        await model.setHotkeyPressed(true)
        #expect(model.state == .recording)
        #expect(env.clipboard.capturedCount == 0)

        await model.setHotkeyPressed(false)

        #expect(model.testDictationResult == .saved)
        #expect(model.state == .idle)
        #expect(env.paste.pasteCount == 0)
        #expect(env.history.entries.first?.text == "hello world")
    }

    @Test("A pause after the minimum chunk closes and pastes one segment")
    func pauseClosesSegment() async {
        let (model, env) = makeModel()
        await model.setHotkeyPressed(true)

        env.recorder.partialHandler?("partial")
        #expect(env.paste.pasteCount == 0)

        env.recorder.rotateResult = .success("first")
        await model.rotateRecordingSegment()

        #expect(env.paste.pasteCount == 1)
        #expect(env.clipboard.setTexts.last == "first")
        #expect(model.lastTranscript == "first")

        env.recorder.stopResult = .success("second")
        await model.setHotkeyPressed(false)

        #expect(env.recorder.startCount == 1)
        #expect(env.history.entries.first?.text == "first second")
    }

    @Test("The clipboard is restored after the documented delay")
    func clipboardRestoreDelay() async {
        let (model, env) = makeModel()
        env.clipboard.currentText = "before dictation"
        var textDuringSleep: String?
        env.clock.onSleep = { _ in
            textDuringSleep = env.clipboard.currentText
        }

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(textDuringSleep == "hello world")
        #expect(env.clock.sleeps == [1_200])
        #expect(env.clipboard.restoreCount == 1)
        #expect(env.clipboard.currentText == "before dictation")
    }

    @Test("An accepted hotkey is stored and reconfigured")
    func acceptedHotkeyIsApplied() {
        let (model, env) = makeModel()
        let previous = env.settings.hotkey
        let proposed = Hotkey(modifierFlags: previous.modifierFlags, keyCode: 0)
        env.hotkey.registrationSucceeds = true

        #expect(model.applyHotkey(proposed))
        #expect(env.settings.hotkey == proposed)
        #expect(env.hotkey.reconfiguredHotkeys.last == proposed)
    }

    @Test("Copying a history entry puts its full text on the clipboard")
    func copyHistoryEntryUsesFullText() {
        let (model, env) = makeModel()
        let entry = DictationEntry(text: "full text from history")

        #expect(model.copyHistoryEntry(entry))
        #expect(env.clipboard.currentText == "full text from history")
    }

    private func makeModel() -> (DictationModel, TestEnvironment) {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        return (model, env)
    }
}
