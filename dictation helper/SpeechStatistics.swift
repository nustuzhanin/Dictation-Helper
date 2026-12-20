//
//  SpeechStatistics.swift
//  dictation helper
//
//  Pure aggregation and presentation rules for the v3 speech statistics
//  window. All period sums are computed from the stored counters; no original
//  dictated text is ever read or persisted here.
//

import Combine
import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Formatting helpers

nonisolated enum SpeechStatisticsFormatting {
    /// Rounds halves away from zero and formats with a decimal comma in RU.
    static func rounded(_ value: Double, digits: Int = 1) -> Double {
        let factor = pow(10.0, Double(digits))
        return (value * factor).rounded(.toNearestOrAwayFromZero) / factor
    }

    static func decimal(_ value: Double, language: InterfaceLanguage, digits: Int = 1) -> String {
        let roundedValue = rounded(value, digits: digits)
        let normalized = abs(roundedValue) < 0.5 / pow(10.0, Double(digits)) ? 0 : roundedValue
        var text = String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), normalized)
        if language == .ru {
            text = text.replacingOccurrences(of: ".", with: ",")
        }
        if text.hasPrefix("-") && Double(text.replacingOccurrences(of: ",", with: ".")) == 0 {
            text.removeFirst()
        }
        return text
    }

    static func signed(_ value: Double, language: InterfaceLanguage, digits: Int = 1) -> String {
        let roundedValue = rounded(value, digits: digits)
        if roundedValue == 0 {
            return decimal(0, language: language, digits: digits)
        }
        let sign = roundedValue < 0 ? "−" : "+"
        return sign + decimal(abs(roundedValue), language: language, digits: digits)
    }

    static func rate(_ value: Double, language: InterfaceLanguage) -> String {
        decimal(value, language: language)
    }

    static func ruPlural(_ count: Int, one: String, few: String, many: String) -> String {
        let mod10 = abs(count) % 10
        let mod100 = abs(count) % 100
        if mod10 == 1 && mod100 != 11 { return one }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return few }
        return many
    }

    static func days(_ count: Int, language: InterfaceLanguage) -> String {
        if language == .ru {
            return "\(count) \(ruPlural(count, one: "день", few: "дня", many: "дней"))"
        }
        return count == 1 ? "1 day" : "\(count) days"
    }

    static func periodWord(_ period: SpeechHygienePeriod, language: InterfaceLanguage) -> String {
        switch (period, language) {
        case (.day, .ru): return "за день"
        case (.week, .ru): return "за неделю"
        case (.month, .ru): return "за месяц"
        case (.allTime, .ru): return "за всё время"
        case (.day, .en): return "vs last day"
        case (.week, .en): return "vs last week"
        case (.month, .en): return "vs last month"
        case (.allTime, .en): return "all time"
        }
    }

    static func localizedCalendar(_ calendar: Calendar, language: InterfaceLanguage) -> Calendar {
        var copy = calendar
        copy.locale = Locale(identifier: language == .ru ? "ru_RU" : "en_US_POSIX")
        return copy
    }

    static func longDay(_ date: Date, calendar: Calendar, language: InterfaceLanguage) -> String {
        let formatter = DateFormatter()
        formatter.calendar = localizedCalendar(calendar, language: language)
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: language == .ru ? "ru_RU" : "en_US_POSIX")
        formatter.dateFormat = language == .ru ? "d MMMM" : "MMMM d"
        return formatter.string(from: date)
    }

    static func weekdayShort(_ date: Date, calendar: Calendar, language: InterfaceLanguage) -> String {
        let formatter = DateFormatter()
        formatter.calendar = localizedCalendar(calendar, language: language)
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: language == .ru ? "ru_RU" : "en_US_POSIX")
        formatter.dateFormat = "E"
        var text = formatter.string(from: date)
        text = text.replacingOccurrences(of: ".", with: "")
        if text.count > 2 {
            text = String(text.prefix(2)).capitalized
        }
        if language == .ru {
            text = String(text.prefix(1)).capitalized + text.dropFirst()
        } else {
            text = text.uppercased() // Mo, Tu... displayed as Mo, Tu
            text = String(text.prefix(2))
        }
        return text
    }

    static func monthShort(_ date: Date, calendar: Calendar, language: InterfaceLanguage) -> String {
        let formatter = DateFormatter()
        formatter.calendar = localizedCalendar(calendar, language: language)
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: language == .ru ? "ru_RU" : "en_US_POSIX")
        formatter.dateFormat = "LLL"
        var text = formatter.string(from: date).replacingOccurrences(of: ".", with: "")
        if language == .ru {
            text = String(text.prefix(3))
        } else {
            text = String(text.prefix(3))
        }
        return text.lowercased()
    }

    static func axisLabel(
        for bucket: SpeechChartBucket,
        period: SpeechHygienePeriod,
        calendar: Calendar,
        language: InterfaceLanguage
    ) -> String {
        switch period {
        case .week:
            return weekdayShort(bucket.startDate, calendar: calendar, language: language)
        case .day:
            return weekdayShort(bucket.startDate, calendar: calendar, language: language)
        case .month:
            let day = calendar.component(.day, from: bucket.startDate)
            return "\(day)"
        case .allTime:
            let start = monthShort(bucket.startDate, calendar: calendar, language: language)
            if bucket.endDate > bucket.startDate,
               let next = calendar.date(byAdding: .month, value: 1, to: bucket.startDate),
               bucket.endDate.timeIntervalSince(next) > 60 * 60 * 24 * 20 {
                let endMonth = calendar.date(byAdding: .month, value: -1, to: bucket.endDate) ?? bucket.startDate
                return "\(start)–\(monthShort(endMonth, calendar: calendar, language: language))"
            }
            return start
        }
    }

    static func tooltip(for bucket: SpeechChartBucket, calendar: Calendar, language: InterfaceLanguage) -> String {
        let date = longDay(bucket.startDate, calendar: calendar, language: language)
        let rate = bucket.ratePer100Words.map { decimal($0, language: language) } ?? "—"
        return "\(date), N=\(bucket.wordCount), F=\(bucket.fillerCount), \(rate)"
    }
}

