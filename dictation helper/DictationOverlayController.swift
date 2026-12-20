//
//  DictationOverlayController.swift
//  dictation helper
//
//  MainActor session controller and observable presentation for the compact
//  dictation overlay. Deferred hides carry the session id, so late events or
//  timers from an older session can never hide a newer one.
//

import Combine
import Foundation
import QuartzCore

@MainActor
protocol DictationOverlayScheduledTask: AnyObject {
    func cancel()
}

@MainActor
protocol DictationOverlayScheduling: AnyObject {
    func schedule(
        after seconds: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> any DictationOverlayScheduledTask
}

@MainActor
final class TaskDictationOverlayScheduler: DictationOverlayScheduling {
    private final class Handle: DictationOverlayScheduledTask {
        var task: Task<Void, Never>?

        func cancel() {
            task?.cancel()
            task = nil
        }

        deinit {
            task?.cancel()
        }
    }

    func schedule(
        after seconds: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> any DictationOverlayScheduledTask {
        let handle = Handle()
        handle.task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(seconds, 0)))
            guard !Task.isCancelled else { return }
            action()
        }
        return handle
    }
}

@MainActor
final class DictationOverlayPresentation: ObservableObject {
    private(set) var state = DictationOverlayState()
    /// Bumped on discrete events so SwiftUI rebuilds immediately; continuous
    /// animation still comes from the TimelineView.
    @Published private(set) var changeToken = 0
    @Published private(set) var language: InterfaceLanguage = .ru
    @Published private(set) var preferredFrameInterval: TimeInterval = 1.0 / 30.0
    var position: OverlayPosition = .topRight

    private let levelReader: any AudioLevelReading
    private let now: @MainActor () -> Double
    private var smoother = AudioLevelSmoother()
    private var highCadence = false
    private let renderMeasure: (String) -> CGFloat

    init(
        levelReader: any AudioLevelReading,
        now: @escaping @MainActor () -> Double,
        measure: @escaping (String) -> CGFloat = TranscriptMetrics.width
    ) {
        self.levelReader = levelReader
        self.now = now
        self.renderMeasure = measure
    }

    func updateLanguage(_ language: InterfaceLanguage) {
        guard self.language != language else { return }
        self.language = language
        if state.phase == .failed {
            let title = Texts(language: language).dictationErrorTitle
            state.updateFailureTitle(title, measure: renderMeasure)
        }
        bump()
    }

    func resetSmoother() {
        smoother.reset()
    }

    func modifyState(_ body: (inout DictationOverlayState) -> Void) {
        body(&state)
    }

    func bump() {
        changeToken &+= 1
    }

    func renderSnapshot(reduceMotion: Bool) -> OverlaySnapshot {
        let current = now()
        let measurement: AudioLevelMeasurement?
        if state.phase == .listening {
            measurement = levelReader.latestMeasurement()
        } else {
            measurement = nil
        }
        let level = smoother.update(
            measurement: measurement,
            now: current,
            notBefore: state.sessionStartedAt
        )
        updateCadence(for: level)
        return state.snapshot(
            at: current,
            level: level,
            reduceMotion: reduceMotion,
            measure: renderMeasure
        )
    }

    private func updateCadence(for level: Float) {
        let high: Bool
        switch state.phase {
        case .listening:
            high = highCadence ? level > 0.06 : level > 0.10
        case .hidden:
            high = false
        case .processing, .inserted, .failed, .dismissing:
            high = true
        }
        guard high != highCadence else { return }
        highCadence = high
        let interval = high ? 1.0 / 60.0 : 1.0 / 30.0
        // Called while SwiftUI evaluates its body; publish off that turn.
        Task { @MainActor [weak self] in
            guard let self, self.highCadence == high else { return }
            if self.preferredFrameInterval != interval {
                self.preferredFrameInterval = interval
            }
        }
    }
}

@MainActor
final class DictationOverlayController: DictationOverlayPresenting, ObservableObject {
    let presentation: DictationOverlayPresentation
    private(set) var activeSessionID: UUID?

    private let panel: any DictationOverlayPanelPresenting
    private let scheduler: any DictationOverlayScheduling
    private let now: @MainActor () -> Double
    private var hideTask: (any DictationOverlayScheduledTask)?

