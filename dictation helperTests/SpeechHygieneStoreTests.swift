//
//  SpeechHygieneStoreTests.swift
//  dictation helperTests
//
//  Day/week/month aggregates, streaks, daily report state and retention. The
//  store is isolated with its own UserDefaults suite and a fixed UTC calendar.
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Speech hygiene store")
struct SpeechHygieneStoreTests {
    private nonisolated static let storageKey = "testSpeechHygieneStats"

    private nonisolated static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    private nonisolated static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        utcCalendar().date(
            from: DateComponents(year: year, month: month, day: day, hour: hour)
        )!
    }

    private func makeStore(
        now: Date = date(2026, 12, 11),
        calendar: Calendar = utcCalendar()
    ) -> (SpeechHygieneStore, TestDefaults) {
        let store = TestDefaults()
        let speech = SpeechHygieneStore(
            defaults: store.defaults,
            storageKey: Self.storageKey,
            calendar: calendar,
            now: { now }
        )
        return (speech, store)
    }

    private func analysis(words: Int, fillers: [String: Int]) -> FillerAnalysis {
        FillerAnalysis(
            wordCount: words,
            fillerCount: fillers.values.reduce(0, +),
            counts: fillers
        )
    }

    @Test("Records for the same day are aggregated")
    func sameDayAggregation() {
        let day = Self.date(2026, 12, 11)
        let (store, _) = makeStore(now: day)

        store.record(analysis(words: 100, fillers: ["ну": 2, "вот": 1]), at: day)
        store.record(analysis(words: 50, fillers: ["ну": 1]), at: day)

        let stats = store.stats(for: .day, now: day)
        #expect(stats.wordCount == 150)
        #expect(stats.fillerCount == 4)
        #expect(stats.dictationCount == 2)
        #expect(stats.topWords.map(\.word) == ["ну", "вот"])
        #expect(stats.topWords.map(\.count) == [3, 1])
        #expect(abs(stats.ratePer100Words - 4.0 / 150.0 * 100) < 0.0001)
    }

    @Test("Day, week, month and all-time periods are calculated")
    func periodStats() {
        let today = Self.date(2026, 12, 11)
        let (store, _) = makeStore(now: today)

        store.record(analysis(words: 100, fillers: ["ну": 2]), at: Self.date(2026, 12, 8))
        store.record(analysis(words: 100, fillers: ["ну": 3]), at: today)
        store.record(analysis(words: 100, fillers: ["ну": 4]), at: Self.date(2026, 12, 1))
        store.record(analysis(words: 200, fillers: ["ну": 10]), at: Self.date(2026, 11, 10))

        let day = store.stats(for: .day, now: today)
        #expect(day.wordCount == 100)
        #expect(day.fillerCount == 3)
        #expect(abs(day.ratePer100Words - 3) < 0.0001)

        let week = store.stats(for: .week, now: today)
        #expect(week.wordCount == 200)
        #expect(week.fillerCount == 5)
        #expect(abs(week.ratePer100Words - 2.5) < 0.0001)
        #expect(week.previousRatePer100Words == 4)

        let month = store.stats(for: .month, now: today)
        #expect(month.wordCount == 300)
        #expect(month.fillerCount == 9)
        #expect(abs(month.ratePer100Words - 3) < 0.0001)
        #expect(month.previousRatePer100Words == 5)

        let allTime = store.stats(for: .allTime, now: today)
        #expect(allTime.wordCount == 500)
        #expect(allTime.fillerCount == 19)
        #expect(abs(allTime.ratePer100Words - 3.8) < 0.0001)
        #expect(allTime.previousRatePer100Words == nil)
    }

    @Test("Day keys follow the injected calendar timezone")
    func timezoneBoundary() {
        var calendar = Self.utcCalendar()
        calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
        let instant = Self.date(2026, 12, 10, hour: 22)
        let (store, _) = makeStore(now: instant, calendar: calendar)

        store.record(analysis(words: 100, fillers: ["ну": 1]), at: instant)

        #expect(store.records.first?.dayKey == "2026-12-11")
        #expect(store.stats(for: .day, now: instant).wordCount == 100)
    }

    @Test("Previous period is nil when there is no baseline")
    func missingPreviousPeriod() {
        let (store, _) = makeStore()
        let today = Self.date(2026, 12, 11)
        store.record(analysis(words: 100, fillers: ["ну": 2]), at: today)

        #expect(store.stats(for: .week, now: today).previousRatePer100Words == nil)
        #expect(store.stats(for: .month, now: today).previousRatePer100Words == nil)
    }

    @Test("Streak skips rest days and counts days under the goal")
    func streakSkipsRestDays() {
        let (store, _) = makeStore(now: Self.date(2026, 12, 11))
        store.record(analysis(words: 100, fillers: ["ну": 2]), at: Self.date(2026, 12, 11))
        store.record(analysis(words: 100, fillers: ["ну": 3]), at: Self.date(2026, 12, 10))
        store.record(analysis(words: 100, fillers: ["ну": 1]), at: Self.date(2026, 12, 8))

        #expect(store.streak(goalRate: 3) == 3)
        #expect(store.streak(goalRate: 3, now: Self.date(2026, 12, 12)) == 3)
    }

    @Test("A day above the goal ends the streak")
    func streakBreaksAboveGoal() {
        let (store, _) = makeStore(now: Self.date(2026, 12, 11))
        store.record(analysis(words: 100, fillers: ["ну": 2]), at: Self.date(2026, 12, 10))
        store.record(analysis(words: 100, fillers: ["ну": 5]), at: Self.date(2026, 12, 11))

        #expect(store.streak(goalRate: 3) == 0)
    }

    @Test("Daily report covers yesterday and is shown only until dismissed")
    func dailyReportLifecycle() {
        let now = Self.date(2026, 12, 11)
        let (store, _) = makeStore(now: now)
        let yesterday = Self.date(2026, 12, 10)
        store.record(analysis(words: 100, fillers: ["ну": 4]), at: yesterday)

        let report = store.dailyReport(now: now)
        #expect(report?.fillerCount == 4)
        #expect(report?.topWord?.word == "ну")
        #expect(store.hasUnseenDailyReport)

        store.markDailyReportSeen(now: now)
        #expect(!store.hasUnseenDailyReport)

        store.record(analysis(words: 100, fillers: ["вот": 2]), at: now)
        #expect(store.dailyReport(now: Self.date(2026, 12, 12))?.fillerCount == 2)
    }

    @Test("Reset removes records and report state")
    func reset() {
        let now = Self.date(2026, 12, 11)
        let (store, defaults) = makeStore(now: now)
        store.record(analysis(words: 100, fillers: ["ну": 1]), at: Self.date(2026, 12, 10))
        store.markDailyReportSeen(now: now)

        try? store.reset()

        #expect(store.records.isEmpty)
        #expect(store.stats(for: .allTime, now: now).isEmpty)
        #expect(!store.hasUnseenDailyReport)
        #expect(defaults.defaults.data(forKey: Self.storageKey) == nil)
    }

    @Test("Records older than the retention window are pruned")
    func retention() {
        let now = Self.date(2026, 12, 11)
        let (store, _) = makeStore(now: now)
        let calendar = Self.utcCalendar()
        let tooOld = calendar.date(byAdding: .day, value: -401, to: now)!
        let kept = calendar.date(byAdding: .day, value: -399, to: now)!

        store.record(analysis(words: 100, fillers: ["ну": 1]), at: tooOld)
        #expect(store.records.isEmpty)

        store.record(analysis(words: 100, fillers: ["ну": 1]), at: kept)
        store.record(analysis(words: 100, fillers: ["вот": 1]), at: now)
        #expect(store.records.count == 2)
    }

    @Test("Recent daily rates include empty days as zero")
    func recentDailyRates() {
        let now = Self.date(2026, 12, 11)
        let (store, _) = makeStore(now: now)
        store.record(analysis(words: 100, fillers: ["ну": 2]), at: Self.date(2026, 12, 10))
        store.record(analysis(words: 100, fillers: ["ну": 4]), at: now)

        let rates = store.recentDailyRates(days: 3, now: now)
        #expect(rates.count == 3)
        #expect(rates[0].wordCount == 0)
        #expect(abs(rates[1].rate - 2) < 0.0001)
        #expect(abs(rates[2].rate - 4) < 0.0001)
    }

    @Test("Only aggregates are persisted, never the dictated text")
    func neverPersistsFullText() {
        let day = Self.date(2026, 12, 11)
        let (store, defaults) = makeStore(now: day)
        let text = "секретная фраза ну вот короче"
        store.record(FillerAnalyzer().analyze(text), at: day)

        let data = defaults.defaults.data(forKey: Self.storageKey)
        let json = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        #expect(!json.isEmpty)
        #expect(!json.contains("секретная"))
        #expect(!json.contains("фраза"))
        #expect(json.contains("ну вот"))
        #expect(json.contains("короче"))
    }

    @Test("Analyses without words are ignored")
    func emptyAnalysisIgnored() {
        let (store, _) = makeStore()
        store.record(analysis(words: 0, fillers: ["ну": 1]), at: Self.date(2026, 12, 11))

        #expect(store.records.isEmpty)
    }
}