// MARK: - Delta and goal presentation

nonisolated enum SpeechTrend: Equatable, Sendable {
    case improved
    case worsened
    case unchanged
    case noComparison
    case noData
}

nonisolated struct SpeechDeltaPresentation: Equatable, Sendable {
    let text: String
    let trend: SpeechTrend
}

nonisolated struct SpeechGoalPresentation: Equatable, Sendable {
    let text: String
    let isAboveGoal: Bool
    let isReached: Bool
}

nonisolated enum SpeechStatisticsText {
    static func delta(
        rate: Double?,
        previous: Double?,
        period: SpeechHygienePeriod,
        language: InterfaceLanguage
    ) -> SpeechDeltaPresentation {
        guard let rate else {
            return SpeechDeltaPresentation(
                text: language == .ru ? "Нет данных" : "No data",
                trend: .noData
            )
        }
        guard let previous else {
            return SpeechDeltaPresentation(
                text: language == .ru ? "Нет сравнения" : "No comparison",
                trend: .noComparison
            )
        }
        let delta = rate - previous
        let roundedValue = SpeechStatisticsFormatting.rounded(delta)
        if roundedValue == 0 {
            return SpeechDeltaPresentation(
                text: language == .ru ? "Без изменений" : "No change",
                trend: .unchanged
            )
        }
        let arrow = roundedValue < 0 ? "↓" : "↑"
        let amount = SpeechStatisticsFormatting.decimal(abs(roundedValue), language: language)
        let word = SpeechStatisticsFormatting.periodWord(period, language: language)
        return SpeechDeltaPresentation(
            text: "\(arrow) \(amount) \(word)",
            trend: roundedValue < 0 ? .improved : .worsened
        )
    }

    static func goal(rate: Double?, goal: Double, language: InterfaceLanguage) -> SpeechGoalPresentation? {
        guard let rate else { return nil }
        let diff = rate - goal
        if abs(diff) < 1e-9 {
            return SpeechGoalPresentation(
                text: language == .ru ? "Цель достигнута" : "Goal reached",
                isAboveGoal: false,
                isReached: true
            )
        }
        if diff > 0 {
            if diff < 0.05 {
                return SpeechGoalPresentation(
                    text: language == .ru
                        ? "Выше цели менее чем на 0,1"
                        : "Just above the goal (under 0.1)",
                    isAboveGoal: true,
                    isReached: false
                )
            }
            let amount = SpeechStatisticsFormatting.decimal(diff, language: language)
            return SpeechGoalPresentation(
                text: language == .ru ? "На \(amount) выше цели" : "\(amount) above the goal",
                isAboveGoal: true,
                isReached: false
            )
        }
        let amount = SpeechStatisticsFormatting.decimal(abs(diff), language: language)
        return SpeechGoalPresentation(
            text: language == .ru ? "На \(amount) ниже цели" : "\(amount) below the goal",
            isAboveGoal: false,
            isReached: false
        )
    }

    static func rateValue(_ rate: Double?, language: InterfaceLanguage) -> String {
        guard let rate else { return "—" }
        return SpeechStatisticsFormatting.rate(rate, language: language)
    }

    static func goalValue(_ goal: Double, language: InterfaceLanguage) -> String {
        SpeechStatisticsFormatting.decimal(goal, language: language)
    }

    static func goalDescription(_ goal: Double, language: InterfaceLanguage) -> String {
        language == .ru
            ? "\(SpeechStatisticsFormatting.decimal(goal, language: language)) на 100 слов"
            : "\(SpeechStatisticsFormatting.decimal(goal, language: language)) per 100 words"
    }

    static func streakValue(_ streak: Int?, language: InterfaceLanguage) -> String {
        guard let streak else { return "—" }
        return SpeechStatisticsFormatting.days(streak, language: language)
    }

    static func streakDetail(hasData: Bool, language: InterfaceLanguage) -> String {
        if language == .ru {
            return hasData ? "в пределах цели" : "—"
        }
        return hasData ? "within the goal" : "—"
    }
}