    init(
        panel: (any DictationOverlayPanelPresenting)? = nil,
        levelReader: (any AudioLevelReading)? = nil,
        scheduler: (any DictationOverlayScheduling)? = nil,
        now: (@MainActor () -> Double)? = nil,
        measure: @escaping (String) -> CGFloat = TranscriptMetrics.width
    ) {
        self.panel = panel ?? DictationOverlayPanel()
        self.scheduler = scheduler ?? TaskDictationOverlayScheduler()
        let clock: @MainActor () -> Double = now ?? { CACurrentMediaTime() }
        self.now = clock
        presentation = DictationOverlayPresentation(
            levelReader: levelReader ?? AudioLevelMeter(),
            now: clock,
            measure: measure
        )
    }

    func update(state: AppState, language: InterfaceLanguage) {
        _ = state
        presentation.updateLanguage(language)
    }

    func setPosition(_ position: OverlayPosition) {
        guard presentation.position != position else { return }
        presentation.position = position
        panel.positionChanged(position)
    }

    func sessionStarted(_ id: UUID) {
        hideTask?.cancel()
        hideTask = nil
        activeSessionID = id
        presentation.resetSmoother()
        let time = now()
        presentation.modifyState { state in
            state.start(id: id, at: time)
        }
        presentation.bump()
        panel.present(presentation: presentation)
        announce(Texts(language: presentation.language).dictationAccessibilityListening)
    }

    func textUpdated(
        _ id: UUID,
        revision: Int,
        text: String,
        highlights: [TextHighlightRange]
    ) {
        guard activeSessionID == id else { return }
        let time = now()
        var changed = false
        presentation.modifyState { state in
            changed = state.updateText(
                id: id,
                revision: revision,
                rawText: text,
                highlights: highlights,
                at: time
            )
        }
        if changed {
            presentation.bump()
        }
    }

    func textUpdated(_ id: UUID, revision: Int, text: String) {
        textUpdated(id, revision: revision, text: text, highlights: [])
    }

    func beganProcessing(_ id: UUID) {
        guard activeSessionID == id else { return }
        let time = now()
        var changed = false
        presentation.modifyState { state in
            changed = state.beginProcessing(id: id, at: time)
        }
        guard changed else { return }
        presentation.bump()
        announce(Texts(language: presentation.language).transcribing)
    }

    func inserted(_ id: UUID) {
        guard activeSessionID == id else { return }
        let time = now()
        var changed = false
        presentation.modifyState { state in
            changed = state.inserted(id: id, at: time)
        }
        guard changed else { return }
        presentation.bump()
        announce(Texts(language: presentation.language).dictationInserted)
        scheduleHide(after: DictationStyle.insertedTotalDuration, for: id)
    }

    /// Copied text, empty result, cancelled capture or an unconfirmed paste
    /// command: both elements disappear without a flash.
    func finishedNeutral(_ id: UUID) {
        finishWithoutFlash(id: id, cancelled: false)
    }

    func cancelled(_ id: UUID) {
        finishWithoutFlash(id: id, cancelled: true)
    }

    func failed(_ id: UUID) {
        guard activeSessionID == id else { return }
        let time = now()
        let title = Texts(language: presentation.language).dictationErrorTitle
        var changed = false
        presentation.modifyState { state in
            changed = state.fail(id: id, at: time, title: title)
        }
        guard changed else { return }
        presentation.bump()
        announce(title)
        scheduleHide(after: DictationStyle.failedTotalDuration, for: id)
    }

    func flashFillerAlert(segmentID: Int) {
        guard activeSessionID != nil else { return }
        let time = now()
        var started = false
        presentation.modifyState { state in
            started = state.flashFiller(at: time, segmentID: segmentID)
        }
        if started {
            presentation.bump()
        }
    }

    private func finishWithoutFlash(id: UUID, cancelled: Bool) {
        guard activeSessionID == id else { return }
        let time = now()
        var changed = false
        presentation.modifyState { state in
            changed = cancelled
                ? state.cancel(id: id, at: time)
                : state.finishNeutral(id: id, at: time)
        }
        guard changed else { return }
        presentation.bump()
        scheduleHide(after: DictationStyle.neutralHideDuration, for: id)
    }

    private func scheduleHide(after seconds: TimeInterval, for id: UUID) {
        hideTask?.cancel()
        hideTask = scheduler.schedule(after: seconds) { [weak self] in
            guard let self, self.activeSessionID == id else { return }
            self.completeHide(for: id)
        }
    }

    private func completeHide(for id: UUID) {
        guard activeSessionID == id else { return }
        hideTask = nil
        activeSessionID = nil
        presentation.modifyState { state in
            state.hide()
        }
        presentation.bump()
        panel.dismiss()
    }

    private func announce(_ text: String) {
        panel.announce(text)
    }

    #if DEBUG
    var hideTaskForTesting: (any DictationOverlayScheduledTask)? { hideTask }
    #endif
}
