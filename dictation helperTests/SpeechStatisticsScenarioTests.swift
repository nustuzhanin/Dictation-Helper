//
//  SpeechStatisticsScenarioTests.swift
//  dictation helperTests
//
//  Automated T01–T20 scenarios from the v3 plan. Aggregates are tested without
//  UI; window/model tests use the existing fakes and manual calendar/clock.
//

import Foundation
import Testing
@testable import Dictation_Helper

private struct ResetFailure: LocalizedError {
    var errorDescription: String? { "Storage rejected reset" }
}

@MainActor
@Suite("UI v3 speech statistics scenarios")
struct SpeechStatisticsScenarioTests {
    private let cal = UIv3Fixtures.moscowCalendar()

    private func aggregator(_ records: [SpeechHygieneRecord]) -> SpeechStatisticsAggregator {
        SpeechStatisticsAggregator(records: records, calendar: cal)
    }

    @Test("T01 Неделя")
    func t01Week() {
        let stats = W7Fixture.statistics(.week)
        #expect(stats.wordCount == 1030)
        #expect(stats.fillerCount == 34)
        #expect(SpeechStatisticsFormatting.decimal(stats.ratePer100Words!, language: .ru) == "3,3")
        let delta = SpeechStatisticsText.delta(
            rate: stats.ratePer100Words,
            previous: stats.previousRatePer100Words,
            period: .week,
            language: .ru
        )
        #expect(delta.text == "↓ 1,7 за неделю")
        #expect(delta.trend == .improved)
        #expect(stats.previousRatePer100Words.map { abs($0 - 5.0) < 0.0001 } == true)
        let goal = SpeechStatisticsText.goal(rate: stats.ratePer100Words, goal: 3.0, language: .ru)
        #expect(goal?.text == "На 0,3 выше цели")
        #expect(goal?.isAboveGoal == true)
        #expect(stats.streakDays == 0)
    }

    @Test("T02 Взвешивание")
    func t02Weighting() {
        let day1 = UIv3Fixtures.date(2026, 12, 14, calendar: cal)
        let day2 = UIv3Fixtures.date(2026, 12, 15, calendar: cal)
        let records = [
            UIv3Fixtures.record(day1, words: 10, fillers: 1, calendar: cal),
            UIv3Fixtures.record(day2, words: 990, fillers: 9, calendar: cal),
        ]
        let stats = aggregator(records).statistics(
            for: .week,
            now: UIv3Fixtures.date(2026, 12, 15, hour: 23, calendar: cal),
            goal: 3.0
        )
        #expect(stats.wordCount == 1000)
        #expect(stats.fillerCount == 10)
        #expect(abs((stats.ratePer100Words ?? 0) - 1.0) < 0.0001)
        #expect(abs((stats.ratePer100Words ?? 0) - 100.0 * 10.0 / 1000.0) < 0.0001)
    }

    @Test("T03 Нет записей")
    func t03EmptyPeriod() {
        let stats = aggregator([]).statistics(for: .week, now: UIv3Fixtures.w7Now, goal: 3.0)
        #expect(stats.isEmpty)
        #expect(stats.wordCount == 0)
        #expect(stats.ratePer100Words == nil)
        #expect(stats.previousRatePer100Words == nil)
        #expect(stats.streakDays == nil)
        #expect(stats.topWords.isEmpty)
        #expect(!stats.ratePer100Words.debugDescription.contains("nan"))
        #expect(stats.buckets.allSatisfy { !$0.hasData && $0.ratePer100Words == nil })
        #expect(SpeechStatisticsText.rateValue(stats.ratePer100Words, language: .ru) == "—")
        #expect(SpeechStatisticsText.delta(rate: nil, previous: nil, period: .week, language: .ru).trend == .noData)
        #expect(SpeechStatisticsText.goal(rate: nil, goal: 3.0, language: .ru) == nil)
        #expect(SpeechStatisticsText.streakValue(stats.streakDays, language: .ru) == "—")
    }

