//
//  StabilityScenarioTests.swift
//  dictation helperTests
//
//  Acceptance coverage for REC-01, KEY-01/02, ERR-01, CLP-01/02, PST-01 and REC-02.
//

import AppKit
import Carbon
import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
private final class RequestGate {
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
    turns: Int = 500,
    _ condition: @MainActor () -> Bool
) async {
    for _ in 0..<turns {
        if condition() { return }
        await Task.yield()
    }
}

@MainActor
@Suite("Stability and privacy scenarios")
struct StabilityScenarioTests {

    private func makeModel(
        _ configure: (TestEnvironment) -> Void = { _ in }
    ) -> (DictationModel, TestEnvironment) {
        let env = TestEnvironment()
        env.routePasteTarget()
        configure(env)
        let model = DictationModel(environment: env.environment)
        return (model, env)
    }

    /// Opens a real window without activating the test host or drawing on the
    /// user's desktop.
    private func openQuietly(_ controller: SettingsWindowController) {
        guard let window = controller.window else { return }
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.orderFront(nil)
    }

    // MARK: REC-01

    @Test("Closing Settings while a trial awaits permission cancels it without side effects")
    func settingsCloseCancelsPendingTrial() async {
        let gate = RequestGate()
        let (model, env) = makeModel { env in
            env.permissions.microphoneRequestHandler = { try await gate.wait() }
            env.clipboard.currentText = "keep me"
        }
        let controller = SettingsWindowController(model: model)
        openQuietly(controller)
        defer { controller.window?.close() }
        let start = Task { @MainActor in
            await controller.settingsModel.performPrimaryActionNow()
        }
        await waitUntil { gate.started }
        controller.window?.close()
        gate.open()
        await start.value
        await settle(20)

        #expect(model.state == .idle)
        #expect(!model.isPreparingRecording)
        #expect(env.recorder.startCount == 0)
        #expect(env.history.entries.isEmpty)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.capturedCount == 0)
        #expect(env.clipboard.currentText == "keep me")
    }

    @Test("Closing Settings stops a running trial and discards it")
    func settingsCloseStopsTrial() async {
        let (model, env) = makeModel()
        let controller = SettingsWindowController(model: model)
        openQuietly(controller)
        defer { controller.window?.close() }
        await controller.settingsModel.performPrimaryActionNow()
        #expect(model.state == .recording)

        controller.window?.close()
        await settle(20)
        #expect(model.state == .idle)
        #expect(env.history.entries.isEmpty)
        #expect(env.paste.pasteCount == 0)
    }

    @Test("Closing Settings does not stop a normal global dictation")
    func settingsCloseKeepsGlobalDictation() async {
        let (model, env) = makeModel()
        await model.setHotkeyPressed(true)
        #expect(model.state == .recording)

        let controller = SettingsWindowController(model: model)
        openQuietly(controller)
        controller.window?.close()
        await settle(20)

        #expect(model.state == .recording)
        #expect(env.recorder.cancelCount == 0)
        await model.setHotkeyPressed(false)
        #expect(env.history.entries.map(\.text) == ["hello world"])
    }

    @Test("Changing Settings tabs does not interrupt a trial")
    func settingsTabChangeKeepsTrial() async {
        let (model, env) = makeModel()
        let controller = SettingsWindowController(model: model)
        await controller.settingsModel.performPrimaryActionNow()
        controller.settingsModel.selectTab(.speech)
        controller.settingsModel.selectTab(.advanced)
        await settle()
        #expect(model.state == .recording)
        #expect(env.recorder.cancelCount == 0)
        model.cancelRecording()
    }

    @Test("Reopening Settings twenty times leaves one clean start path")
    func settingsReopenCycles() async {
        let (model, env) = makeModel()
        let manager = SettingsWindowManager()
        for _ in 0..<20 {
            let controller = manager.prepare(model: model)
            controller.window?.close()
            await settle()
            #expect(manager.windowCount == 0)
        }
        let controller = manager.prepare(model: model)
        await controller.settingsModel.performPrimaryActionNow()
        #expect(model.state == .recording)
        #expect(env.recorder.startCount == 1)
        model.cancelRecording()
    }

    @Test("Closing the onboarding window cancels its owned trial")
    func setupWindowCloseCancelsTrial() async {
        let (model, env) = makeModel()
        let controller = SetupWindowController(
            model: model,
            isDemo: false,
            onComplete: {},
            onClose: {}
        )
        controller.setupModel.beginSession()
        await model.setHotkeyPressed(true)
        #expect(model.state == .recording)

        controller.window?.close()
        await settle(20)
        #expect(model.state == .idle)
        #expect(env.history.entries.isEmpty)
        #expect(env.paste.pasteCount == 0)
        #expect(env.recorder.cancelCount >= 1)
    }

