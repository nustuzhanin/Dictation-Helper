//
//  DictationUISupport.swift
//  dictation helperTests
//

import Foundation
@testable import Dictation_Helper

@MainActor
final class UITestClock {
    var now: Double = 100
    func advance(_ delta: Double) { now += delta }
}

@MainActor
final class FakeOverlayPanel: DictationOverlayPanelPresenting {
    private(set) var presentCount = 0
    private(set) var dismissCount = 0
    private(set) var announcements: [String] = []
    private(set) var lastPresentation: DictationOverlayPresentation?
    private(set) var positions: [OverlayPosition] = []

    func present(presentation: DictationOverlayPresentation) {
        presentCount += 1
        lastPresentation = presentation
    }

    func dismiss() {
        dismissCount += 1
    }

    func announce(_ text: String) {
        announcements.append(text)
    }

    func repositionIfVisible() {}

    func positionChanged(_ position: OverlayPosition) {
        positions.append(position)
    }
}

@MainActor
final class FakeOverlayScheduler: DictationOverlayScheduling {
    final class Handle: DictationOverlayScheduledTask {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    struct Job {
        let id: Int
        let deadline: Double
        let action: @MainActor () -> Void
        let handle: Handle
    }

    let clock: UITestClock
    private(set) var jobs: [Job] = []
    private var nextID = 0

    init(clock: UITestClock) { self.clock = clock }

    func schedule(
        after seconds: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> any DictationOverlayScheduledTask {
        let handle = Handle()
        jobs.append(Job(id: nextID, deadline: clock.now + seconds, action: action, handle: handle))
        nextID += 1
        return handle
    }

    func advance(by delta: Double) {
        let target = clock.now + delta
        while true {
            let due = jobs
                .filter { !$0.handle.cancelled && $0.deadline <= target }
                .min { lhs, rhs in
                    lhs.deadline == rhs.deadline ? lhs.id < rhs.id : lhs.deadline < rhs.deadline
                }
            guard let due else { break }
            jobs.removeAll { $0.id == due.id }
            clock.now = max(clock.now, due.deadline)
            due.action()
        }
        clock.now = max(clock.now, target)
    }

    var pendingCount: Int {
        jobs.filter { !$0.handle.cancelled && $0.deadline > clock.now }.count
    }
}

nonisolated final class TestAudioLevelReader: AudioLevelReading, @unchecked Sendable {
    private let lock = NSLock()
    private var measurement: AudioLevelMeasurement?

    func latestMeasurement() -> AudioLevelMeasurement? {
        lock.lock()
        defer { lock.unlock() }
        return measurement
    }

    func set(_ measurement: AudioLevelMeasurement?) {
        lock.lock()
        self.measurement = measurement
        lock.unlock()
    }
}

@MainActor
final class FakeHistoryScheduler: HistoryPopoverScheduling {
    final class Handle: HistoryPopoverScheduledTask {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    struct Job {
        let id: Int
        let deadline: Double
        let action: @MainActor () -> Void
        let handle: Handle
    }

    let clock: UITestClock
    private(set) var jobs: [Job] = []
    private var nextID = 0

    init(clock: UITestClock) { self.clock = clock }

    func schedule(
        after seconds: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> any HistoryPopoverScheduledTask {
        let handle = Handle()
        jobs.append(Job(id: nextID, deadline: clock.now + seconds, action: action, handle: handle))
        nextID += 1
        return handle
    }

    func advance(by delta: Double) {
        let target = clock.now + delta
        while true {
            let due = jobs
                .filter { !$0.handle.cancelled && $0.deadline <= target }
                .min { lhs, rhs in
                    lhs.deadline == rhs.deadline ? lhs.id < rhs.id : lhs.deadline < rhs.deadline
                }
            guard let due else { break }
            jobs.removeAll { $0.id == due.id }
            clock.now = max(clock.now, due.deadline)
            due.action()
        }
        clock.now = max(clock.now, target)
    }
}