// MARK: - Statistics structures

nonisolated struct SpeechWordFrequency: Identifiable, Equatable, Sendable {
    let word: String
    let count: Int
    let firstSeenIndex: Int

    var id: String { word }

    func fillWidth(scale: CGFloat = 350, maxCount: Int) -> CGFloat {
        guard maxCount > 0 else { return 0 }
        return scale * CGFloat(count) / CGFloat(maxCount)
    }
}

nonisolated struct SpeechChartBucket: Identifiable, Equatable, Sendable {
    let id: String
    let startDate: Date
    let endDate: Date
    let wordCount: Int
    let fillerCount: Int
    let ratePer100Words: Double?

    var hasData: Bool { wordCount > 0 }
}

nonisolated struct SpeechChartScale: Equatable, Sendable {
    let upperBound: Double
    let step: Double
    let intervals: Int
    let goal: Double

    var goalFraction: Double {
        guard upperBound > 0 else { return 0 }
        return min(max(goal / upperBound, 0), 1)
    }

    func fraction(for rate: Double) -> Double {
        guard upperBound > 0 else { return 0 }
        return min(max(rate / upperBound, 0), 1)
    }

    static func make(goal: Double, maximumRate: Double?) -> SpeechChartScale {
        let safeGoal = max(goal, 0)
        let maximum = max(maximumRate ?? 0, 0)
        let reference = max(safeGoal, maximum)
        guard reference > 0 else {
            return SpeechChartScale(upperBound: 6, step: 1, intervals: 6, goal: safeGoal)
        }
        let target = reference * 1.1
        if target <= 6.0 + 1e-9 {
            let upper = max(6.0, ceil(target - 1e-9))
            let step: Double
            let intervals: Int
            switch upper {
            case ...6: step = 1; intervals = Int(upper)
            case ...7: step = 1; intervals = 7
            case ...10: step = 2; intervals = Int(ceil(upper / 2))
            default: step = 2; intervals = Int(ceil(upper / 2))
            }
            return SpeechChartScale(upperBound: Double(intervals) * step, step: step, intervals: intervals, goal: safeGoal)
        }

        // Choose a 1/2/5 × 10^k step that gives 4...7 intervals and keeps the
        // upper bound above every bar.
        let exponent = floor(log10(target))
        var fallback: SpeechChartScale?
        for power in stride(from: Int(exponent) - 2, through: Int(exponent) + 2, by: 1) {
            let base = pow(10.0, Double(power))
            for multiplier in [1.0, 2.0, 5.0] {
                let step = multiplier * base
                let upper = ceil((target - 1e-9) / step) * step
                let intervals = Int((upper / step).rounded())
                if (4...7).contains(intervals) {
                    return SpeechChartScale(upperBound: upper, step: step, intervals: intervals, goal: safeGoal)
                }
                if fallback == nil || abs(intervals - 5) < abs(fallback!.intervals - 5) {
                    fallback = SpeechChartScale(upperBound: upper, step: step, intervals: intervals, goal: safeGoal)
                }
            }
        }
        return fallback ?? SpeechChartScale(upperBound: target, step: target / 5, intervals: 5, goal: safeGoal)
    }
}