    @Test("T04 Чистый день")
    func t04CleanDay() {
        let day = UIv3Fixtures.date(2026, 12, 19, calendar: cal)
        let records = [UIv3Fixtures.record(day, words: 100, fillers: 0, calendar: cal)]
        let stats = aggregator(records).statistics(for: .day, now: day, goal: 3.0)
        #expect(SpeechStatisticsFormatting.decimal(stats.ratePer100Words!, language: .ru) == "0,0")
        #expect(SpeechStatisticsFormatting.days(1, language: .ru) == "1 день")
        #expect(stats.streakDays == 1)
        #expect(stats.topWords.isEmpty)
        #expect(!stats.isEmpty)
        #expect(stats.buckets.count == 1)
        #expect(stats.buckets[0].hasData)
        #expect(stats.buckets[0].ratePer100Words == 0)
        // Presentation shows the clean-day message rather than "No data".
        let message = Texts(language: .ru).speechNoFillersDetected
        #expect(message == "Слов-паразитов не обнаружено")
        let delta = SpeechStatisticsText.delta(
            rate: stats.ratePer100Words,
            previous: stats.previousRatePer100Words,
            period: .day,
            language: .ru
        )
        #expect(delta.text == "Нет сравнения")
    }

    @Test("T05 Порог")
    func t05Threshold() {
        let day = UIv3Fixtures.date(2026, 12, 19, calendar: cal)
        let records = [UIv3Fixtures.record(day, words: 100, fillers: 3, calendar: cal)]
        let stats = aggregator(records).statistics(for: .day, now: day, goal: 3.0)
        let goal = SpeechStatisticsText.goal(rate: stats.ratePer100Words, goal: 3.0, language: .ru)
        #expect(goal?.text == "Цель достигнута")
        #expect(goal?.isAboveGoal == false)
        #expect(goal?.isReached == true)
        #expect(stats.streakDays == 1)
    }

    @Test("T06 Точность")
    func t06Precision() {
        let day = UIv3Fixtures.date(2026, 12, 19, calendar: cal)
        let records = [UIv3Fixtures.record(day, words: 10000, fillers: 301, calendar: cal)]
        let stats = aggregator(records).statistics(for: .day, now: day, goal: 3.0)
        #expect(SpeechStatisticsFormatting.decimal(stats.ratePer100Words!, language: .ru) == "3,0")
        let goal = SpeechStatisticsText.goal(rate: stats.ratePer100Words, goal: 3.0, language: .ru)
        #expect(goal?.text == "Выше цели менее чем на 0,1")
        #expect(goal?.isAboveGoal == true)
        #expect(stats.streakDays == 0)
    }