    @Test("Cancelling a trial during rotation or finalization discards text and clipboard")
    func cancelDuringFinalizationDiscardsEverything() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "original"
            env.recorder.rotateResult = .success("late first")
            env.recorder.stopResult = .success("late stop")
        }
        let controller = SettingsWindowController(model: model)
        await controller.settingsModel.performPrimaryActionNow()
        #expect(model.state == .recording)

        let rotateStarted = AsyncStream<Void>.makeStream()
        let finishRotate = AsyncStream<Void>.makeStream()
        env.recorder.onRotate = {
            rotateStarted.continuation.yield()
            _ = await finishRotate.stream.first { _ in true }
        }
        env.recorder.onStop = {
            rotateStarted.continuation.yield()
            _ = await finishRotate.stream.first { _ in true }
        }

        let rotation = Task { await model.rotateRecordingSegment() }
        for await _ in rotateStarted.stream { break }
        controller.window?.close()
        finishRotate.continuation.yield()
        await rotation.value
        await settle(20)

        #expect(model.state == .idle)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.setTexts.isEmpty)
        #expect(env.clipboard.currentText == "original")
        #expect(env.history.entries.isEmpty)
    }

    // MARK: KEY-01 / KEY-02

    @Test("Unregistering the shortcut releases a held recording")
    func unregisterReleasesHeldShortcut() async {
        let (model, env) = makeModel()
        var behavior = DictationStartupBehavior.uiHarness
        behavior.registersHotkey = true
        model.start(behavior: behavior)
        #expect(env.hotkey.isRegistered)

        env.hotkey.simulatePress()
        await waitUntil { model.state == .recording }
        #expect(model.state == .recording)

        env.hotkey.unregister()
        await waitUntil { model.state != .recording }
        #expect(!model.isHotkeyPressed)
        #expect(model.state == .pasted)
        #expect(env.history.entries.map(\.text) == ["hello world"])
    }

    @Test("Releasing the hotkey during permission requests starts nothing")
    func releaseDuringPermissionDoesNotStart() async {
        let gate = RequestGate()
        let (model, env) = makeModel { env in
            env.permissions.microphoneRequestHandler = { try await gate.wait() }
        }
        let press = Task { @MainActor in await model.setHotkeyPressed(true) }
        await waitUntil { gate.started }
        await model.setHotkeyPressed(false)
        gate.open()
        await press.value
        await settle(10)

        #expect(model.state != .recording)
        #expect(env.recorder.startCount == 0)
        #expect(env.paste.pasteCount == 0)
    }

    @Test("Release without an accepted press never stops a button-launched trial")
    func strayReleaseKeepsButtonTrial() async {
        let (model, env) = makeModel()
        await model.startTestDictation()
        #expect(model.state == .recording)
        await model.setHotkeyPressed(false)
        await settle()
        #expect(model.state == .recording)
        #expect(env.recorder.startCount == 1)
        await model.stopRecording()
        #expect(model.testDictationResult == .saved)
    }

    @Test("Capture cannot start while recording and release still closes an accepted press")
    func captureRulesDuringRecording() async {
        let (model, env) = makeModel()
        await model.setHotkeyPressed(true)
        #expect(model.state == .recording)
        let state = SettingsModel(model: model)
        state.toggleHotkeyCapture()
        #expect(!state.isRecordingHotkey)
        let setup = SetupModel(model: model, isDemo: false, onComplete: {}, onClose: {})
        setup.toggleHotkeyCapture()
        #expect(!setup.isCapturingHotkey)

        model.isHotkeyCaptureActive = true
        await model.setHotkeyPressed(false)
        #expect(model.state != .recording)
        #expect(env.recorder.startCount == 1)
    }

    @Test("Rejected replacement keeps the registered shortcut working")
    func rejectedReplacementKeepsOldShortcut() async {
        let (model, env) = makeModel()
        var behavior = DictationStartupBehavior.uiHarness
        behavior.registersHotkey = true
        model.start(behavior: behavior)
        let original = env.settings.hotkey
        let proposed = Hotkey(modifierFlags: original.modifierFlags, keyCode: 0)

        env.hotkey.replaceHandler = { _ in false }
        #expect(model.applyHotkey(proposed) == false)
        #expect(env.settings.hotkey == original)
        #expect(env.hotkey.registeredHotkey == original)
        #expect(env.hotkey.isRegistered)

        // The old combination still starts and completes one recording.
        env.hotkey.simulatePress()
        await waitUntil { model.state == .recording }
        env.hotkey.simulateRelease()
        await waitUntil { model.state != .recording }
        #expect(env.recorder.startCount == 1)
        #expect(env.history.entries.map(\.text) == ["hello world"])

        env.hotkey.replaceHandler = nil
        env.hotkey.registrationSucceeds = true
        #expect(model.applyHotkey(proposed))
        #expect(env.settings.hotkey == proposed)
        #expect(env.hotkey.registeredHotkey == proposed)
        #expect(model.applyHotkey(proposed))
        #expect(env.hotkey.replaceAttempts.count == 2)
    }

    @Test("A failed initial registration can be repaired without restarting")
    func retryRegistrationAfterInitialFailure() {
        let (model, env) = makeModel()
        var behavior = DictationStartupBehavior.uiHarness
        behavior.registersHotkey = true
        env.hotkey.registrationSucceeds = false
        model.start(behavior: behavior)
        #expect(!env.hotkey.isRegistered)

        env.hotkey.registrationSucceeds = true
        #expect(model.applyHotkey(env.settings.hotkey))
        #expect(env.hotkey.isRegistered)
        #expect(env.hotkey.registeredHotkey == env.settings.hotkey)
    }

    // MARK: ERR-01

    @Test("Permission denial is typed, localised, offers settings and creates no orb session")
    func microphoneDenialTypedFailure() async {
        let (model, env) = makeModel { env in
            env.permissions.microphoneError = PermissionError.microphoneDenied
        }
        await model.startRecording()
        #expect(model.startFailure == .microphoneDenied)
        #expect(model.state.isError)
        #expect(env.statusIndicator.events.isEmpty)
        #expect(env.recorder.startCount == 0)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.capturedCount == 0)
        #expect(model.canOpenSettingsForStartFailure)
        model.openSettingsForStartFailure()
        #expect(env.permissions.openedSettings == ["microphone"])

        let en = Texts(language: .en).startFailureMessage(.microphoneDenied)
        let ru = Texts(language: .ru).startFailureMessage(.microphoneDenied)
        #expect(en != ru)
        #expect(model.state == .error(en))

        env.permissions.microphoneError = nil
        await model.startRecording()
        #expect(model.startFailure == nil)
        #expect(model.state == .recording)
        #expect(env.recorder.startCount == 1)
        model.cancelRecording()
    }

    @Test("Speech denial and missing local speech assets have distinct causes")
    func speechFailureCausesAreDistinct() async {
        let (model, env) = makeModel { env in
            env.permissions.speechError = PermissionError.speechDenied
        }
        await model.startRecording()
        #expect(model.startFailure == .speechDenied)
        #expect(env.statusIndicator.events.isEmpty)
        model.openSettingsForStartFailure()
        #expect(env.permissions.openedSettings == ["speech"])

        env.permissions.speechError = nil
        model.cancelRecording()
        env.recorder.startError = RecordingError.speechAssetsMissing("ru-RU")
        await model.startRecording()
        #expect(model.startFailure == .speechAssetsMissing(locale: "ru-RU"))
        #expect(env.statusIndicator.events.isEmpty)
        #expect(env.recorder.startCount == 0)
        #expect(model.canOpenSettingsForStartFailure)
        #expect(model.state.isError)

        env.recorder.startError = RecordingError.audioInputUnavailable
        await model.startRecording()
        #expect(model.startFailure == .microphoneUnavailable)
        #expect(model.canOpenSettingsForStartFailure)
        #expect(env.statusIndicator.events.isEmpty)
    }

    // MARK: CLP-01 / CLP-02 / PST-01

    @Test("An empty original pasteboard stays empty after restoration")
    func emptyClipboardIsCleared() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = nil
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.clipboard.setTexts == ["hello world"])
        #expect(env.clipboard.restoreCount == 1)
        #expect(env.clipboard.currentText == nil)
        #expect(model.state == .pasted)
    }

    @Test("External copy of the same text still wins over restoration")
    func externalSameTextCopyWins() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "original"
        }
        env.clock.onSleep = { _ in
            env.clipboard.currentText = "hello world" // same text, new change count
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(env.clipboard.restoreCount == 0)
        #expect(env.clipboard.currentText == "hello world")
    }

    @Test("Unsafe clipboard snapshot leaves the original untouched and offers explicit copy")
    func unsafeSnapshotDoesNotWrite() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "secret"
            env.clipboard.snapshotUnavailable = true
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.clipboard.currentText == "secret")
        #expect(env.clipboard.setTexts.isEmpty)
        #expect(env.paste.pasteCount == 0)
        #expect(env.history.entries.map(\.text) == ["hello world"])
        #expect(model.copyFailureMessage != nil)
        #expect(model.lastCopyFailureTranscript == "hello world")
        #expect(!model.state.isCopied)

        #expect(model.copyLastTranscript())
        #expect(env.clipboard.currentText == "hello world")
        #expect(model.state.isCopied)
        #expect(model.copyFailureMessage == nil)
    }

    @Test("A failed temporary write restores the original when ownership permits")
    func failedTemporaryWriteRestoresOriginal() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "original"
            env.clipboard.setTextSucceeds = false
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.currentText == "original")
        #expect(env.history.entries.map(\.text) == ["hello world"])
        #expect(model.copyFailureMessage != nil)

        env.clipboard.setTextSucceeds = true
        #expect(model.copyLastTranscript())
        #expect(env.clipboard.currentText == "hello world")
        #expect(model.state.isCopied)
    }

    @Test("Between chunks a new external copy becomes the snapshot to restore")
    func externalCopyBetweenChunksIsRestored() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "original"
        }
        await model.setHotkeyPressed(true)
        env.recorder.rotateResult = .success("first")
        await model.rotateRecordingSegment()
        #expect(env.clipboard.currentText == "first")

        env.clipboard.currentText = "user copied between chunks"
        env.recorder.rotateResult = .success("second")
        await model.rotateRecordingSegment()
        env.recorder.stopResult = .success("third")
        await model.setHotkeyPressed(false)

        #expect(env.paste.pasteCount == 3)
        #expect(env.clipboard.currentText == "user copied between chunks")
        #expect(env.clipboard.restoreCount == 1)
        #expect(env.history.entries.map(\.text) == ["first second third"])
    }

    @Test("Copy mode failure is not reported as copied and can be retried")
    func copyModeFailureAndRetry() async {
        let (model, env) = makeModel { env in
            env.settings.autoPaste = false
            env.clipboard.setTextSucceeds = false
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(!model.state.isCopied)
        #expect(model.state.isError)
        #expect(env.history.entries.count == 1)
        #expect(model.copyFailureMessage == Texts(language: .en).copyFailedFeedback)
        #expect(model.lastCopyFailureTranscript == "hello world")

        env.clipboard.setTextSucceeds = true
        #expect(model.copyLastTranscript())
        #expect(model.state.isCopied)
        #expect(env.clipboard.currentText == "hello world")
    }

    @Test("Secure fields are never written to or pasted into")
    func secureFieldRejected() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "original"
            env.paste.isSecureFieldValue = true
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.capturedCount == 0)
        #expect(env.clipboard.setTexts.isEmpty)
        #expect(env.clipboard.currentText == "original")
        #expect(env.history.entries.map(\.text) == ["hello world"])
        #expect(model.lastCopyFailureTranscript == "hello world")
    }

    @Test("Missing accessibility element or wrong process prevents paste")
    func missingElementAndWrongProcessPreventPaste() async {
        let env = TestEnvironment()
        env.clipboard.currentText = "original"
        env.routePasteTarget(hasAccessibilityElement: false)
        let model = DictationModel(environment: env.environment)
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.setTexts.isEmpty)
        #expect(env.clipboard.currentText == "original")

        env.routePasteTarget()
        env.paste.isFocusedForProcessValue = false
        await model.setHotkeyPressed(true)
        env.clipboard.currentText = "changed"
        await model.setHotkeyPressed(false)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.setTexts.isEmpty)
        #expect(env.clipboard.currentText == "changed")
    }

    @Test("A paste controller that refuses to send restores the snapshot and offers copy")
    func notSentPasteRestoresClipboard() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "original"
            env.paste.confirmationResult = .notSent
        }
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.paste.pasteCount == 0)
        #expect(env.paste.cancelledPasteCount == 0)
        #expect(env.clipboard.currentText == "original")
        #expect(env.clipboard.restoreCount == 1)
        #expect(model.lastCopyFailureTranscript == "hello world")
        #expect(!model.state.isCopied)
    }

    @Test("Explicit history copy wins immediately and survives direct copy failure")
    func explicitHistoryCopySemantics() async {
        let (model, env) = makeModel { env in
            env.clipboard.currentText = "original"
        }
        await model.setHotkeyPressed(true)
        env.recorder.rotateResult = .success("first")
        await model.rotateRecordingSegment()

        env.clipboard.setTextSucceeds = false
        #expect(model.copyHistoryEntry(DictationEntry(text: "explicit")) == false)
        #expect(model.copyFailureMessage != nil)

        env.clipboard.setTextSucceeds = true
        #expect(model.copyHistoryEntry(DictationEntry(text: "explicit")))
        env.recorder.stopResult = .success("second")
        await model.setHotkeyPressed(false)
        // The next chunk temporarily used the pasteboard, so the explicit
        // history text is snapshotted and restored after the delay.
        #expect(env.clipboard.currentText == "explicit")
        #expect(env.clipboard.restoreCount == 1)
    }
}
