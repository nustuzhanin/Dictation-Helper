//
//  SpeechHygieneStore.swift
//  dictation helper
//

import Combine
import Foundation

nonisolated enum SpeechHygienePeriod: String, CaseIterable, Identifiable, Sendable {
    case day
    case week
    case month
    case allTime

    var id: String { rawValue }
}

nonisolated struct SpeechHygieneStats: Equatable, Sendable {    let period: SpeechHygienePeriod
    let wordCount: Int
    let fillerCount: Int
    let dictationCount: Int
    let topWords: [FillerWordCount]
    let previousRatePer100Words: Double?

    var ratePer100Words: Double {
        guard wordCount > 0 else { return 0 }
        return Double(fillerCount) / Double(wordCount) * 100
    }

    var delta: Double? {
        guard let previousRatePer100Words else { return nil }
        return ratePer100Words - previousRatePer100Words
    }

    var isEmpty: Bool { dictationCount == 0 }

    var topWord: FillerWordCount? { topWords.first }
}

nonisolated struct SpeechDailyRate: Identifiable, Equatable, Sendable {
    let day: Date
    let rate: Double
    let fillerCount: Int
    let wordCount: Int

    var id: Date { day }
}

/// Per-dictation counters kept only for time-of-day comparison windows. No
/// dictated text is stored here.
nonisolated struct SpeechHygieneSession: Codable, Equatable, Sendable {
    let timestamp: Date
    let wordCount: Int
    let fillerCount: Int
}

/// Daily aggregates for filler-word statistics. Only counts are stored; the
/// dictated text never enters this store. Records are kept locally for about a
/// year and pruned beyond that.
nonisolated struct SpeechHygieneRecord: Codable, Equatable, Sendable {
    let dayKey: String
    var wordCount: Int
    var fillerCount: Int
    var dictationCount: Int
    var counts: [String: Int]
    /// Optional for backward compatibility with earlier saves.
    var sessions: [SpeechHygieneSession]?
    /// Unique filler entries in order of first appearance (stable tie-break).
    var firstSeen: [String]?

    var ratePer100Words: Double {
        guard wordCount > 0 else { return 0 }
        return Double(fillerCount) / Double(wordCount) * 100
    }
}

@MainActor
final class SpeechHygieneStore: ObservableObject {
    @Published private(set) var records: [SpeechHygieneRecord] = []

