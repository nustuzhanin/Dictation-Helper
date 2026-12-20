//
//  SpeechStatisticsTestSupport.swift
//  dictation helperTests
//
//  Deterministic copies of the H12 and W7 fixtures from tests/fixtures.json
//  plus a manual speech statistics provider used by the T scenarios.
//

import Foundation
@testable import Dictation_Helper

enum UIv3Fixtures {
    static let firstSeen = ["вот", "то есть", "в принципе", "ну", "как бы"]

    static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func moscowCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
        calendar.locale = Locale(identifier: "ru_RU")
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func date(
        _ year: Int, _ month: Int, _ day: Int,
        hour: Int = 12, minute: Int = 0, second: Int = 0,
        calendar: Calendar
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second
        ))!
    }

    static let w7Now = date(2026, 12, 20, hour: 23, minute: 59, calendar: moscowCalendar())

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func counts(_ array: [Int]) -> [String: Int] {
        var result: [String: Int] = [:]
        for (index, value) in array.enumerated() where index < firstSeen.count && value > 0 {
            result[firstSeen[index]] = value
        }
        return result
    }

    static func record(
        _ date: Date,
        words: Int,
        fillers: Int,
        countArray: [Int]? = nil,
        calendar: Calendar
    ) -> SpeechHygieneRecord {
        let counts = counts(countArray ?? Array(repeating: 0, count: firstSeen.count))
        return SpeechHygieneRecord(
            dayKey: dayKey(date, calendar: calendar),
            wordCount: words,
            fillerCount: fillers,
            dictationCount: 1,
            counts: counts,
            sessions: [SpeechHygieneSession(timestamp: date, wordCount: words, fillerCount: fillers)],
            firstSeen: firstSeen
        )
    }

    /// W7 snapshot: Sunday 20 Dec 2026 23:59 Moscow; one record per day at 12:00.
    static func w7Records() -> [SpeechHygieneRecord] {
        let cal = moscowCalendar()
        let daily: [(Int, Int, Int, [Int])] = [
            (14, 230, 6, [2, 1, 1, 1, 1]),
            (15, 150, 7, [2, 3, 1, 1, 0]),
            (16, 140, 4, [1, 2, 1, 0, 0]),
            (17, 170, 5, [2, 2, 0, 1, 0]),
            (18, 181, 3, [1, 1, 0, 1, 0]),
            (19, 39, 4, [2, 1, 1, 0, 0]),
            (20, 120, 5, [2, 2, 0, 0, 1]),
        ]
        var records = daily.enumerated().map { index, item in
            record(
                date(2026, 12, item.0, hour: 12, calendar: cal),
                words: item.1,
                fillers: item.2,
                countArray: item.3,
                calendar: cal
            )
        }
        // Previous week record: 9 Dec 2026 (inside the previous week prefix).
        records.append(record(
            date(2026, 12, 9, hour: 12, calendar: cal),
            words: 1000,
            fillers: 50,
            countArray: [20, 15, 7, 6, 2],
            calendar: cal
        ))
        _ = records
        return records
    }

    static let h12Texts: [(String, String, Int)] = [
        ("D01", "D01", 1),
        ("D02", "D02", 2),
        ("D03", "D03", 3),
        ("D04", "D04", 4),
        ("D05", "D05", 5),
        ("D06", "D06", 6),
        ("D07", "D07", 7),
        ("D08", "D08", 8),
        ("D09", "Повтор", 9),
        ("D10", "Повтор", 10),
        ("D11", "D11", 11),
        ("D12", "План встречи\n" + String(repeating: "задача ", count: 80), 12),
    ]
}

@MainActor
enum W7Fixture {
    static func statistics(
        _ period: SpeechHygienePeriod,
        goal: Double = 3.0
    ) -> SpeechPeriodStatistics {
        let cal = UIv3Fixtures.moscowCalendar()
        return SpeechStatisticsAggregator(records: UIv3Fixtures.w7Records(), calendar: cal)
            .statistics(for: period, now: UIv3Fixtures.w7Now, goal: goal)
    }
}

@MainActor
final class DelayedStatisticsProvider: SpeechStatisticsProviding {
    struct Pending {
        let period: SpeechHygienePeriod
        let goal: Double
        let continuation: CheckedContinuation<SpeechPeriodStatistics, Never>
    }

    private(set) var pending: [Pending] = []

    func statistics(for period: SpeechHygienePeriod, goal: Double) async -> SpeechPeriodStatistics {
        await withCheckedContinuation { continuation in
            pending.append(Pending(period: period, goal: goal, continuation: continuation))
        }
    }

    func resume(at index: Int, with statistics: SpeechPeriodStatistics) {
        let item = pending[index]
        item.continuation.resume(returning: statistics)
    }

    func resume(period: SpeechHygienePeriod, with statistics: SpeechPeriodStatistics) {
        guard let index = pending.firstIndex(where: { $0.period == period }) else { return }
        resume(at: index, with: statistics)
    }
}

@MainActor
final class ImmediateStatisticsProvider: SpeechStatisticsProviding {
    var results: [SpeechHygienePeriod: SpeechPeriodStatistics] = [:]
    func statistics(for period: SpeechHygienePeriod, goal: Double) async -> SpeechPeriodStatistics {
        results[period] ?? W7Fixture.statistics(period, goal: goal)
    }
}

@MainActor
final class FakeAchievementProvider: SpeechAchievementProviding {
    var achievementsToReturn: [SpeechAchievement] = []
    private(set) var callCount = 0

    func achievements(
        records: [SpeechHygieneRecord],
        goal: Double,
        now: Date,
        calendar: Calendar,
        texts: Texts
    ) -> [SpeechAchievement] {
        callCount += 1
        return achievementsToReturn
    }
}