nonisolated struct SpeechPeriodStatistics: Equatable, Sendable {
    let period: SpeechHygienePeriod
    let goal: Double
    let wordCount: Int
    let fillerCount: Int
    let dictationCount: Int
    let ratePer100Words: Double?
    let previousRatePer100Words: Double?
    let topWords: [SpeechWordFrequency]
    let streakDays: Int?
    let buckets: [SpeechChartBucket]
    let chartScale: SpeechChartScale

    var isEmpty: Bool { wordCount == 0 }
    var delta: Double? {
        guard let ratePer100Words, let previousRatePer100Words else { return nil }
        return ratePer100Words - previousRatePer100Words
    }
}


// MARK: - Chart label helpers

nonisolated enum SpeechChartLabels {
    /// At most seven non-overlapping X labels: every bucket for a week, a
    /// sparse evenly spread subset for months and long all-time series.
    static func visibleIndices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 7 { return Array(0..<count) }
        let target = 7
        let step = Double(count - 1) / Double(target - 1)
        var result: [Int] = []
        for index in 0..<target {
            let value = Int((Double(index) * step).rounded())
            if result.last != value { result.append(value) }
        }
        return result
    }
}

// MARK: - Aggregator

nonisolated struct SpeechStatisticsAggregator: Sendable {
    let records: [SpeechHygieneRecord]
    let calendar: Calendar

    init(records: [SpeechHygieneRecord], calendar: Calendar) {
        self.records = records
        self.calendar = calendar
    }

    func statistics(for period: SpeechHygienePeriod, now: Date, goal: Double) -> SpeechPeriodStatistics {
        let interval = periodInterval(period, now: now)
        let sessions = sessionsInPeriod(period, interval: interval, now: now)
        let wordCount = sessions.reduce(0) { $0 + $1.wordCount }
        let fillerCount = sessions.reduce(0) { $0 + $1.fillerCount }
        let dictationCount = sessions.count
        let rate = wordCount > 0 ? Double(fillerCount) / Double(wordCount) * 100 : nil

        let previousRate: Double? = {
            guard let interval, period != .allTime else { return nil }
            let previousStart = shiftedStart(period, from: interval.start)
            let elapsed = max(0, min(now, interval.end).timeIntervalSince(interval.start))
            let previousEnd = interval.start
            let cutoff = min(previousStart.addingTimeInterval(elapsed), previousEnd)
            let previous = sessionsInRange(from: previousStart, to: cutoff, now: now)
            let n = previous.reduce(0) { $0 + $1.wordCount }
            let f = previous.reduce(0) { $0 + $1.fillerCount }
            guard n > 0 else { return nil }
            return Double(f) / Double(n) * 100
        }()

        let topWords = topWords(period, interval: interval, now: now)
        let streak = streakDays(period, interval: interval, now: now, goal: goal)
        let buckets = chartBuckets(period, interval: interval, now: now)
        let maximumRate = buckets.compactMap(\.ratePer100Words).max()
        let scale = SpeechChartScale.make(goal: goal, maximumRate: maximumRate)

        return SpeechPeriodStatistics(
            period: period,
            goal: goal,
            wordCount: wordCount,
            fillerCount: fillerCount,
            dictationCount: dictationCount,
            ratePer100Words: rate,
            previousRatePer100Words: previousRate,
            topWords: topWords,
            streakDays: streak,
            buckets: buckets,
            chartScale: scale
        )
    }

    // MARK: Calendar intervals

    private func periodInterval(_ period: SpeechHygienePeriod, now: Date) -> DateInterval? {
        switch period {
        case .day:
            return calendar.dateInterval(of: .day, for: now)
        case .week:
            var weekCalendar = calendar
            weekCalendar.firstWeekday = 2
            weekCalendar.minimumDaysInFirstWeek = 4
            return weekCalendar.dateInterval(of: .weekOfYear, for: now)
        case .month:
            return calendar.dateInterval(of: .month, for: now)
        case .allTime:
            return nil
        }
    }

    private func shiftedStart(_ period: SpeechHygienePeriod, from start: Date) -> Date {
        switch period {
        case .day:
            return calendar.date(byAdding: .day, value: -1, to: start) ?? start
        case .week:
            return calendar.date(byAdding: .day, value: -7, to: start) ?? start
        case .month:
            return calendar.date(byAdding: .month, value: -1, to: start) ?? start
        case .allTime:
            return start
        }
    }

    // MARK: Sessions

    private func recordSessions(_ record: SpeechHygieneRecord) -> [SpeechHygieneSession] {
        if let sessions = record.sessions, !sessions.isEmpty {
            return sessions
        }
        guard let day = dayDate(forKey: record.dayKey) else { return [] }
        return [SpeechHygieneSession(timestamp: day, wordCount: record.wordCount, fillerCount: record.fillerCount)]
    }

    private func allSessions() -> [SpeechHygieneSession] {
        records.flatMap(recordSessions)
    }

    private func sessionsInRange(from start: Date, to end: Date, now: Date) -> [SpeechHygieneSession] {
        allSessions().filter { session in
            session.timestamp >= start && session.timestamp < end && session.timestamp <= now
        }
    }

    private func sessionsInPeriod(_ period: SpeechHygienePeriod, interval: DateInterval?, now: Date) -> [SpeechHygieneSession] {
        guard let interval else {
            return allSessions().filter { $0.timestamp <= now }
        }
        return sessionsInRange(from: interval.start, to: interval.end, now: now)
    }

    // MARK: Top words

    private func topWords(_ period: SpeechHygienePeriod, interval: DateInterval?, now: Date) -> [SpeechWordFrequency] {
        var totals: [String: Int] = [:]
        var order: [String] = []
        var seen: Set<String> = []

        let orderedRecords = records.sorted { $0.dayKey < $1.dayKey }
        for record in orderedRecords {
            let relevant: Bool
            if let interval {
                relevant = recordSessions(record).contains { session in
                    session.timestamp >= interval.start && session.timestamp < interval.end && session.timestamp <= now
                }
            } else {
                relevant = recordSessions(record).contains { $0.timestamp <= now }
            }
            guard relevant else { continue }
            let recordOrder = record.firstSeen ?? record.counts.keys.sorted()
            for word in recordOrder where seen.contains(word) == false {
                seen.insert(word)
                order.append(word)
            }
            for (word, count) in record.counts {
                totals[word, default: 0] += count
                if seen.contains(word) == false {
                    seen.insert(word)
                    order.append(word)
                }
            }
        }

        let orderIndex = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return totals
            .filter { $0.value > 0 }
            .map { SpeechWordFrequency(word: $0.key, count: $0.value, firstSeenIndex: orderIndex[$0.key] ?? Int.max) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.firstSeenIndex < rhs.firstSeenIndex
            }
            .prefix(5)
            .map { $0 }
    }

    // MARK: Streak

    private func streakDays(_ period: SpeechHygienePeriod, interval: DateInterval?, now: Date, goal: Double) -> Int? {
        let today = calendar.startOfDay(for: now)
        let byDay = Dictionary(uniqueKeysWithValues: records.compactMap { record -> (Date, SpeechHygieneRecord)? in
            guard let day = dayDate(forKey: record.dayKey) else { return nil }
            return (day, record)
        })

        let candidates: [Date]
        if let interval {
            candidates = byDay.keys.filter { day in
                day >= interval.start && day < interval.end && day <= today && (byDay[day]?.wordCount ?? 0) > 0
            }
        } else {
            candidates = byDay.keys.filter { $0 <= today && (byDay[$0]?.wordCount ?? 0) > 0 }
        }
        guard let lastDay = candidates.max() else { return nil }

        var count = 0
        var day = lastDay
        while let record = byDay[day], record.wordCount > 0 {
            let rate = Double(record.fillerCount) / Double(record.wordCount) * 100
            guard rate <= goal + 1e-9 else { break }
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = calendar.startOfDay(for: previous)
        }
        return count
    }

    // MARK: Chart buckets

    private func chartBuckets(_ period: SpeechHygienePeriod, interval: DateInterval?, now: Date) -> [SpeechChartBucket] {
        switch period {
        case .day:
            let day = calendar.startOfDay(for: now)
            return [makeDayBucket(day, now: now)]
        case .week, .month:
            guard let interval else { return [] }
            let today = calendar.startOfDay(for: now)
            let lastDay = min(
                calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end,
                today
            )
            var buckets: [SpeechChartBucket] = []
            var day = calendar.startOfDay(for: interval.start)
            while day <= lastDay && day < interval.end {
                buckets.append(makeDayBucket(day, now: now))
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = calendar.startOfDay(for: next)
            }
            return buckets
        case .allTime:
            let todayStart = calendar.startOfDay(for: now)
            let recordDays = records.compactMap { record -> Date? in
                guard record.wordCount > 0, let day = dayDate(forKey: record.dayKey), day <= todayStart else { return nil }
                return day
            }
            guard let earliest = recordDays.min() else { return [] }
            guard let earliestMonth = calendar.dateInterval(of: .month, for: earliest)?.start,
                  let currentMonth = calendar.dateInterval(of: .month, for: now)?.start else { return [] }
            var months: [Date] = []
            var month = earliestMonth
            while month <= currentMonth {
                months.append(month)
                guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
                month = next
            }
            guard !months.isEmpty else { return [] }
            let groupCount = months.count > 24 ? Int(ceil(Double(months.count) / 24.0)) : months.count
            let baseSize = months.count / groupCount
            let remainder = months.count % groupCount
            var buckets: [SpeechChartBucket] = []
            var index = 0
            for group in 0..<groupCount {
                let size = baseSize + (group < remainder ? 1 : 0)
                guard index + size <= months.count else { break }
                let start = months[index]
                let endMonthStart = index + size < months.count ? months[index + size] : nil
                let end = endMonthStart
                    ?? calendar.date(byAdding: .month, value: 1, to: months[index + size - 1])
                    ?? start
                let sessions = sessionsInRange(from: start, to: end, now: now)
                let n = sessions.reduce(0) { $0 + $1.wordCount }
                let f = sessions.reduce(0) { $0 + $1.fillerCount }
                let id = "all-\(group)-\(dayKey(start))"
                buckets.append(SpeechChartBucket(
                    id: id,
                    startDate: start,
                    endDate: end,
                    wordCount: n,
                    fillerCount: f,
                    ratePer100Words: n > 0 ? Double(f) / Double(n) * 100 : nil
                ))
                index += size
            }
            return buckets
        }
    }

    private func makeDayBucket(_ dayStart: Date, now: Date) -> SpeechChartBucket {
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let sessions = sessionsInRange(from: dayStart, to: dayEnd, now: now)
        let n = sessions.reduce(0) { $0 + $1.wordCount }
        let f = sessions.reduce(0) { $0 + $1.fillerCount }
        return SpeechChartBucket(
            id: "day-\(dayKey(dayStart))",
            startDate: dayStart,
            endDate: dayEnd,
            wordCount: n,
            fillerCount: f,
            ratePer100Words: n > 0 ? Double(f) / Double(n) * 100 : nil
        )
    }

    // MARK: Day keys

    private func dayKey(_ date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private func dayDate(forKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

// MARK: - Achievements

nonisolated struct SpeechAchievement: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let icon: String
    let condition: String
    let isEarned: Bool

    /// VoiceOver and hover both expose the service-provided condition.
    var accessibilityLabel: String { "\(title). \(condition)" }
}

@MainActor
protocol SpeechAchievementProviding: AnyObject {
    func achievements(
        records: [SpeechHygieneRecord],
        goal: Double,
        now: Date,
        calendar: Calendar,
        texts: Texts
    ) -> [SpeechAchievement]
}

nonisolated enum SpeechAchievementID {
    static let firstCleanDay = "firstCleanDay"
    static let sevenDayStreak = "sevenDayStreak"
    static let personalBest = "personalBest"
}

@MainActor
final class LiveSpeechAchievementProvider: SpeechAchievementProviding {
    func achievements(
        records: [SpeechHygieneRecord],
        goal: Double,
        now: Date,
        calendar: Calendar,
        texts: Texts
    ) -> [SpeechAchievement] {
        let withData = records.filter { $0.wordCount > 0 }

        // Rule 1 (existing app rule): at least one recorded day with no fillers.
        let hasCleanDay = withData.contains { $0.fillerCount == 0 }

        // Rule 2: seven consecutive local days with data at or under the goal.
        var hasSevenDayRun = false
        if withData.count >= 7 {
            let byDay = Dictionary(uniqueKeysWithValues: withData.compactMap { record -> (Date, SpeechHygieneRecord)? in
                guard let day = Self.dayDate(record.dayKey, calendar: calendar) else { return nil }
                return (day, record)
            })
            for day in byDay.keys {
                var run = 0
                var cursor = day
                while let record = byDay[cursor],
                      Double(record.fillerCount) / Double(record.wordCount) * 100 <= goal + 1e-9 {
                    run += 1
                    if run >= 7 { break }
                    guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
                    cursor = calendar.startOfDay(for: previous)
                }
                if run >= 7 {
                    hasSevenDayRun = true
                    break
                }
            }
        }

        // Rule 3 (existing app rule): personal best is the current local day
        // being at least as good as every stored day, with at least two days.
        let todayStart = calendar.startOfDay(for: now)
        let todayRecord = withData.first { Self.dayDate($0.dayKey, calendar: calendar) == todayStart }
        let bestRate = withData.map(\.ratePer100Words).min()
        let isPersonalBest: Bool = {
            guard withData.count > 1, let todayRecord, let bestRate else { return false }
            return todayRecord.ratePer100Words <= bestRate
        }()

        return [
            SpeechAchievement(
                id: SpeechAchievementID.firstCleanDay,
                title: texts.speechBadgeFirstClean,
                icon: "checkmark.seal.fill",
                condition: texts.speechAchievementFirstCleanCondition,
                isEarned: hasCleanDay
            ),
            SpeechAchievement(
                id: SpeechAchievementID.sevenDayStreak,
                title: texts.speechBadgeSevenStreak,
                icon: "flame.fill",
                condition: texts.speechAchievementSevenStreakCondition,
                isEarned: hasSevenDayRun
            ),
            SpeechAchievement(
                id: SpeechAchievementID.personalBest,
                title: texts.speechBadgeRecord,
                icon: "star.fill",
                condition: texts.speechAchievementPersonalBestCondition,
                isEarned: isPersonalBest
            ),
        ]
    }

    private static func dayDate(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

// MARK: - Async statistics provider and window model

@MainActor
protocol SpeechStatisticsProviding: AnyObject {
    func statistics(for period: SpeechHygienePeriod, goal: Double) async -> SpeechPeriodStatistics
}

@MainActor
final class LiveSpeechStatisticsProvider: SpeechStatisticsProviding {
    private let store: SpeechHygieneStore

    init(store: SpeechHygieneStore) {
        self.store = store
    }

    func statistics(for period: SpeechHygienePeriod, goal: Double) async -> SpeechPeriodStatistics {
        SpeechStatisticsAggregator(records: store.records, calendar: store.calendar)
            .statistics(for: period, now: store.now(), goal: goal)
    }
}

@MainActor
final class SpeechStatisticsModel: ObservableObject {
    let model: DictationModel
    let provider: any SpeechStatisticsProviding
    let achievementProvider: any SpeechAchievementProviding
    let calendar: Calendar
    let maximumContentHeight: CGFloat?
    let windowSize: CGSize

    @Published private(set) var period: SpeechHygienePeriod
    @Published private(set) var statistics: SpeechPeriodStatistics?
    @Published private(set) var revision = 0
    @Published private(set) var achievements: [SpeechAchievement] = []
    @Published var hoveredBucketID: String?
    @Published private(set) var resetError: String?
    @Published var isShowingSpeechReset = false

    private var requestID = 0
    private var loadTask: Task<Void, Never>?

    init(
        model: DictationModel,
        provider: (any SpeechStatisticsProviding)? = nil,
        achievementProvider: (any SpeechAchievementProviding)? = nil,
        initialPeriod: SpeechHygienePeriod = .week,
        calendar: Calendar? = nil,
        windowSize: CGSize = SpeechStatsLayout.windowSize(visibleFrameHeight: 1000)
    ) {
        self.model = model
        self.provider = provider ?? LiveSpeechStatisticsProvider(store: model.speechHygiene)
        self.achievementProvider = achievementProvider ?? LiveSpeechAchievementProvider()
        self.period = initialPeriod
        self.calendar = calendar ?? model.speechHygiene.calendar
        self.windowSize = windowSize
        self.maximumContentHeight = windowSize.height
        refreshAchievements()
    }

    @discardableResult
    func reload() -> Task<Void, Never> {
        scheduleLoad(for: period)
    }

    @discardableResult
    func select(_ newPeriod: SpeechHygienePeriod) -> Task<Void, Never>? {
        guard newPeriod != period else { return nil }
        period = newPeriod
        hoveredBucketID = nil
        return scheduleLoad(for: newPeriod)
    }

    @discardableResult
    private func scheduleLoad(for requested: SpeechHygienePeriod) -> Task<Void, Never> {
        requestID += 1
        let request = requestID
        let goal = model.settings.speechGoalRate
        loadTask?.cancel()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.provider.statistics(for: requested, goal: goal)
            guard !Task.isCancelled, request == self.requestID else { return }
            self.statistics = result
            self.refreshAchievements()
            self.revision += 1
        }
        loadTask = task
        return task
    }

    func refreshForGoalChange() {
        reload()
    }

    func refreshAchievements() {
        achievements = achievementProvider.achievements(
            records: model.speechHygiene.records,
            goal: model.settings.speechGoalRate,
            now: model.speechHygiene.now(),
            calendar: calendar,
            texts: model.settings.texts
        )
    }

    var hoveredBucket: SpeechChartBucket? {
        guard let hoveredBucketID else { return nil }
        return statistics?.buckets.first { $0.id == hoveredBucketID }
    }

    func hover(_ bucket: SpeechChartBucket) {
        hoveredBucketID = bucket.id
    }

    func handleEscape() {
        hoveredBucketID = nil
    }

    func tooltip(for bucket: SpeechChartBucket) -> String {
        SpeechStatisticsFormatting.tooltip(
            for: bucket,
            calendar: calendar,
            language: model.settings.interfaceLanguage
        )
    }

    var hoveredTooltip: String? {
        guard let hoveredBucket else { return nil }
        return tooltip(for: hoveredBucket)
    }

    func requestSpeechReset() {
        isShowingSpeechReset = true
    }

    func cancelSpeechReset() {
        isShowingSpeechReset = false
    }

    @discardableResult
    func resetSpeechStatistics() -> Bool {
        isShowingSpeechReset = false
        let succeeded = model.performSpeechReset()
        if succeeded {
            resetError = nil
            _ = reload()
        } else {
            resetError = model.speechResetError
        }
        return succeeded
    }

    func refreshYesterday() {
        model.refreshSpeechReport()
    }
}

// MARK: - Window and view geometry

nonisolated enum SpeechStatsLayout {
    static let baseFrameSize = CGSize(width: 600, height: 824)
    static let visibleFrameInset: CGFloat = 24
    static let sidePadding: CGFloat = 20
    static let groupWidth: CGFloat = 560
    static let groupPadding: CGFloat = 16
    static let periodPickerWidth: CGFloat = 400
    static let periodPickerHeight: CGFloat = 32
    static let summaryHeight: CGFloat = 108
    static let chartHeight: CGFloat = 200
    static let ratingHeight: CGFloat = 168
    static let achievementsHeight: CGFloat = 58
    static let yesterdayHeight: CGFloat = 82
    static let resetHeight: CGFloat = 28
    static let sectionSpacing: CGFloat = 14
    static let pinnedHeaderHeight: CGFloat = 96
    static let chartPlotHeight: CGFloat = 124
    static let chartPlotWidth: CGFloat = 430
    static let goalReserveWidth: CGFloat = 68
    static let ratingScaleWidth: CGFloat = 350
    static let chartTransitionDuration: TimeInterval = 0.16

    static func windowSize(visibleFrameHeight: CGFloat) -> CGSize {
        let maximumHeight = max(240, visibleFrameHeight - visibleFrameInset)
        return CGSize(width: baseFrameSize.width, height: min(baseFrameSize.height, maximumHeight))
    }

    static func windowSize(for visibleFrame: NSRect) -> CGSize {
        windowSize(visibleFrameHeight: visibleFrame.height)
    }
}
