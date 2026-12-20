//
//  SpeechHygieneContractTests.swift
//  dictation helperTests
//
//  Contract tests for the speech hygiene integration: real dictations are
//  measured, test dictations are ignored, the live chip alert is opt-in, and
//  the daily report notification follows settings and authorization.
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Speech hygiene contract")
struct SpeechHygieneContractTests {
    @Test("A real dictation records filler aggregates")
    func realDictationIsRecorded() async {
        let (model, env) = makeModel()
        env.recorder.stopResult = .success("Ну вот, короче, готово")

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(model.state == .pasted)
        #expect(env.speechHygiene.records.count == 1)
        #expect(env.speechHygiene.records.first?.wordCount == 4)
        #expect(env.speechHygiene.records.first?.fillerCount == 2)
        #expect(env.speechHygiene.records.first?.counts["ну вот"] == 1)
        #expect(env.speechHygiene.records.first?.counts["короче"] == 1)
    }

    @Test("Test dictation and disabled statistics are not recorded")
    func testDictationIsIgnored() async {
        let (model, env) = makeModel()
        env.recorder.stopResult = .success("Ну вот короче")

        await model.startTestDictation()
        await model.stopRecording()

        #expect(model.testDictationResult == .saved)
        #expect(env.speechHygiene.records.isEmpty)

        model.settings.speechHygieneEnabled = false
        env.recorder.stopResult = .success("Ну вот короче")
        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.speechHygiene.records.isEmpty)
    }

    @Test("Live chip flash is off by default and reacts to partials when enabled")
    func liveAlertIsOptIn() async {
        let (model, env) = makeModel()
        model.settings.speechHygieneEnabled = false

        env.recorder.stopResult = .success("ну короче")
        await model.setHotkeyPressed(true)
        env.recorder.partialHandler?("ну")
        #expect(env.statusIndicator.fillerAlerts == 0)
        await model.setHotkeyPressed(false)
        #expect(env.statusIndicator.fillerAlerts == 0)

        model.settings.speechHygieneEnabled = true
        env.recorder.stopResult = .success("ну короче")
        await model.setHotkeyPressed(true)

        env.recorder.partialHandler?("ну")
        #expect(env.statusIndicator.fillerAlerts == 1)

        // The phrase still counts as one filler; no second flash.
        env.recorder.partialHandler?("ну вот")
        #expect(env.statusIndicator.fillerAlerts == 1)

        env.recorder.partialHandler?("ну вот короче")
        #expect(env.statusIndicator.fillerAlerts == 2)
        let ranges = env.statusIndicator.highlightEvents.last?.highlights ?? []
        #expect(highlightedSubstrings(in: "ну вот короче", ranges: ranges) == ["ну вот", "короче"])

        // The final transcript must not duplicate the last partial's flash.
        await model.setHotkeyPressed(false)
        #expect(env.statusIndicator.fillerAlerts == 2)
    }

    @Test("Live alert respects disabled statistics")
    func liveAlertRequiresStatistics() async {
        let (model, env) = makeModel()
        model.settings.speechHygieneEnabled = false
        env.recorder.stopResult = .success("ну короче")

        await model.setHotkeyPressed(true)
        env.recorder.partialHandler?("ну короче")
        #expect(env.statusIndicator.fillerAlerts == 0)

        await model.setHotkeyPressed(false)
        #expect(env.statusIndicator.fillerAlerts == 0)
        #expect(env.speechHygiene.records.isEmpty)
    }

    @Test("A clean segment does not flash the chip")
    func cleanSegmentDoesNotFlash() async {
        let (model, env) = makeModel()
        model.settings.speechHygieneEnabled = true
        env.recorder.stopResult = .success("обычный текст без паразитов")

        await model.setHotkeyPressed(true)
        env.recorder.partialHandler?("обычный текст")
        #expect(env.statusIndicator.fillerAlerts == 0)

        await model.setHotkeyPressed(false)
        #expect(env.statusIndicator.fillerAlerts == 0)
    }

    @Test("Final-only recognition falls back to one flash")
    func finalOnlyFallback() async {
        let (model, env) = makeModel()
        model.settings.speechHygieneEnabled = true
        env.recorder.stopResult = .success("ну короче")

        await model.setHotkeyPressed(true)
        await model.setHotkeyPressed(false)

        #expect(env.statusIndicator.fillerAlerts == 1)
    }

    @Test("Test dictation never flashes the chip")
    func testDictationDoesNotFlash() async {
        let (model, env) = makeModel()
        model.settings.speechHygieneEnabled = true
        env.recorder.stopResult = .success("ну короче")

        await model.startTestDictation()
        env.recorder.partialHandler?("ну")
        await model.stopRecording()

        #expect(env.statusIndicator.fillerAlerts == 0)
    }

    @Test("Yesterday report is loaded and can be dismissed")
    func dailyReportState() async {
        let (model, env) = makeModel()
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now) else {
            Issue.record("Could not build yesterday")
            return
        }
        env.speechHygiene.record(
            FillerAnalyzer().analyze("Ну вот, короче, вчерашняя диктовка"),
            at: yesterday
        )

        model.refreshSpeechReport()

        #expect(model.yesterdaySpeechReport?.fillerCount == 2)
        #expect(model.hasUnseenSpeechReport)

        model.markSpeechReportSeen()

        #expect(!model.hasUnseenSpeechReport)
        #expect(model.yesterdaySpeechReport == nil)
    }

    @Test("Daily notification is not scheduled while disabled")
    func notificationDisabledByDefault() async {
        let (model, env) = makeModel()

        await model.updateSpeechReportSchedule()

        #expect(!model.settings.speechDailyReportEnabled)
        #expect(env.speechReportNotifier.authorizationRequests == 0)
        #expect(env.speechReportNotifier.scheduledReports.isEmpty)
        #expect(env.speechReportNotifier.cancelCount == 1)
    }

    @Test("Enabling the report requests permission and schedules the chosen hour")
    func notificationOptIn() async {
        let (model, env) = makeModel()
        model.settings.speechDailyReportEnabled = true
        model.settings.speechDailyReportHour = 21

        await model.updateSpeechReportSchedule()

        #expect(env.speechReportNotifier.authorizationRequests == 1)
        #expect(env.speechReportNotifier.scheduledReports.count == 1)
        #expect(env.speechReportNotifier.scheduledReports.first?.hour == 21)
        #expect(env.speechReportNotifier.scheduledReports.first?.minute == 0)
        #expect(model.speechReportAuthorization == .authorized)
    }

    @Test("Denied notification permission cancels the schedule")
    func notificationDenied() async {
        let (model, env) = makeModel()
        env.speechReportNotifier.requestResult = .denied
        model.settings.speechDailyReportEnabled = true

        await model.updateSpeechReportSchedule()

        #expect(env.speechReportNotifier.authorizationRequests == 1)
        #expect(env.speechReportNotifier.scheduledReports.isEmpty)
        #expect(env.speechReportNotifier.cancelCount == 1)
        #expect(model.speechReportAuthorization == .denied)
    }

    @Test("Turning the report off cancels an existing schedule")
    func notificationDisabledAgain() async {
        let (model, env) = makeModel()
        model.settings.speechDailyReportEnabled = true
        await model.updateSpeechReportSchedule()
        #expect(env.speechReportNotifier.scheduledReports.count == 1)

        model.settings.speechDailyReportEnabled = false
        await model.updateSpeechReportSchedule()

        #expect(env.speechReportNotifier.scheduledReports.count == 1)
        #expect(env.speechReportNotifier.cancelCount == 1)
    }

    private func makeModel() -> (DictationModel, TestEnvironment) {
        let env = TestEnvironment()
        env.routePasteTarget()
        let model = DictationModel(environment: env.environment)
        return (model, env)
    }
}