    @Test("T07 Вчера")
    func t07Yesterday() async {
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.w7Now },
            speechCalendar: cal,
            speechInitialRecords: UIv3Fixtures.w7Records()
        )
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        let state = SpeechStatisticsModel(model: model, calendar: cal)
        await state.reload().value
        model.refreshSpeechReport()

        let weekReport = model.yesterdaySpeechReport
        #expect(weekReport?.wordCount == 39)
        #expect(weekReport?.fillerCount == 4)
        #expect(SpeechStatisticsFormatting.decimal(weekReport?.ratePer100Words ?? 0, language: .ru) == "10,3")
        #expect(weekReport?.topWord?.word == "вот")
        #expect(weekReport?.topWord?.count == 2)

        await state.select(.day)?.value
        model.refreshSpeechReport()
        let dayReport = model.yesterdaySpeechReport
        #expect(dayReport?.fillerCount == 4)
        #expect(SpeechStatisticsFormatting.decimal(dayReport?.ratePer100Words ?? 0, language: .ru) == "10,3")
        #expect(dayReport?.topWord?.word == "вот")
        #expect(dayReport?.topWord?.count == 2)
    }

    @Test("T08 Закрытие отчёта")
    func t08DismissReport() {
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.w7Now },
            speechCalendar: cal,
            speechInitialRecords: UIv3Fixtures.w7Records()
        )
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        model.refreshSpeechReport()
        #expect(model.yesterdaySpeechReport != nil)
        #expect(model.hasUnseenSpeechReport)

        model.markSpeechReportSeen()
        #expect(model.yesterdaySpeechReport == nil)
        #expect(!model.hasUnseenSpeechReport)

        // Restart with the same defaults: dismissal survives.
        let reloaded = SpeechHygieneStore(
            defaults: env.defaults,
            storageKey: "testSpeechHygiene",
            calendar: cal,
            now: { UIv3Fixtures.w7Now }
        )
        #expect(reloaded.dailyReport() == nil)
        #expect(reloaded.records.count == 8)

        // Next local day: 20 December becomes "yesterday" and has data.
        let nextDay = UIv3Fixtures.date(2026, 12, 21, hour: 10, calendar: cal)
        let report = reloaded.dailyReport(now: nextDay)
        #expect(report?.fillerCount == 5)
        #expect(report?.wordCount == 120)
        #expect(reloaded.records.count == 8)
    }

    @Test("T09 Рейтинг")
    func t09Rating() {
        let stats = W7Fixture.statistics(.week)
        #expect(stats.topWords.map(\.word) == ["вот", "то есть", "в принципе", "ну", "как бы"])
        #expect(stats.topWords.map(\.count) == [12, 12, 4, 4, 2])
        let maxCount = stats.topWords.map(\.count).max() ?? 1
        let widths = stats.topWords.map { $0.fillWidth(scale: 350, maxCount: maxCount) }
        let expected: [CGFloat] = [350, 350, 350 * 4 / 12, 350 * 4 / 12, 350 * 2 / 12]
        for (actual, wanted) in zip(widths, expected) {
            #expect(abs(actual - wanted) <= 1)
        }
        #expect(stats.topWords.count == 5)
    }

    @Test("T10 Подсказка")
    func t10Tooltip() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        env.settings.interfaceLanguage = .ru
        let provider = ImmediateStatisticsProvider()
        let week = W7Fixture.statistics(.week)
        provider.results[.week] = week
        let state = SpeechStatisticsModel(model: model, provider: provider, calendar: cal)
        await state.reload().value

        let saturday = week.buckets[5]
        #expect(cal.component(.day, from: saturday.startDate) == 19)
        #expect(saturday.wordCount == 39)
        #expect(saturday.fillerCount == 4)
        let tooltip = SpeechStatisticsFormatting.tooltip(for: saturday, calendar: cal, language: .ru)
        #expect(tooltip == "19 декабря, N=39, F=4, 10,3")

        state.hover(saturday)
        #expect(state.hoveredTooltip == tooltip)
        state.handleEscape()
        #expect(state.hoveredBucketID == nil)
        #expect(state.hoveredTooltip == nil)
    }

    @Test("T11 Смена периода")
    func t11PeriodRace() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        let provider = DelayedStatisticsProvider()
        let state = SpeechStatisticsModel(model: model, provider: provider, calendar: cal)
        let day = W7Fixture.statistics(.day)
        let month = W7Fixture.statistics(.month)
        let allTime = W7Fixture.statistics(.allTime)

        _ = state.select(.day)
        _ = state.select(.month)
        _ = state.select(.allTime)
        for _ in 0..<10 { await Task.yield() }
        #expect(provider.pending.count == 3)

        provider.resume(period: .allTime, with: allTime)
        for _ in 0..<5 { await Task.yield() }
        provider.resume(period: .month, with: month)
        for _ in 0..<5 { await Task.yield() }
        provider.resume(period: .day, with: day)
        for _ in 0..<10 { await Task.yield() }

        #expect(state.period == .allTime)
        #expect(state.statistics?.period == .allTime)
        #expect(state.statistics?.wordCount == allTime.wordCount)
        #expect(state.statistics?.topWords == allTime.topWords)
        #expect(state.statistics?.previousRatePer100Words == nil)
        #expect(state.statistics?.buckets == allTime.buckets)
        #expect(state.revision == 1)
    }

    @Test("T12 Серия")
    func t12Streak() {
        let d1 = UIv3Fixtures.date(2026, 1, 5, calendar: cal)
        let d3 = UIv3Fixtures.date(2026, 1, 7, calendar: cal)
        let d4 = UIv3Fixtures.date(2026, 1, 8, calendar: cal)
        let records = [
            UIv3Fixtures.record(d1, words: 100, fillers: 2, calendar: cal),
            UIv3Fixtures.record(d3, words: 100, fillers: 3, calendar: cal),
            UIv3Fixtures.record(d4, words: 100, fillers: 1, calendar: cal),
        ]
        let now = UIv3Fixtures.date(2026, 1, 8, hour: 23, calendar: cal)
        let stats = aggregator(records).statistics(for: .day, now: now, goal: 3.0)
        #expect(stats.streakDays == 2)
        #expect(SpeechStatisticsText.streakValue(stats.streakDays, language: .ru) == "2 дня")
    }

    @Test("T13 Достижения")
    func t13Achievements() async {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        let fake = FakeAchievementProvider()
        fake.achievementsToReturn = [
            SpeechAchievement(id: SpeechAchievementID.firstCleanDay, title: "Первый чистый день", icon: "checkmark.seal.fill", condition: "Условие A", isEarned: true),
            SpeechAchievement(id: SpeechAchievementID.sevenDayStreak, title: "7 дней подряд", icon: "flame.fill", condition: "Условие B", isEarned: false),
            SpeechAchievement(id: SpeechAchievementID.personalBest, title: "Личный рекорд", icon: "star.fill", condition: "Условие C", isEarned: false),
        ]
        let state = SpeechStatisticsModel(model: model, achievementProvider: fake, calendar: cal)
        await state.reload().value
        #expect(state.achievements.count == 3)
        #expect(state.achievements[0].isEarned)
        #expect(!state.achievements[1].isEarned)
        #expect(!state.achievements[2].isEarned)
        #expect(state.achievements.map(\.condition) == ["Условие A", "Условие B", "Условие C"])
        #expect(state.achievements[0].accessibilityLabel == "Первый чистый день. Условие A")
        #expect(state.achievements[1].icon == "flame.fill")
        #expect(state.achievements[2].icon == "star.fill")
    }

    @Test("T14 Отмена сброса")
    func t14CancelReset() async {
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.w7Now },
            speechCalendar: cal,
            speechInitialRecords: UIv3Fixtures.w7Records()
        )
        env.routePasteTarget()
        env.settings.speechGoalRate = 3.0
        let model = DictationModel(environment: env.environment)
        for (index, item) in UIv3Fixtures.h12Texts.enumerated() {
            model.history.add(item.1, createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60))
        }
        let recordsBefore = env.speechHygiene.records
        let historyBefore = model.history.entries
        let settingsModel = SettingsModel(model: model)
        let statisticsModel = SpeechStatisticsModel(model: model, calendar: cal)
        await statisticsModel.reload().value

        // Speech tab entry: open dialog, then Cancel/Escape.
        settingsModel.requestSpeechReset()
        #expect(settingsModel.isShowingSpeechReset)
        settingsModel.cancelSpeechReset()
        #expect(!settingsModel.isShowingSpeechReset)
        #expect(env.speechHygiene.records == recordsBefore)
        #expect(model.history.entries == historyBefore)

        // Statistics entry: open dialog, then Cancel/Escape.
        statisticsModel.requestSpeechReset()
        #expect(statisticsModel.isShowingSpeechReset)
        statisticsModel.cancelSpeechReset()
        #expect(!statisticsModel.isShowingSpeechReset)
        #expect(env.speechHygiene.records == recordsBefore)
        #expect(model.history.entries == historyBefore)
        #expect(env.speechHygiene.records.count == 8)
        #expect(model.history.entries.count == 12)
        #expect(model.speechResetError == nil)
    }

    @Test("T15 Подтверждение")
    func t15ConfirmReset() {
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.w7Now },
            speechCalendar: cal,
            speechInitialRecords: UIv3Fixtures.w7Records()
        )
        env.routePasteTarget()
        env.settings.speechGoalRate = 3.0
        env.settings.speechDailyReportEnabled = true
        env.settings.speechHygieneEnabled = true
        let model = DictationModel(environment: env.environment)
        for (index, item) in UIv3Fixtures.h12Texts.enumerated() {
            model.history.add(item.1, createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60))
        }
        model.refreshSpeechReport()
        #expect(model.yesterdaySpeechReport != nil)

        let success = model.performSpeechReset()
        #expect(success)
        #expect(env.speechHygiene.records.isEmpty)
        #expect(model.yesterdaySpeechReport == nil)
        #expect(!model.hasUnseenSpeechReport)
        #expect(model.history.entries.count == 12)
        #expect(model.history.entries.first?.text.hasPrefix("План встречи") == true)
        #expect(model.settings.speechGoalRate == 3.0)
        #expect(model.settings.speechDailyReportEnabled)
        #expect(model.settings.speechHygieneEnabled)
        let provider = LiveSpeechAchievementProvider()
        let achievementsAfterReset = provider.achievements(
            records: env.speechHygiene.records,
            goal: model.settings.speechGoalRate,
            now: UIv3Fixtures.w7Now,
            calendar: cal,
            texts: Texts(language: .ru)
        )
        #expect(achievementsAfterReset.allSatisfy { !$0.isEarned })

        // Reload from the same defaults after "restart".
        let reloaded = SpeechHygieneStore(
            defaults: env.defaults,
            storageKey: "testSpeechHygiene",
            calendar: cal,
            now: { UIv3Fixtures.w7Now }
        )
        #expect(reloaded.records.isEmpty)
        #expect(reloaded.dailyReport() == nil)
        let reloadedHistory = env.reloadHistory()
        #expect(reloadedHistory.entries.count == 12)
        let reloadedSettings = AppSettings(defaults: env.defaults, preferredLanguage: "en-US")
        #expect(reloadedSettings.speechGoalRate == 3.0)
        #expect(reloadedSettings.speechDailyReportEnabled)
    }

    @Test("T16 Ошибка сброса")
    func t16ResetFailure() {
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.w7Now },
            speechCalendar: cal,
            speechResetStorage: { throw ResetFailure() },
            speechInitialRecords: UIv3Fixtures.w7Records()
        )
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        model.refreshSpeechReport()
        let before = env.speechHygiene.records
        let defaultsDataBefore = env.defaults.data(forKey: "testSpeechHygiene")

        let success = model.performSpeechReset()
        #expect(!success)
        #expect(model.speechResetError?.isEmpty == false)
        #expect(env.speechHygiene.records == before)
        #expect(env.defaults.data(forKey: "testSpeechHygiene") == defaultsDataBefore)
        #expect(model.yesterdaySpeechReport != nil)
        let reloaded = SpeechHygieneStore(
            defaults: env.defaults,
            storageKey: "testSpeechHygiene",
            calendar: cal,
            now: { UIv3Fixtures.w7Now }
        )
        #expect(reloaded.records == before)
    }

    @Test("T17 Низкий экран")
    func t17LowScreen() {
        let size = SpeechStatsLayout.windowSize(visibleFrameHeight: 720)
        #expect(size == CGSize(width: 600, height: 696))
        #expect(size.height <= 696)
        #expect(SpeechStatsLayout.pinnedHeaderHeight == 96)
        #expect(SpeechStatsLayout.sidePadding * 2 + SpeechStatsLayout.groupWidth <= size.width)

        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        let controller = SpeechStatsWindowController(model: model, visibleFrameHeight: 720)
        #expect(controller.window?.frame.size.height == 696)
        #expect(controller.window?.frame.size.width == 600)
        #expect(controller.window?.styleMask.contains(.resizable) == false)
    }

    @Test("T18 Границы")
    func t18Boundaries() {
        let calendar = UIv3Fixtures.utcCalendar()
        let env = TestEnvironment(
            speechNow: { UIv3Fixtures.date(2026, 12, 20, hour: 12, calendar: calendar) },
            speechCalendar: calendar
        )
        let lastInstant = UIv3Fixtures.date(2026, 12, 19, hour: 23, minute: 59, second: 59, calendar: calendar)
        let firstInstant = UIv3Fixtures.date(2026, 12, 20, hour: 0, minute: 0, second: 0, calendar: calendar)
        env.speechHygiene.record(FillerAnalysis(wordCount: 100, fillerCount: 1, counts: ["ну": 1]), at: lastInstant)
        env.speechHygiene.record(FillerAnalysis(wordCount: 200, fillerCount: 2, counts: ["вот": 2]), at: firstInstant)

        #expect(env.speechHygiene.records.map(\.dayKey) == ["2026-12-19", "2026-12-20"])
        let firstDay = SpeechStatisticsAggregator(records: env.speechHygiene.records, calendar: calendar)
            .statistics(for: .day, now: lastInstant, goal: 3.0)
        let secondDay = SpeechStatisticsAggregator(records: env.speechHygiene.records, calendar: calendar)
            .statistics(for: .day, now: firstInstant, goal: 3.0)
        #expect(firstDay.wordCount == 100)
        #expect(firstDay.fillerCount == 1)
        #expect(secondDay.wordCount == 200)
        #expect(secondDay.fillerCount == 2)
        #expect(firstDay.wordCount + secondDay.wordCount == 300)
    }

    @Test("T19 Сравнение")
    func t19ComparisonPrefix() {
        let calendar = UIv3Fixtures.utcCalendar()
        let now = UIv3Fixtures.date(2026, 12, 16, hour: 12, calendar: calendar) // Wednesday
        let records = [
            // Previous week: Monday, Wednesday 11:59 included; 12:00 excluded.
            UIv3Fixtures.record(UIv3Fixtures.date(2026, 12, 7, hour: 10, calendar: calendar), words: 100, fillers: 5, calendar: calendar),
            UIv3Fixtures.record(UIv3Fixtures.date(2026, 12, 9, hour: 11, minute: 59, calendar: calendar), words: 100, fillers: 5, calendar: calendar),
            // Later event on Wednesday exactly at 12:00 and Thursday are excluded.
            SpeechHygieneRecord(
                dayKey: "2026-12-09", wordCount: 100, fillerCount: 100, dictationCount: 2,
                counts: ["вот": 50],
                sessions: [
                    SpeechHygieneSession(timestamp: UIv3Fixtures.date(2026, 12, 9, hour: 11, minute: 59, calendar: calendar), wordCount: 100, fillerCount: 5),
                    SpeechHygieneSession(timestamp: UIv3Fixtures.date(2026, 12, 9, hour: 12, minute: 0, calendar: calendar), wordCount: 100, fillerCount: 100),
                ],
                firstSeen: ["вот"]
            ),
            // That combined record has 200 words total; reconstruct previous week
            // cleanly with a separate record for Monday and a separate Dec 9 record.
        ]
        // Build clean data: Mon Dec 7 10:00 (100/5), Wed Dec 9 11:59 (100/5) + later (100/100) in one day record.
        let current = UIv3Fixtures.record(
            UIv3Fixtures.date(2026, 12, 14, hour: 10, calendar: calendar),
            words: 100, fillers: 3, calendar: calendar
        )
        let monday = SpeechHygieneRecord(
            dayKey: "2026-12-07", wordCount: 100, fillerCount: 5, dictationCount: 1,
            counts: ["вот": 5],
            sessions: [SpeechHygieneSession(timestamp: UIv3Fixtures.date(2026, 12, 7, hour: 10, calendar: calendar), wordCount: 100, fillerCount: 5)],
            firstSeen: ["вот"]
        )
        let wednesday = SpeechHygieneRecord(
            dayKey: "2026-12-09", wordCount: 200, fillerCount: 105, dictationCount: 2,
            counts: ["вот": 105],
            sessions: [
                SpeechHygieneSession(timestamp: UIv3Fixtures.date(2026, 12, 9, hour: 11, minute: 59, calendar: calendar), wordCount: 100, fillerCount: 5),
                SpeechHygieneSession(timestamp: UIv3Fixtures.date(2026, 12, 9, hour: 12, minute: 0, calendar: calendar), wordCount: 100, fillerCount: 100),
            ],
            firstSeen: ["вот"]
        )
        _ = records
        let stats = SpeechStatisticsAggregator(records: [monday, wednesday, current], calendar: calendar)
            .statistics(for: .week, now: now, goal: 3.0)
        // Previous window: Mon 7 Dec 00:00 .. Wed 9 Dec 12:00 exclusive -> 200 words, 10 fillers = 5.0.
        #expect(stats.previousRatePer100Words.map { abs($0 - 5.0) < 0.0001 } == true)
        #expect(stats.wordCount == 100)
        #expect(stats.fillerCount == 3)
    }

    @Test("T20 Масштаб")
    func t20Scale() {
        let stats = W7Fixture.statistics(.week)
        #expect(stats.buckets.count == 7)
        #expect(SpeechChartLabels.visibleIndices(count: 7) == Array(0..<7))
        #expect(stats.chartScale.upperBound >= 11.3)
        #expect((4...7).contains(stats.chartScale.intervals))
        let saturday = stats.buckets[5]
        let saturdayRate = saturday.ratePer100Words ?? 0
        #expect(abs(saturdayRate - 256.0 / 25.0) < 0.0001 || abs(saturdayRate - 10.25641) < 0.001)
        #expect(stats.chartScale.fraction(for: saturdayRate) < 1)
        #expect(stats.chartScale.goal == 3.0)
        #expect(abs(stats.chartScale.goalFraction - 3.0 / stats.chartScale.upperBound) < 0.0001)
        #expect(SpeechStatisticsFormatting.axisLabel(for: saturday, period: .week, calendar: cal, language: .ru) == "Сб")
        #expect(SpeechStatisticsFormatting.decimal(saturdayRate, language: .ru) == "10,3")
    }
}