    private let defaults: UserDefaults
    private let storageKey: String
    let calendar: Calendar
    let now: () -> Date
    private let resetStorage: (() throws -> Void)?
    private let maxDays = 400
    private let lastReportKey = "speechHygieneLastReportDay"

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "speechHygieneStats",
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init,
        resetStorage: (() throws -> Void)? = nil
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.calendar = calendar
        self.now = now
        self.resetStorage = resetStorage
        load()
    }

    func record(_ analysis: FillerAnalysis, at date: Date? = nil) {
        guard analysis.wordCount > 0 else { return }
        let timestamp = date ?? now()
        let key = dayKey(for: timestamp)
        let index = records.firstIndex { $0.dayKey == key }
        let session = SpeechHygieneSession(
            timestamp: timestamp,
            wordCount: analysis.wordCount,
            fillerCount: analysis.fillerCount
        )
        let newWords = analysis.firstSeen.filter { word in
            (analysis.counts[word] ?? 0) > 0
        }

        if let index {
            // Legacy records had daily totals but no session list. Seed one
            // synthetic session for the old totals before appending.
            if records[index].sessions == nil {
                let dayStart = dayDate(forKey: key) ?? timestamp
                records[index].sessions = [SpeechHygieneSession(
                    timestamp: dayStart,
                    wordCount: records[index].wordCount,
                    fillerCount: records[index].fillerCount
                )]
            }
            records[index].wordCount += analysis.wordCount
            records[index].fillerCount += analysis.fillerCount
            records[index].dictationCount += 1
            records[index].sessions?.append(session)
            for (word, count) in analysis.counts {
                records[index].counts[word, default: 0] += count
            }
            var order = records[index].firstSeen ?? records[index].counts.keys.sorted()
            for word in newWords where !order.contains(word) {
                order.append(word)
            }
            records[index].firstSeen = order
        } else {
            var order: [String] = []
            for word in newWords where !order.contains(word) {
                order.append(word)
            }
            for word in analysis.counts.keys where !order.contains(word) {
                order.append(word)
            }
            records.append(SpeechHygieneRecord(
                dayKey: key,
                wordCount: analysis.wordCount,
                fillerCount: analysis.fillerCount,
                dictationCount: 1,
                counts: analysis.counts,
                sessions: [session],
                firstSeen: order
            ))
        }

        prune()
        save()
    }

    func stats(for period: SpeechHygienePeriod, now: Date? = nil) -> SpeechHygieneStats {
        let date = now ?? self.now()
        let periodRecords = records(in: period, now: date)
        let previousRecords = records(in: period, now: shifted(period: period, from: date, by: -1))

        var counts: [String: Int] = [:]
        var wordCount = 0
        var fillerCount = 0
        var dictationCount = 0
        for record in periodRecords {
            wordCount += record.wordCount
            fillerCount += record.fillerCount
            dictationCount += record.dictationCount
            for (word, count) in record.counts {
                counts[word, default: 0] += count
            }
        }

        let topWords = counts
            .map { FillerWordCount(word: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.word < rhs.word
            }
            .prefix(5)
            .map { $0 }

        let previousRate: Double? = {
            guard period != .allTime else { return nil }
            let previousWordCount = previousRecords.reduce(0) { $0 + $1.wordCount }
            let previousFillerCount = previousRecords.reduce(0) { $0 + $1.fillerCount }
            guard previousWordCount > 0 else { return nil }
            return Double(previousFillerCount) / Double(previousWordCount) * 100
        }()

        return SpeechHygieneStats(
            period: period,
            wordCount: wordCount,
            fillerCount: fillerCount,
            dictationCount: dictationCount,
            topWords: topWords,
            previousRatePer100Words: previousRate
        )
    }

    func stats(forDay day: Date) -> SpeechHygieneStats {
        let key = dayKey(for: day)
        let records = records.filter { $0.dayKey == key }
        var counts: [String: Int] = [:]
        var wordCount = 0
        var fillerCount = 0
        var dictationCount = 0
        for record in records {
            wordCount += record.wordCount
            fillerCount += record.fillerCount
            dictationCount += record.dictationCount
            for (word, count) in record.counts {
                counts[word, default: 0] += count
            }
        }
        let topWords = counts
            .map { FillerWordCount(word: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.word < rhs.word
            }
            .prefix(5)
            .map { $0 }

        return SpeechHygieneStats(
            period: .day,
            wordCount: wordCount,
            fillerCount: fillerCount,
            dictationCount: dictationCount,
            topWords: topWords,
            previousRatePer100Words: nil
        )
    }

    /// Consecutive active days under the goal. Days without dictation are
    /// skipped rather than treated as failures, so a rest day does not wipe the
    /// streak. A day above the goal ends it.
    func streak(goalRate: Double, now: Date? = nil) -> Int {
        let goal = max(goalRate, 0.01)
        let today = calendar.startOfDay(for: now ?? self.now())
        var day = today
        var streak = 0

        for _ in 0..<maxDays {
            let key = dayKey(for: day)
            if let record = records.first(where: { $0.dayKey == key }) {
                guard record.ratePer100Words <= goal else { break }
                streak += 1
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return streak
    }

    func recentDailyRates(days: Int, now: Date? = nil) -> [SpeechDailyRate] {
        guard days > 0 else { return [] }
        let end = calendar.startOfDay(for: now ?? self.now())
        var result: [SpeechDailyRate] = []
        result.reserveCapacity(days)

        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: end) else { continue }
            let key = dayKey(for: day)
            if let record = records.first(where: { $0.dayKey == key }) {
                result.append(SpeechDailyRate(
                    day: day,
                    rate: record.ratePer100Words,
                    fillerCount: record.fillerCount,
                    wordCount: record.wordCount
                ))
            } else {
                result.append(SpeechDailyRate(day: day, rate: 0, fillerCount: 0, wordCount: 0))
            }
        }
        return result
    }

    func dailyReport(now: Date? = nil) -> SpeechHygieneStats? {
        let current = now ?? self.now()
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: current) else {
            return nil
        }
        let stats = stats(forDay: yesterday)
        guard !stats.isEmpty else { return nil }
        // Dismissal is stored for the specific yesterday date and hides the
        // card until the local day advances.
        if defaults.string(forKey: lastReportKey) == dayKey(for: yesterday) {
            return nil
        }
        return stats
    }

    var hasUnseenDailyReport: Bool {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now()) else {
            return false
        }
        let stats = stats(forDay: yesterday)
        guard !stats.isEmpty else { return false }
        return defaults.string(forKey: lastReportKey) != dayKey(for: yesterday)
    }

    func markDailyReportSeen(now: Date? = nil) {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now ?? self.now()) else {
            return
        }
        defaults.set(dayKey(for: yesterday), forKey: lastReportKey)
    }

    /// Atomically clears statistics, achievements and the yesterday report
    /// state. History and settings live elsewhere and are never touched.
    func reset() throws {
        let previousRecords = records
        let previousData = defaults.data(forKey: storageKey)
        let previousReport = defaults.string(forKey: lastReportKey)
        do {
            if let resetStorage {
                try resetStorage()
            }
        } catch {
            records = previousRecords
            if let previousData {
                defaults.set(previousData, forKey: storageKey)
            } else {
                defaults.removeObject(forKey: storageKey)
            }
            if let previousReport {
                defaults.set(previousReport, forKey: lastReportKey)
            } else {
                defaults.removeObject(forKey: lastReportKey)
            }
            throw error
        }
        records = []
        defaults.removeObject(forKey: storageKey)
        defaults.removeObject(forKey: lastReportKey)
    }

    // MARK: - Persistence

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode([SpeechHygieneRecord].self, from: data) else {
            records = []
            return
        }
        records = saved.sorted { $0.dayKey < $1.dayKey }
    }

    private func save() {
        records.sort { $0.dayKey < $1.dayKey }
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: storageKey)
    }

    private func prune() {
        guard let oldest = calendar.date(byAdding: .day, value: -maxDays, to: now()) else {
            return
        }
        let oldestKey = dayKey(for: oldest)
        records.removeAll { $0.dayKey < oldestKey }
    }

    // MARK: - Calendar helpers

    private func records(in period: SpeechHygienePeriod, now date: Date) -> [SpeechHygieneRecord] {
        guard let interval = interval(for: period, containing: date) else {
            return records
        }
        return records.filter { record in
            guard let day = dayDate(forKey: record.dayKey) else { return false }
            // DateInterval.contains includes the end date; aggregates are
            // keyed by midnight, so the first day of the next period must not
            // leak into the previous one.
            return day >= interval.start && day < interval.end
        }
    }

    private func interval(for period: SpeechHygienePeriod, containing date: Date) -> DateInterval? {
        switch period {
        case .day:
            return calendar.dateInterval(of: .day, for: date)
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: date)
        case .month:
            return calendar.dateInterval(of: .month, for: date)
        case .allTime:
            return nil
        }
    }

    private func shifted(period: SpeechHygienePeriod, from date: Date, by value: Int) -> Date {
        switch period {
        case .day:
            return calendar.date(byAdding: .day, value: value, to: date) ?? date
        case .week:
            return calendar.date(byAdding: .weekOfYear, value: value, to: date) ?? date
        case .month:
            return calendar.date(byAdding: .month, value: value, to: date) ?? date
        case .allTime:
            return date
        }
    }

    private func dayKey(for date: Date) -> String {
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
