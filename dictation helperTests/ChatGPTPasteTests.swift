import AppKit
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("ChatGPT paste", .serialized)
struct ChatGPTPasteTests {
    private func fixture(_ bundle: String = "com.openai.codex") -> TestEnvironment {
        let env = TestEnvironment()
        env.modelLibraryBox.library = MLXModelLibrary(installedOverride: [])
        env.routePasteTarget(hasAccessibilityElement: false)
        let app = WorkspaceApplication(processIdentifier: 42, bundleIdentifier: bundle,
                                       localizedName: "ChatGPT", isTerminated: false, isActive: true)
        env.workspace.frontmost = app
        env.workspace.applications[42] = app
        env.clipboard.currentText = "original"
        env.paste.confirmationResult = .confirmed
        return env
    }

    @Test("Manual copy after missing focus reports success only after a successful retry")
    func manualCopyFeedback() async {
        let e = fixture()
        let m = DictationModel(environment: e.environment)
        let settings = SettingsModel(model: m)
        await m.setHotkeyPressed(true)
        await m.setHotkeyPressed(false)
        #expect(m.copyFailureMessage == e.settings.texts.pasteMissingField)
        e.clipboard.setTextSucceeds = false
        #expect(!m.copyLastTranscript())
        #expect(m.lastCopyFailureTranscript == "hello world")
        e.clipboard.setTextSucceeds = true
        #expect(m.copyLastTranscript())
        #expect(e.clipboard.currentText == "hello world")
        #expect(settings.feedbackText == e.settings.texts.copiedFeedback)
        #expect(m.copyFailureMessage == nil)
    }

    @Test("ChatGPT with no AX editor requires a stable window and safe input",
          arguments: ["same", "changed", "secure", "otherApp", "newField", "unknown", "classic"])
    func windowPaste(_ mode: String) async {
        let e = fixture(mode == "classic" ? "com.openai.chat" : "com.openai.codex")
        e.paste.safeWindowID = mode == "unknown" ? nil : 123
        let m = DictationModel(environment: e.environment)
        await m.setHotkeyPressed(true)
        if mode == "changed" { e.paste.safeWindowID = 124 }
        if mode == "secure" { e.paste.safeWindowID = nil }
        if mode == "otherApp" { e.workspace.frontmost = nil }
        if mode == "newField" { e.paste.focusedElementValue = AXUIElementCreateApplication(42) }
        await m.setHotkeyPressed(false)
        if mode == "same" { #expect(m.copyFailureMessage == e.settings.texts.pasteUnconfirmedMessage) }
        #expect(e.paste.pastedProcessIdentifiers == (mode == "same" ? [42] : []))
        #expect(e.clipboard.setTexts == (mode == "same" ? ["hello world"] : []))
    }

    @Test("Electron exposes its editor only after accessibility is enabled")
    func editorAppears() async {
        let e = fixture()
        var requests: [pid_t] = []
        e.paste.onEnableElectron = { [weak paste = e.paste] pid in
            requests.append(pid)
            paste?.focusedElementValue = AXUIElementCreateApplication(pid)
            paste?.focusedWindowValue = AXUIElementCreateApplication(pid)
        }
        let m = DictationModel(environment: e.environment)
        await m.setHotkeyPressed(true)
        await m.setHotkeyPressed(false)
        #expect(requests == [42])
        #expect(e.paste.pastedProcessIdentifiers == [42])
        #expect(e.clipboard.setTexts == ["hello world"])
    }

    @Test("Delayed Electron editor stays bound to the original window",
          arguments: ["same", "otherWindow", "noWindow", "secure", "otherApp"])
    func lateEditor(_ mode: String) async {
        let e = fixture()
        if mode != "noWindow" { e.paste.focusedWindowValue = AXUIElementCreateApplication(42) }
        e.clock.onSleep = { [weak paste = e.paste, weak workspace = e.workspace] _ in
            paste?.focusedElementValue = AXUIElementCreateApplication(42)
            if mode == "otherWindow" { paste?.focusedWindowValue = AXUIElementCreateApplication(43) }
            if mode == "secure" { paste?.isSecureFieldValue = true }
            if mode == "otherApp" { workspace?.frontmost = nil }
        }
        let m = DictationModel(environment: e.environment)
        await m.setHotkeyPressed(true)
        await m.setHotkeyPressed(false)
        #expect(e.paste.pasteCount == (mode == "same" ? 1 : 0))
        #expect(e.clipboard.setTexts == (mode == "same" ? ["hello world"] : []))
    }

    @Test("Never fall back to PID-only paste", arguments: ["unavailable", "secure", "window", "pid", "focus"])
    func rejectUnverified(_ reason: String) async {
        let e = fixture()
        e.paste.onEnableElectron = { [weak paste = e.paste] pid in
            if reason != "unavailable" { paste?.focusedElementValue = AXUIElementCreateApplication(pid) }
            paste?.focusedWindowValue = AXUIElementCreateApplication(pid)
        }
        let m = DictationModel(environment: e.environment)
        await m.setHotkeyPressed(true)
        if reason == "secure" { e.paste.isSecureFieldValue = true }
        if reason == "window" { e.paste.focusedWindowValue = nil }
        if reason == "pid" { e.paste.isFocusedForProcessValue = false }
        if reason == "focus" { e.paste.isFocusedValue = false }
        await m.setHotkeyPressed(false)
        #expect(e.paste.pasteCount == 0)
        #expect(e.clipboard.currentText == "original")
        #expect(e.clipboard.setTexts.isEmpty)
        #expect(m.lastCopyFailureTranscript == "hello world")
    }

    @Test("No Electron request outside normal ChatGPT auto paste", arguments: ["classic", "other", "trial", "manual", "untrusted"])
    func optOut(_ mode: String) async {
        let e = fixture(mode == "classic" ? "com.openai.chat" : mode == "other" ? "org.example" : "com.openai.codex")
        var requests = 0
        e.paste.onEnableElectron = { _ in requests += 1 }
        if mode == "untrusted" { e.paste.isAccessibilityTrusted = false }
        e.settings.autoPaste = mode != "manual"
        let m = DictationModel(environment: e.environment)
        await m.startRecording(isTest: mode == "trial")
        await m.stopRecording()
        #expect(requests == 0)
        #expect(e.paste.pasteCount == 0)
    }
}
