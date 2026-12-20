//
//  SpeechStatsView.swift
//  dictation helper
//
//  Single vertical Speech statistics window from the v3 plan: period picker,
//  summary, chart, frequent phrases, achievements, yesterday report and the
//  shared reset entry. Data comes from SpeechStatisticsModel.
//

import AppKit
import Combine
import SwiftUI

struct SpeechStatsView: View {
    @ObservedObject var model: DictationModel
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var store: SpeechHygieneStore
    @StateObject private var state: SpeechStatisticsModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    init(model: DictationModel, statistics: SpeechStatisticsModel? = nil) {
        self.model = model
        _settings = ObservedObject(wrappedValue: model.settings)
        _store = ObservedObject(wrappedValue: model.speechHygiene)
        if let statistics {
            _state = StateObject(wrappedValue: statistics)
        } else {
            let visibleHeight = NSScreen.main?.visibleFrame.height ?? 1000
            _state = StateObject(wrappedValue: SpeechStatisticsModel(
                model: model,
                calendar: model.speechHygiene.calendar,
                windowSize: SpeechStatsLayout.windowSize(visibleFrameHeight: visibleHeight)
            ))
        }
    }

    private var texts: Texts { settings.texts }

    var body: some View {
        VStack(spacing: 0) {
            periodPicker
                .padding(.top, 48)
                .padding(.bottom, 16)
                .frame(height: 96)
                .frame(maxWidth: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: SpeechStatsLayout.sectionSpacing) {
                    if let stats = state.statistics {
                        summary(stats)
                        chartCard(stats)
                        frequentCard(stats)
                        achievementsSection
                        yesterdayCard
                        resetRow
                        if let error = state.resetError ?? model.speechResetError {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(Color(nsColor: .systemRed))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 2)
                                .accessibilityIdentifier("stats.reset.error")
                        }
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: 240)
                    }
                }
                .padding(.horizontal, SpeechStatsLayout.sidePadding)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.automatic)
        }
        .frame(width: SpeechStatsLayout.baseFrameSize.width, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AXID.Speech.root)
        .task {
            _ = await state.reload().value
        }
        .onAppear {
            model.refreshSpeechReport()
            Task { await model.refreshSpeechReportAuthorization() }
        }
        .onChange(of: settings.speechGoalRate) { _, _ in
            state.refreshForGoalChange()
        }
        .onChange(of: store.records) { _, _ in
            state.refreshForGoalChange()
        }
        .onChange(of: settings.interfaceLanguage) { _, _ in
            state.refreshForGoalChange()
        }
        .speechResetDialog(
            isPresented: $state.isShowingSpeechReset,
            model: model,
            onConfirm: { _ = state.resetSpeechStatistics() }
        )
    }

    // MARK: Period picker

    private var periodPicker: some View {
        HStack(spacing: 0) {
            ForEach(SpeechHygienePeriod.allCases) { item in
                let selected = state.period == item
                Button {
                    if let task = state.select(item) {
                        Task { await task.value }
                    }
                } label: {
                    Text(periodTitle(item))
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color(nsColor: selected ? .labelColor : .secondaryLabelColor))
                        .frame(width: SpeechStatsLayout.periodPickerWidth / 4,
                               height: SpeechStatsLayout.periodPickerHeight)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .shadow(color: .black.opacity(0.12), radius: 2, x: 0, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("stats.period.\(item.rawValue)")
            }
        }
        .frame(width: SpeechStatsLayout.periodPickerWidth, height: SpeechStatsLayout.periodPickerHeight)
        .background(
            Color.primary.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AXID.Speech.periodPicker)
    }

    private func periodTitle(_ period: SpeechHygienePeriod) -> String {
        switch period {
        case .day: return texts.speechDay
        case .week: return texts.speechWeek
        case .month: return texts.speechMonth
        case .allTime: return texts.speechAllTime
        }
    }

    // MARK: Summary

    private func summary(_ stats: SpeechPeriodStatistics) -> some View {
        let language = settings.interfaceLanguage
        let rateText = SpeechStatisticsText.rateValue(stats.ratePer100Words, language: language)
        let delta = SpeechStatisticsText.delta(
            rate: stats.ratePer100Words,
            previous: stats.previousRatePer100Words,
            period: stats.period,
            language: language
        )
        let goal = SpeechStatisticsText.goal(
            rate: stats.ratePer100Words,
            goal: settings.speechGoalRate,
            language: language
        )
        let streakText = SpeechStatisticsText.streakValue(stats.streakDays, language: language)
        let hasData = !stats.isEmpty

        return HStack(spacing: 0) {
            summaryColumn(title: texts.speechFillerWordsTitle) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(rateText)
                        .font(.system(size: 30, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityIdentifier(AXID.Speech.rate)
                    if stats.ratePer100Words != nil {
                        Text(texts.speechRateUnit)
                            .font(.system(size: 12))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .lineLimit(1)
                    }
                }
            } detail: {
                Text(delta.text)
                    .font(.system(size: 12))
                    .foregroundStyle(deltaColor(delta.trend))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier(AXID.Speech.delta)
            }

            verticalSummaryDivider

            summaryColumn(title: texts.speechGoalLabel) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(SpeechStatisticsText.goalValue(settings.speechGoalRate, language: language))
                        .font(.system(size: 30, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityIdentifier(AXID.Speech.goal)
                    Text(texts.speechRateUnit)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .lineLimit(1)
                }
            } detail: {
                if let goal {
                    Text(goal.text)
                        .font(.system(size: 12))
                        .foregroundStyle(goal.isAboveGoal ? Color(nsColor: .systemOrange) : (goal.isReached ? Color(nsColor: .systemGreen) : Color(nsColor: .secondaryLabelColor)))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text("—")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                }
            }

            verticalSummaryDivider

            summaryColumn(title: texts.speechStreakLabel) {
                Text(hasData || stats.streakDays != nil ? streakText : "—")
                    .font(.system(size: 30, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier(AXID.Speech.streak)
            } detail: {
                Text(SpeechStatisticsText.streakDetail(hasData: hasData, language: language))
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, SpeechStatsLayout.groupPadding)
        .frame(width: SpeechStatsLayout.groupWidth, height: SpeechStatsLayout.summaryHeight)
        .cardSurface(cornerRadius: 12)
    }

    private func summaryColumn<Value: View, Detail: View>(
        title: String,
        @ViewBuilder value: () -> Value,
        @ViewBuilder detail: () -> Detail
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            value()
                .frame(height: 34, alignment: .leading)
            detail()
                .frame(height: 16, alignment: .leading)
        }
        .padding(.leading, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var verticalSummaryDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: max(1 / displayScale, 0.5), height: 76)
    }

    private func deltaColor(_ trend: SpeechTrend) -> Color {
        switch trend {
        case .improved: return Color(nsColor: .systemGreen)
        case .worsened: return Color(nsColor: .systemOrange)
        case .unchanged, .noComparison, .noData: return Color(nsColor: .secondaryLabelColor)
        }
    }

    // MARK: Chart

    private func chartCard(_ stats: SpeechPeriodStatistics) -> some View {
        let buckets = stats.buckets
        let scale = stats.chartScale
        let plotHeight = SpeechStatsLayout.chartPlotHeight
        let plotWidth = SpeechStatsLayout.chartPlotWidth
        let stepX = plotWidth / CGFloat(max(buckets.count, 1))
        let barWidth = min(28, 0.55 * stepX)
        let labelIndices = Set(SpeechChartLabels.visibleIndices(count: buckets.count))

        return VStack(alignment: .leading, spacing: 0) {
            Text(texts.speechChartTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .frame(height: 18, alignment: .leading)

            Spacer(minLength: 4)

            HStack(alignment: .top, spacing: 0) {
                yAxis(scale: scale, height: plotHeight)
                    .frame(width: 30, height: plotHeight)

                ZStack(alignment: .topLeading) {
                    // Horizontal grid lines.
                    ForEach(0...max(scale.intervals, 1), id: \.self) { index in
                        let fraction = CGFloat(index) / CGFloat(max(scale.intervals, 1))
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor).opacity(0.75))
                            .frame(width: plotWidth, height: max(1 / displayScale, 0.5))
                            .offset(y: plotHeight - fraction * plotHeight)
                    }

                    // Goal dashed line.
                    let goalY = plotHeight - CGFloat(scale.goalFraction) * plotHeight
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: goalY))
                        path.addLine(to: CGPoint(x: plotWidth, y: goalY))
                    }
                    .stroke(
                        Color(nsColor: .systemOrange),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
                    .frame(width: plotWidth, height: plotHeight)

                    // Bars and zero markers.
                    ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                        let xCenter = (CGFloat(index) + 0.5) * stepX
                        if let rate = bucket.ratePer100Words {
                            if rate <= 0 {
                                Circle()
                                    .fill(Color(nsColor: .controlAccentColor))
                                    .frame(width: 4, height: 4)
                                    .position(x: xCenter, y: plotHeight - 2)
                                    .accessibilityHidden(true)
                            } else {
                                let height = max(2, CGFloat(scale.fraction(for: rate)) * plotHeight)
                                UnevenRoundedRectangle(
                                    topLeadingRadius: min(4, barWidth / 2),
                                    bottomLeadingRadius: 0,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: min(4, barWidth / 2),
                                    style: .continuous
                                )
                                .fill(Color(nsColor: .controlAccentColor))
                                .frame(width: barWidth, height: height)
                                .position(x: xCenter, y: plotHeight - height / 2)
                                .accessibilityHidden(true)
                            }
                        }

                        // Hover/focus hit area.
                        Color.clear
                            .frame(width: stepX, height: plotHeight)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    state.hover(bucket)
                                } else if state.hoveredBucketID == bucket.id {
                                    state.hoveredBucketID = nil
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(state.tooltip(for: bucket))
                            .accessibilityIdentifier(AXID.Speech.bar(Self.dateID(bucket.startDate, calendar: state.calendar)))
                            .offset(x: CGFloat(index) * stepX)
                    }

                    if let hovered = state.hoveredBucket {
                        Text(state.tooltip(for: hovered))
                            .font(.system(size: 11))
                            .foregroundStyle(Color(nsColor: .labelColor))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Color(nsColor: .controlBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                            }
                            .shadow(color: .black.opacity(0.12), radius: 4, x: 0, y: 2)
                            .padding(.leading, 6)
                            .padding(.top, 2)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier(AXID.Speech.tooltip)
                    }
                }
                .frame(width: plotWidth, height: plotHeight)
                .contentShape(Rectangle())
                .focusable()
                .onExitCommand { state.handleEscape() }
                .onKeyPress(.escape) {
                    state.handleEscape()
                    return .handled
                }

                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        Text("\(texts.speechChartGoalLabel) \(SpeechStatisticsText.goalValue(settings.speechGoalRate, language: settings.interfaceLanguage))")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(nsColor: .systemOrange))
                            .lineLimit(1)
                            .padding(.leading, 6)
                        Spacer(minLength: 0)
                    }
                    .offset(y: goalLabelOffset(scale: scale, height: plotHeight) - plotHeight / 2)
                    Spacer(minLength: 0)
                }
                .frame(width: SpeechStatsLayout.goalReserveWidth, height: plotHeight)
            }

            Spacer(minLength: 0)

            HStack(spacing: 0) {
                Color.clear.frame(width: 30)
                HStack(spacing: 0) {
                    ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                        Text(labelIndices.contains(index)
                            ? SpeechStatisticsFormatting.axisLabel(
                                for: bucket,
                                period: stats.period,
                                calendar: state.calendar,
                                language: settings.interfaceLanguage
                            )
                            : "")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: stepX, height: 14)
                    }
                }
                .frame(width: plotWidth, height: 14)
                Color.clear.frame(width: SpeechStatsLayout.goalReserveWidth)
            }
        }
        .padding(.horizontal, SpeechStatsLayout.groupPadding)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(width: SpeechStatsLayout.groupWidth, height: SpeechStatsLayout.chartHeight, alignment: .topLeading)
        .cardSurface(cornerRadius: 12)
        .animation(
            reduceMotion ? nil : .easeInOut(duration: SpeechStatsLayout.chartTransitionDuration),
            value: state.revision
        )
    }

    private func goalLabelOffset(scale: SpeechChartScale, height: CGFloat) -> CGFloat {
        height - CGFloat(scale.goalFraction) * height
    }

    private func yAxis(scale: SpeechChartScale, height: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            ForEach(0...max(scale.intervals, 1), id: \.self) { index in
                let value = Double(index) * scale.step
                let fraction = CGFloat(index) / CGFloat(max(scale.intervals, 1))
                let rawY = height - fraction * height
                Text(axisNumber(value))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .lineLimit(1)
                    .frame(width: 26, alignment: .trailing)
                    .offset(y: min(max(rawY - 7, 0), max(height - 14, 0)))
            }
        }
        .frame(width: 30, height: height, alignment: .topTrailing)
        .padding(.trailing, 4)
    }

    private func axisNumber(_ value: Double) -> String {
        let text = SpeechStatisticsFormatting.decimal(value, language: settings.interfaceLanguage, digits: 1)
        return text
    }

    private static func dateID(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    // MARK: Frequent words

    private func frequentCard(_ stats: SpeechPeriodStatistics) -> some View {
        let maxCount = stats.topWords.map(\.count).max() ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            Text(texts.speechFrequentTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .frame(height: 18, alignment: .leading)

            Spacer(minLength: 6)

            if stats.isEmpty {
                Text(texts.speechNoData)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else if stats.topWords.isEmpty {
                Text(texts.speechNoFillersDetected)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(stats.topWords.enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 12) {
                            Text(item.word)
                                .font(.system(size: 13))
                                .foregroundStyle(Color(nsColor: .labelColor))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: 120, alignment: .leading)
                                .help(item.word)

                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(width: SpeechStatsLayout.ratingScaleWidth, height: 6)
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color(nsColor: .controlAccentColor))
                                    .frame(width: item.fillWidth(scale: SpeechStatsLayout.ratingScaleWidth, maxCount: maxCount), height: 6)
                            }
                            .frame(width: SpeechStatsLayout.ratingScaleWidth, height: 6, alignment: .leading)

                            Text("\(item.count)")
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                                .frame(width: 34, alignment: .trailing)
                        }
                        .frame(height: 24)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.word) — \(item.count)")
                        .accessibilityIdentifier(AXID.Speech.word(index))
                    }
                }
            }
        }
        .padding(.horizontal, SpeechStatsLayout.groupPadding)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: SpeechStatsLayout.groupWidth, height: SpeechStatsLayout.ratingHeight, alignment: .topLeading)
        .cardSurface(cornerRadius: 12)
    }

    // MARK: Achievements

    private var achievementsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(texts.speechAchievementsTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(height: 18, alignment: .leading)

            HStack(spacing: 8) {
                ForEach(state.achievements) { badge in
                    HStack(spacing: 5) {
                        Image(systemName: badge.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(badge.title)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        badge.isEarned
                            ? Color(nsColor: .controlAccentColor)
                            : Color(nsColor: .secondaryLabelColor)
                    )
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(
                        badge.isEarned
                            ? Color(nsColor: .controlAccentColor).opacity(0.12)
                            : Color.primary.opacity(0.04),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                badge.isEarned
                                    ? Color(nsColor: .controlAccentColor).opacity(0.45)
                                    : Color(nsColor: .separatorColor),
                                lineWidth: 1
                            )
                    }
                    .help(badge.condition)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(badge.accessibilityLabel)
                    .accessibilityValue(badge.isEarned ? (settings.interfaceLanguage == .ru ? "Получено" : "Earned") : (settings.interfaceLanguage == .ru ? "Не получено" : "Not earned"))
                    .accessibilityIdentifier(AXID.Speech.badge(badge.id))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(width: SpeechStatsLayout.groupWidth, height: SpeechStatsLayout.achievementsHeight, alignment: .topLeading)
    }

    // MARK: Yesterday report

    @ViewBuilder
    private var yesterdayCard: some View {
        if let report = model.yesterdaySpeechReport {
            let language = settings.interfaceLanguage
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(texts.speechYesterdayTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    Spacer(minLength: 0)
                    Button {
                        model.markSpeechReportSeen()
                    } label: {
                        Text(texts.speechReportDismiss)
                            .font(.system(size: 13))
                            .foregroundStyle(Color(nsColor: .controlAccentColor))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AXID.Speech.dismissYesterday)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(SpeechStatisticsFormatting.decimal(report.ratePer100Words, language: language))
                        .font(.system(size: 22, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(nsColor: .labelColor))
                    Text(texts.speechRateUnit)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    Text("· \(texts.speechYesterdayTotalLabel) \(report.fillerCount)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    if let top = report.topWord {
                        Text("· «\(top.word)» × \(top.count)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, SpeechStatsLayout.groupPadding)
            .padding(.vertical, 10)
            .frame(width: SpeechStatsLayout.groupWidth, height: SpeechStatsLayout.yesterdayHeight, alignment: .leading)
            .background(
                Color(nsColor: .controlAccentColor).opacity(0.06),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .controlAccentColor).opacity(0.25), lineWidth: 1)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AXID.Speech.yesterday)
        }
    }

    // MARK: Reset

    private var resetRow: some View {
        HStack {
            SettingsActionButton(
                title: texts.speechReset,
                kind: .destructive,
                height: SpeechStatsLayout.resetHeight,
                fontSize: 13
            ) {
                state.requestSpeechReset()
            }
            .accessibilityIdentifier(AXID.Speech.resetButton)
            Spacer(minLength: 0)
        }
        .frame(height: SpeechStatsLayout.resetHeight)
    }
}

@MainActor
final class SpeechStatsWindowController: NSWindowController, NSWindowDelegate {
    let model: DictationModel
    private let onClose: (() -> Void)?
    let frameSize: CGSize

    init(
        model: DictationModel,
        visibleFrameHeight: CGFloat? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.model = model
        self.onClose = onClose
        let height: CGFloat
        if let visibleFrameHeight {
            height = SpeechStatsLayout.windowSize(visibleFrameHeight: visibleFrameHeight).height
        } else {
            let visible = NSScreen.main?.visibleFrame.height ?? NSScreen.screens.first?.visibleFrame.height ?? 1000
            height = SpeechStatsLayout.windowSize(visibleFrameHeight: visible).height
        }
        frameSize = CGSize(width: SpeechStatsLayout.baseFrameSize.width, height: height)
        let hostingView = NSHostingView(rootView: SpeechStatsView(model: model))
        hostingView.safeAreaRegions = []
        hostingView.frame = NSRect(origin: .zero, size: frameSize)
        hostingView.autoresizingMask = [.width, .height]
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: frameSize),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let backdrop = WindowMaterialBackdropView(size: frameSize)
        backdrop.install(hostingView)
        window.contentView = backdrop
        window.title = model.settings.texts.speechTitle
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setFrame(NSRect(origin: .zero, size: frameSize), display: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        UITestMode.quiet(window)
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        guard let window else { return }
        if UITestMode.isQuiet {
            window.orderFront(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

/// Owns at most one Speech statistics window so repeated actions bring the
/// same instance to the front (R07).
@MainActor
final class SpeechStatsWindowManager {
    private(set) var controller: SpeechStatsWindowController?

    var windowCount: Int { controller == nil ? 0 : 1 }

    @discardableResult
    func prepare(model: DictationModel, visibleFrameHeight: CGFloat? = nil) -> SpeechStatsWindowController {
        if let controller { return controller }
        let created = SpeechStatsWindowController(
            model: model,
            visibleFrameHeight: visibleFrameHeight,
            onClose: { [weak self] in self?.controller = nil }
        )
        controller = created
        return created
    }

    func present(model: DictationModel) {
        prepare(model: model).present()
    }

    var window: NSWindow? { controller?.window }
}
