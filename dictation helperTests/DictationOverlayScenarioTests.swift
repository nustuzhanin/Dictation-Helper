//
//  DictationOverlayScenarioTests.swift
//  dictation helperTests
//
//  Automated scenarios O01–O16 from the v3 plan. Geometry and
//  timings use manual clocks and injected width measurement; only the real
//  model integration uses the existing TestEnvironment fakes.
//

import AppKit
import CoreGraphics
import Foundation
import Metal
import SwiftUI
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("UI v3 overlay scenarios")
struct DictationOverlayScenarioTests {

    @Test("Orb shader is bundled and renders through SwiftUI")
    func orbShaderRenders() throws {
        let libraryURL = try #require(
            Bundle.main.url(forResource: "default", withExtension: "metallib")
        )
        #expect(FileManager.default.fileExists(atPath: libraryURL.path))
        if MTLCreateSystemDefaultDevice() != nil {
            #expect(DictationOrbMetal.isAvailable)
        }

        var state = DictationOverlayState()
        let id = UUID()
        state.start(id: id, at: 0)
        let snapshot = state.snapshot(at: 0.12, level: 1)
        let renderer = ImageRenderer(
            content: DictationOrbView(snapshot: snapshot, reduceMotion: false)
                .frame(width: 54, height: 54)
                .background(Color.black)
        )
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let center = try #require(rep.colorAt(x: 54, y: 54))
        let corner = try #require(rep.colorAt(x: 2, y: 2))
        #expect(center.blueComponent > 0.08 || center.greenComponent > 0.08)
        #expect(corner.redComponent < 0.03 && corner.greenComponent < 0.03)
    }

    @Test("Overlay panel is click-through, non-key and anchored to the chosen corner")
    func overlayPanelConfiguration() {
        let panel = DictationOverlayPanel()
        let window = panel.configuredWindow
        #expect(window.styleMask.contains(.borderless))
        #expect(window.styleMask.contains(.nonactivatingPanel))
        #expect(window.ignoresMouseEvents)
        #expect(!window.isOpaque)
        #expect(!window.hasShadow)
        #expect(!window.hidesOnDeactivate)
        #expect(window.backgroundColor == .clear)
        #expect(!window.canBecomeKey)
        #expect(!window.canBecomeMain)
        #expect(window.level == .floating)
        #expect(window.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(window.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(window.frame.size == DictationStyle.panelSize)
        #expect(DictationStyle.panelSize == NSSize(width: 326, height: 68))
        #expect(DictationStyle.orbOrigin == CGPoint(x: 12, y: 12))
        #expect(DictationStyle.capsuleOrigin == CGPoint(x: 66, y: 19))

        let visible = NSRect(x: 100, y: 50, width: 1440, height: 800)
        // Top-right: disc left/right and top follow the 16 pt group inset;
        // bottom positions keep 32 pt from the visible frame to the disc.
        let topRight = DictationOverlayPanel.origin(for: .topRight, in: visible)
        #expect(topRight.x + DictationStyle.orbOrigin.x == visible.maxX - 16 - 302)
        #expect(topRight.x + DictationStyle.capsuleOrigin.x + DictationStyle.maxCapsuleWidth
                == visible.maxX - 16)
        #expect(topRight.y + DictationStyle.panelSize.height - DictationStyle.orbOrigin.y
                == visible.maxY - 16)

        let topLeft = DictationOverlayPanel.origin(for: .topLeft, in: visible)
        #expect(topLeft.x + DictationStyle.orbOrigin.x == visible.minX + 16)
        #expect(topLeft.y == topRight.y)

        let bottomRight = DictationOverlayPanel.origin(for: .bottomRight, in: visible)
        #expect(bottomRight.x == topRight.x)
        #expect(bottomRight.y + DictationStyle.orbOrigin.y == visible.minY + 32)

        let bottomLeft = DictationOverlayPanel.origin(for: .bottomLeft, in: visible)
        #expect(bottomLeft.x == topLeft.x)
        #expect(bottomLeft.y == bottomRight.y)

        // A03: concrete 1440 x 900 frame from the acceptance scenario.
        let a03 = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = DictationOverlayPanel.origin(for: .topRight, in: a03)
        let discLeft = origin.x + DictationStyle.orbOrigin.x
        let discTop = origin.y + DictationStyle.panelSize.height - DictationStyle.orbOrigin.y
        let capsuleRight = origin.x + DictationStyle.capsuleOrigin.x + DictationStyle.maxCapsuleWidth
        #expect(discLeft == 1122)
        #expect(discTop == 884)
        #expect(capsuleRight == 1424)
        #expect(DictationOverlayPresentation(
            levelReader: TestAudioLevelReader(),
            now: { 0 }
        ).position == .topRight)
    }

    @Test("Position setting moves the overlay and is forwarded by the model")
    func overlayPositionSetting() {
        let clock = UITestClock()
        let panel = FakeOverlayPanel()
        let controller = DictationOverlayController(
            panel: panel,
            levelReader: TestAudioLevelReader(),
            scheduler: FakeOverlayScheduler(clock: clock),
            now: { clock.now }
        )
        let id = UUID()
        controller.sessionStarted(id)
        controller.setPosition(.bottomLeft)
        #expect(controller.presentation.position == .bottomLeft)
        #expect(panel.positions.last == .bottomLeft)

        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        #expect(env.statusIndicator.positions.isEmpty)
        model.settings.overlayPosition = .topLeft
        #expect(env.statusIndicator.positions.last == .topLeft)
        model.settings.overlayPosition = .bottomRight
        #expect(env.statusIndicator.positions.last == .bottomRight)
    }

    @Test("O01 Старт")
    func o01Start() {
        var state = DictationOverlayState()
        let id = UUID()
        state.start(id: id, at: 100)
        let snapshot = state.snapshot(at: 100.12, level: 0)

        #expect(DictationStyle.orbDiameter == 44)
        #expect(snapshot.phase == .listening)
        #expect(snapshot.orbOpacity == 1)
        #expect(!snapshot.capsuleVisible)
        #expect(!snapshot.caretVisible)
        #expect(snapshot.capsuleWidth == 0)
    }

    @Test("O02 Первое слово")
    func o02FirstWord() {
        var state = DictationOverlayState()
        let id = UUID()
        let measure: (String) -> CGFloat = { _ in 40 }
        state.start(id: id, at: 100, measure: measure)
        let orbBefore = CGRect(
            x: DictationStyle.orbOrigin.x,
            y: DictationStyle.orbOrigin.y,
            width: DictationStyle.orbDiameter,
            height: DictationStyle.orbDiameter
        )

        _ = state.updateText(id: id, revision: 1, rawText: "Давай", at: 100.12, measure: measure)
        let snapshot = state.snapshot(at: 100.26, level: 0, measure: measure)

        #expect(snapshot.capsuleVisible)
        #expect(snapshot.capsuleWidth == 67)
        #expect(DictationStyle.capsuleHeight == 30)
        #expect(DictationStyle.gap == 10)
        #expect(DictationStyle.capsuleOrigin.x == 66)
        #expect(DictationStyle.capsuleOrigin.y == 19)

        let orbCenterY = orbBefore.midY
        let capsuleCenterY = DictationStyle.capsuleOrigin.y + DictationStyle.capsuleHeight / 2
        #expect(orbCenterY == capsuleCenterY)
        #expect(DictationStyle.capsuleOrigin.x - orbBefore.maxX == 10)
        #expect(state.layout.width == 67)
        #expect(state.layout.offset == 0)
    }

    @Test("O03 Нижний предел")
    func o03LowerBound() {
        var state = DictationOverlayState()
        let id = UUID()
        let measure: (String) -> CGFloat = { _ in 6 }
        state.start(id: id, at: 100, measure: measure)
        _ = state.updateText(id: id, revision: 1, rawText: "Я", at: 100.1, measure: measure)
        let snapshot = state.snapshot(at: 100.25, level: 0, measure: measure)

        #expect(snapshot.capsuleWidth == 48)
        #expect(state.layout.offset == 0)
        #expect(snapshot.displayedText == "Я")
        #expect(!snapshot.capsuleMaskEnabled)
    }

    @Test("O04 Переполнение")
    func o04Overflow() throws {
        var state = DictationOverlayState()
        let id = UUID()
        state.start(id: id, at: 100, measure: { _ in 100 })
        _ = state.updateText(id: id, revision: 1, rawText: "первая строка", at: 100.02, measure: { _ in 100 })
        _ = state.snapshot(at: 100.17, level: 0, measure: { _ in 100 })
        #expect(state.layout.width == 127)
        #expect(state.layout.offset == 0)

        _ = state.updateText(id: id, revision: 2, rawText: "очень длинная строка", at: 100.2, measure: { _ in 300 })
        let snapshot = state.snapshot(at: 100.35, level: 0, measure: { _ in 300 })

        #expect(snapshot.capsuleWidth == 248)
        #expect(snapshot.capsuleOffset == 79)
        #expect(snapshot.caretX == 235)
        #expect(snapshot.capsuleMaskEnabled)
        #expect(DictationStyle.maskWidth == 14)
        #expect(!snapshot.displayedText.contains("…"))
        #expect(!snapshot.displayedText.contains("\n"))
    }

    @Test("O05 Исправление")
    func o05Correction() {
        var state = DictationOverlayState()
        let id = UUID()
        state.start(id: id, at: 100, measure: { _ in 300 })
        _ = state.updateText(id: id, revision: 1, rawText: "очень длинная строка", at: 100.02, measure: { _ in 300 })
        _ = state.snapshot(at: 100.17, level: 0, measure: { _ in 300 })
        #expect(state.layout.width == 248)
        #expect(state.layout.offset == 79)

        _ = state.updateText(id: id, revision: 2, rawText: "короткая строка", at: 100.2, measure: { _ in 160 })
        let snapshot = state.snapshot(at: 100.35, level: 0, measure: { _ in 160 })

        #expect(snapshot.capsuleWidth == 248)
        #expect(snapshot.capsuleOffset == 0)
        #expect(snapshot.caretX == 174)
        #expect(!snapshot.capsuleMaskEnabled)
        #expect(snapshot.displayedText == "короткая строка")
        #expect(!snapshot.displayedText.contains("очень"))
    }

    @Test("O06 Частые гипотезы")
    func o06FrequentHypotheses() {
        var state = DictationOverlayState()
        let id = UUID()
        let measures: [String: CGFloat] = ["Дай": 24, "Давай": 40, "Давай завтра": 100]
        let measure: (String) -> CGFloat = { measures[$0] ?? 0 }
        state.start(id: id, at: 100, measure: measure)

        _ = state.updateText(id: id, revision: 1, rawText: "Дай", at: 100.02, measure: measure)
        _ = state.updateText(id: id, revision: 2, rawText: "Давай", at: 100.04, measure: measure)
        _ = state.updateText(id: id, revision: 3, rawText: "Давай завтра", at: 100.06, measure: measure)
        let snapshot = state.snapshot(at: 100.21, level: 0.2, measure: measure)

        #expect(snapshot.displayedText == "Давай завтра")
        #expect(state.layout.text == "Давай завтра")
        #expect(snapshot.capsuleWidth == 127)
        #expect(state.lastRevision == 3)
    }

    @Test("O07 Пауза")
    func o07Pause() {
        var state = DictationOverlayState()
        let id = UUID()
        let measure: (String) -> CGFloat = { _ in 100 }
        state.start(id: id, at: 100, measure: measure)
        _ = state.updateText(id: id, revision: 1, rawText: "Давай завтра", at: 100.02, measure: measure)
        let before = state.snapshot(at: 100.2, level: 0, measure: measure)

        let after = state.snapshot(at: 103.2, level: 0, measure: measure)

        #expect(after.phase == .listening)
        #expect(after.displayedText == before.displayedText)
        #expect(after.capsuleWidth == before.capsuleWidth)
        #expect(after.capsuleOffset == before.capsuleOffset)
        #expect(after.caretX == before.caretX)
        #expect(after.orbElapsed > before.orbElapsed)
        #expect(OrbWave.centreAmplitude(level: 0) == 1)
        #expect(DictationStyle.orbDiameter == 44)
    }

    @Test("O08 Действие уровня")
    func o08LevelAction() {
        #expect(OrbWave.centreAmplitude(level: 0) == 1)
        #expect(OrbWave.centreAmplitude(level: 1) == 12)
        #expect(OrbWave.deflection(x: 0, level: 0, elapsed: 0) == 1)
        #expect(OrbWave.deflection(x: 0, level: 1, elapsed: 0) == 12)
        #expect(DictationStyle.orbDiameter == 44)
    }

    @Test("O09 Сегменты")
    func o09Segments() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.paste.confirmationResult = .confirmed
        let model = DictationModel(environment: env.environment)

        await model.setHotkeyPressed(true)
        guard case .started(let id)? = env.statusIndicator.events.first else {
            Issue.record("Missing session start")
            return
        }
        env.recorder.rotateResult = .success("Да")
        await model.rotateRecordingSegment()
        env.recorder.rotateResult = .success("да")
        await model.rotateRecordingSegment()

        let lastText = env.statusIndicator.textEvents.last?.text
        #expect(lastText == "Да да")
        #expect(!env.statusIndicator.events.contains(.processing(id)))
        #expect(env.statusIndicator.events.filter {
            if case .inserted = $0 { return true }
            return false
        }.isEmpty)
        #expect(model.state == .recording)
        // O09: ready chunks are pasted per fragment, before stop.
        #expect(env.paste.pasteCount == 2)
        #expect(env.paste.pastedProcessIdentifiers == [42, 42])
        #expect(env.history.entries.isEmpty)

        env.recorder.stopResult = .success("итог")
        await model.setHotkeyPressed(false)
        #expect(env.paste.pasteCount == 3)
        #expect(env.history.entries.map(\.text) == ["Да да итог"])
        let insertedEvents = env.statusIndicator.events.filter {
            if case .inserted = $0 { return true }
            return false
        }
        #expect(insertedEvents.count == 1)
        model.cancelRecording()
    }

    @Test("O09 Сегменты без автовставки: ноль команд и одно итоговое копирование")
    func o09SegmentsCopyMode() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.settings.autoPaste = false
        let model = DictationModel(environment: env.environment)
        await model.setHotkeyPressed(true)
        env.recorder.rotateResult = .success("Да")
        await model.rotateRecordingSegment()
        env.recorder.rotateResult = .success("да")
        await model.rotateRecordingSegment()
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.setTexts.isEmpty)

        env.recorder.stopResult = .success("итог")
        await model.setHotkeyPressed(false)
        #expect(env.paste.pasteCount == 0)
        #expect(env.clipboard.setTexts == ["Да да итог"])
        #expect(env.clipboard.currentText == "Да да итог")
        #expect(env.history.entries.map(\.text) == ["Да да итог"])
        #expect(model.state.isCopied)
    }

    @Test("O10 Финал")
    func o10Final() {
        let clock = UITestClock()
        let panel = FakeOverlayPanel()
        let scheduler = FakeOverlayScheduler(clock: clock)
        let controller = DictationOverlayController(
            panel: panel,
            levelReader: TestAudioLevelReader(),
            scheduler: scheduler,
            now: { clock.now }
        )
        let id = UUID()
        controller.sessionStarted(id)
        controller.textUpdated(id, revision: 1, text: "план")
        clock.advance(0.2)
        controller.beganProcessing(id)
        clock.advance(0.18)
        var snapshot = controller.presentation.renderSnapshot(reduceMotion: false)
        #expect(snapshot.phase == .processing)
        #expect(snapshot.processingMix > 0.99)
        #expect(!snapshot.caretVisible)
        #expect(snapshot.displayedText == "план")

        controller.textUpdated(id, revision: 2, text: "План.")
        controller.inserted(id)
        snapshot = controller.presentation.renderSnapshot(reduceMotion: false)
        #expect(snapshot.phase == .inserted)
        #expect(snapshot.displayedText == "План.")
        #expect(snapshot.insertedFlash > 0.9)

        scheduler.advance(by: 0.44)
        #expect(controller.presentation.state.phase == .inserted)
        #expect(panel.dismissCount == 0)
        scheduler.advance(by: 0.01)
        #expect(controller.presentation.state.phase == .hidden)
        #expect(panel.dismissCount == 1)
        #expect(panel.announcements.contains("Текст вставлен"))
    }

    @Test("O11 Нейтральный исход")
    func o11NeutralOutcome() {
        for outcome in ["cancel", "neutral"] {
            let clock = UITestClock()
            let panel = FakeOverlayPanel()
            let scheduler = FakeOverlayScheduler(clock: clock)
            let controller = DictationOverlayController(
                panel: panel,
                levelReader: TestAudioLevelReader(),
                scheduler: scheduler,
                now: { clock.now }
            )
            let id = UUID()
            controller.sessionStarted(id)
            controller.textUpdated(id, revision: 1, text: "текст")
            clock.advance(0.15)
            if outcome == "cancel" {
                controller.cancelled(id)
            } else {
                controller.finishedNeutral(id)
            }
            let during = controller.presentation.renderSnapshot(reduceMotion: false)
            #expect(during.phase == .dismissing)
            #expect(during.insertedFlash == 0)
            #expect(!panel.announcements.contains("Текст вставлен"))
            scheduler.advance(by: 0.119)
            #expect(controller.presentation.state.phase == .dismissing)
            scheduler.advance(by: 0.001)
            #expect(controller.presentation.state.phase == .hidden)
            #expect(panel.dismissCount == 1)
        }
    }

    @Test("O12 Гонка сессий")
    func o12SessionRace() {
        let clock = UITestClock()
        let panel = FakeOverlayPanel()
        let scheduler = FakeOverlayScheduler(clock: clock)
        let controller = DictationOverlayController(
            panel: panel,
            levelReader: TestAudioLevelReader(),
            scheduler: scheduler,
            now: { clock.now }
        )
        let first = UUID()
        controller.sessionStarted(first)
        controller.textUpdated(first, revision: 1, text: "старое")
        controller.inserted(first)
        clock.advance(0.05)
        let second = UUID()
        controller.sessionStarted(second)
        controller.textUpdated(second, revision: 1, text: "Новая")
        controller.inserted(first)
        controller.failed(first)
        controller.textUpdated(first, revision: 2, text: "поздний ответ A")
        scheduler.advance(by: 1.0)

        let snapshot = controller.presentation.renderSnapshot(reduceMotion: false)
        #expect(controller.activeSessionID == second)
        #expect(snapshot.phase == .listening)
        #expect(snapshot.displayedText == "Новая")
        #expect(panel.dismissCount == 0)
        #expect(panel.presentCount == 2)
    }

    @Test("O13 Ошибка")
    func o13Failure() {
        let clock = UITestClock()
        let panel = FakeOverlayPanel()
        let scheduler = FakeOverlayScheduler(clock: clock)
        let controller = DictationOverlayController(
            panel: panel,
            levelReader: TestAudioLevelReader(),
            scheduler: scheduler,
            now: { clock.now }
        )
        let id = UUID()
        controller.sessionStarted(id)
        controller.update(state: .recording, language: .ru)
        controller.textUpdated(id, revision: 1, text: "план")
        clock.advance(0.15)
        controller.failed(id)

        let snapshot = controller.presentation.renderSnapshot(reduceMotion: false)
        #expect(snapshot.phase == .failed)
        #expect(snapshot.failedMix == 1)
        #expect(snapshot.displayedText == "Ошибка диктовки")
        #expect(!snapshot.caretVisible)
        #expect(snapshot.insertedFlash == 0)
        #expect(panel.announcements.last == "Ошибка диктовки")
        #expect(!panel.announcements.contains("Текст вставлен"))

        scheduler.advance(by: 0.70)
        #expect(controller.presentation.state.phase == .failed)
        scheduler.advance(by: 0.05)
        #expect(controller.presentation.state.phase == .hidden)
        #expect(panel.dismissCount == 1)
    }

    @Test("O14 Версии и переносы")
    func o14VersionsAndLineBreaks() {
        var state = DictationOverlayState()
        let id = UUID()
        let source = "План\nна завтра 🧑‍💻"
        state.start(id: id, at: 100)
        _ = state.updateText(id: id, revision: 5, rawText: source, at: 100.05)
        let applied = state.snapshot(at: 100.2, level: 0)
        #expect(applied.displayedText == "План на завтра 🧑‍💻")

        _ = state.updateText(id: id, revision: 4, rawText: "старая версия", at: 100.06)
        _ = state.updateText(id: id, revision: 6, rawText: "", at: 100.07)
        let final = state.snapshot(at: 100.2, level: 0)
        #expect(final.displayedText == "План на завтра 🧑‍💻")
        #expect(source == "План\nна завтра 🧑‍💻")
        #expect(state.lastRevision == 6)
    }

    @Test("O15 Отказ микрофона")
    func o15MicrophoneDenied() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.permissions.isMicrophoneAuthorized = false
        env.permissions.shouldRequestMicrophone = true
        env.permissions.microphoneError = PermissionError.microphoneDenied
        let model = DictationModel(environment: env.environment)

        await model.startRecording()

        #expect(model.state.isError)
        #expect(env.statusIndicator.events.isEmpty)
        #expect(env.paste.pasteCount == 0)
        #expect(env.history.entries.isEmpty)
        #expect(env.recorder.startCount == 0)
    }

    @Test("O16 Дубликат финала")
    func o16DuplicateFinal() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        env.paste.confirmationResult = .confirmed
        env.recorder.stopResult = .success("готово")
        let model = DictationModel(environment: env.environment)

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)
        #expect(env.history.entries.count == 1)
        #expect(env.paste.pasteCount == 1)
        let eventsAfterFinish = env.statusIndicator.events

        // A late final acknowledgement for the already closed session must
        // not add history, paste calls or inserted events.
        env.recorder.partialHandler?("поздний текст")
        env.recorder.failureHandler?(RecordingError.noSpeechDetected)
        env.paste.confirmationResult = .confirmed
        await settle()

        #expect(env.history.entries.count == 1)
        #expect(env.paste.pasteCount == 1)
        #expect(env.statusIndicator.events == eventsAfterFinish)
        #expect(eventsAfterFinish.filter {
            if case .inserted = $0 { return true }
            return false
        }.count == 1)
    }
}
