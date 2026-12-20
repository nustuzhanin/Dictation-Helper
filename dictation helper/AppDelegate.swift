//
//  AppDelegate.swift
//  dictation helper
//

import AppKit
import QuartzCore
import SwiftUI

private struct UIHarnessRequest {
    let openHistory: Bool
    let openSettings: Bool
    let openSpeech: Bool
    let openModels: Bool
    let seedHistory: Bool
    let seedSpeech: Bool
    let seedH12: Bool
    let testData: Bool
    let settingsTab: SettingsTab
    let darkAppearance: Bool
    let languageRussian: Bool
    let seedGiga: Bool
    let openPopover: Bool
    let openOverlayDemo: Bool

    init(
        openHistory: Bool = false,
        openSettings: Bool = false,
        openSpeech: Bool = false,
        openModels: Bool = false,
        seedHistory: Bool = false,
        seedSpeech: Bool = false,
        seedH12: Bool = false,
        testData: Bool = false,
        settingsTab: SettingsTab = .general,
        darkAppearance: Bool = false,
        languageRussian: Bool = false,
        seedGiga: Bool = false,
        openPopover: Bool = false,
        openOverlayDemo: Bool = false
    ) {
        self.openHistory = openHistory
        self.openSettings = openSettings
        self.openSpeech = openSpeech
        self.openModels = openModels
        self.seedHistory = seedHistory
        self.seedSpeech = seedSpeech
        self.seedH12 = seedH12
        self.testData = testData
        self.settingsTab = settingsTab
        self.darkAppearance = darkAppearance
        self.languageRussian = languageRussian
        self.seedGiga = seedGiga
        self.openPopover = openPopover
        self.openOverlayDemo = openOverlayDemo
    }

    var opensWindows: Bool {
        openHistory || openSettings || openSpeech || openModels
    }

    var usesTestData: Bool {
        opensWindows || testData
    }

    static var current: UIHarnessRequest {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let tab: SettingsTab
        if arguments.contains("--ui-settings-tab-advanced") {
            tab = .advanced
        } else if arguments.contains("--ui-settings-tab-speech") {
            tab = .speech
        } else {
            tab = .general
        }
        return UIHarnessRequest(
            openHistory: arguments.contains("--ui-open-history"),
            openSettings: arguments.contains("--ui-open-settings"),
            openSpeech: arguments.contains("--ui-open-speech"),
            openModels: arguments.contains("--ui-open-models"),
            seedHistory: arguments.contains("--ui-seed-history"),
            seedSpeech: arguments.contains("--ui-seed-speech"),
            seedH12: arguments.contains("--ui-seed-h12"),
            testData: arguments.contains("--ui-test-data") || arguments.contains("--ui-appearance-test"),
            settingsTab: tab,
            darkAppearance: arguments.contains("--ui-appearance-dark"),
            languageRussian: arguments.contains("--ui-language-ru"),
            seedGiga: arguments.contains("--ui-seed-giga"),
            openPopover: arguments.contains("--ui-open-popover"),
            openOverlayDemo: arguments.contains("--ui-overlay-demo")
        )
        #else
        return UIHarnessRequest()
        #endif
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: DictationModel

    private let runsInTestHost: Bool
    private let uiHarness: UIHarnessRequest
    private var setupController: SetupWindowController?
    private let settingsManager = SettingsWindowManager()
    private var statusMenuController: StatusMenuController?
    private let modelLibraryManager = ModelLibraryWindowManager()
    private let speechStatsManager = SpeechStatsWindowManager()
    private var showObserver: NSObjectProtocol?
    private var libraryObserver: NSObjectProtocol?
    private var speechStatsObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var aboutObserver: NSObjectProtocol?
    private var uiHarnessWindows: [NSWindow] = []
    private var overlayDemoController: DictationOverlayController?
    private var overlayDemoID: UUID?

    /// Test bundles run inside the app host. They must never touch the real
    /// Keychain/Application Support profile or start live model preparation.
    private static var isRunningInTestHost: Bool {
        let environment = ProcessInfo.processInfo.environment
        if environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
            || environment["XCTestManager_LogLevel"] != nil {
            return true
        }
        if NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil {
            return true
        }
        return Bundle.allBundles.contains { $0.bundlePath.hasSuffix(".xctest") }
    }

    override init() {
        let request = UIHarnessRequest.current
        uiHarness = request
        let testHost = Self.isRunningInTestHost
        runsInTestHost = testHost

        if request.usesTestData || testHost {
            let suiteName = request.usesTestData ? "DictationHelperUITests" : "DictationHelperTestHost"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            // Test and UI-harness hosts must never read or write the user's
            // real Application Support history or Keychain item.
            let historyDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("DictationHelperEphemeralHistory-\(UUID().uuidString)", isDirectory: true)
            let historyStore = HistoryStore(
                defaults: defaults,
                directory: historyDirectory,
                keyProvider: InMemoryHistoryKeyProvider(),
                limit: 100
            )
            var env = AppEnvironment.live(defaults: defaults, historyStore: historyStore)
            if request.seedGiga {
                let installed = InstalledMLXModel(
                    descriptor: .gigaAM,
                    installedRevision: MLXModelCatalog.gigaAM.revision ?? "",
                    installedBytes: 486_294_643,
                    installedAt: Date()
                )
                env.modelLibrary = MLXModelLibrary(installedOverride: [installed])
                env.settings.interfaceLanguage = .ru
                env.settings.localeIdentifier = "ru-RU"
                env.settings.selectedModelID = MLXModelCatalog.gigaAMID
            } else if request.languageRussian {
                env.settings.interfaceLanguage = .ru
            }
            model = DictationModel(environment: env)
        } else {
            model = DictationModel()
        }

        super.init()

        if request.usesTestData {
            if !request.seedGiga && request.languageRussian {
                model.settings.interfaceLanguage = .ru
            }
            model.settings.hasCompletedOnboarding = true
            if request.seedHistory {
                seedHistory()
            }
            if request.seedH12 {
                seedHistoryH12()
            }
            if request.seedSpeech {
                seedSpeechHygiene()
            }
            if request.darkAppearance {
                NSApp.appearance = NSAppearance(named: .darkAqua)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // App-hosted unit tests must not register real hotkeys, prepare live
        // models, open onboarding, panels or windows.
        if runsInTestHost { return }
        if uiHarness.darkAppearance {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        model.start(behavior: uiHarness.usesTestData ? .uiHarness : .live)

        showObserver = NotificationCenter.default.addObserver(
            forName: .dictationShowOnboarding,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.presentOnboarding(demo: Self.isDebugBuild)
            }
        }

        libraryObserver = NotificationCenter.default.addObserver(
            forName: .dictationShowModelLibrary,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.presentModelLibrary()
            }
        }

        speechStatsObserver = NotificationCenter.default.addObserver(
            forName: .dictationShowSpeechStats,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.presentSpeechStats()
            }
        }

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .dictationShowSettings,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.presentSettings()
            }
        }

        aboutObserver = NotificationCenter.default.addObserver(
            forName: .dictationShowAbout,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.presentAbout()
            }
        }

        #if DEBUG
        if uiHarness.openOverlayDemo {
            startOverlayDemo()
            return
        }
        if uiHarness.openPopover {
            statusMenuController = StatusMenuController(model: model)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.statusMenuController?.showPopover()
            }
            return
        }
        #endif

        if !uiHarness.usesTestData {
            statusMenuController = StatusMenuController(model: model)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }

            if self.uiHarness.opensWindows {
                self.presentUIHarness()
                return
            }

            let demo = Self.demoRequestedByProcess
                || (Self.isDebugBuild && self.model.settings.onboardingDemoEnabled)
            if demo || !self.model.settings.hasCompletedOnboarding {
                self.presentOnboarding(demo: demo)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        for observer in [
            showObserver,
            libraryObserver,
            speechStatsObserver,
            settingsObserver,
            aboutObserver,
        ].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func seedHistory() {
        let now = Date()
        model.history.replace(with: [
            DictationEntry(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                text: "Проверяю диктовку",
                createdAt: now
            ),
            DictationEntry(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                text: "Отправить команде план встречи",
                createdAt: now.addingTimeInterval(-60)
            ),
            DictationEntry(
                id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                text: "Купить молоко",
                createdAt: now.addingTimeInterval(-120)
            ),
        ])
    }

    private func seedHistoryH12() {
        let base = Date(timeIntervalSince1970: 1_792_680_000) // 2026-10-?? fixed; sorted by createdAt
        var entries: [DictationEntry] = []
        let texts = [
            "D01", "D02", "D03", "D04", "D05", "D06", "D07", "D08",
            "Повтор", "Повтор", "D11",
            "План встречи\n" + String(repeating: "задача ", count: 80),
        ]
        for (index, text) in texts.enumerated() {
            entries.append(DictationEntry(
                id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 1))!,
                text: text,
                createdAt: base.addingTimeInterval(Double(index + 1) * 60)
            ))
        }
        model.history.replace(with: entries)
    }

    private func seedSpeechHygiene() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let now = Date()
        let firstSeen = ["вот", "то есть", "в принципе", "ну", "как бы"]
        let counts: [[Int]] = [
            [2, 1, 1, 1, 1],
            [2, 3, 1, 1, 0],
            [1, 2, 1, 0, 0],
            [2, 2, 0, 1, 0],
            [1, 1, 0, 1, 0],
            [2, 1, 1, 0, 0],
            [2, 2, 0, 0, 1],
        ]
        let words = [230, 150, 140, 170, 181, 39, 120]
        let fillers = [6, 7, 4, 5, 3, 4, 5]
        // Seven consecutive local days ending today; index 5 lands on yesterday.
        for index in 0..<7 {
            let offset = -(6 - index)
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let stamp = min(day.addingTimeInterval(12 * 3600), now)
            var dictionary: [String: Int] = [:]
            for (i, word) in firstSeen.enumerated() where counts[index][i] > 0 {
                dictionary[word] = counts[index][i]
            }
            let analysis = FillerAnalysis(
                wordCount: words[index],
                fillerCount: fillers[index],
                counts: dictionary,
                firstSeen: firstSeen.filter { dictionary[$0] != nil }
            )
            model.speechHygiene.record(analysis, at: stamp)
        }
        // Previous week baseline for comparison.
        if let previous = calendar.date(byAdding: .day, value: -8, to: today) {
            let analysis = FillerAnalysis(
                wordCount: 1000,
                fillerCount: 50,
                counts: ["вот": 20, "то есть": 15, "в принципе": 7],
                firstSeen: ["вот", "то есть", "в принципе"]
            )
            model.speechHygiene.record(analysis, at: previous.addingTimeInterval(12 * 3600))
        }
        model.refreshSpeechReport()
    }

    private func presentUIHarness() {
        if uiHarness.openHistory {
            let state = HistoryPopoverModel(model: model)
            state.prepareForPresentation()
            let entries = state.visibleEntries
            let availableHeight: CGFloat = 900
            let height = HistoryMenuMetrics.contentHeight(
                entryCount: entries.count,
                availableHeight: availableHeight
            )
            presentWindow(
                title: model.settings.texts.historyTitle,
                size: NSSize(width: HistoryMenuMetrics.width, height: height),
                rootView: HistoryPopoverView(
                    state: state,
                    availableHeight: availableHeight
                )
            )
        }

        if uiHarness.openSettings {
            let controller = settingsManager.prepare(model: model, initialTab: uiHarness.settingsTab)
            if controller.settingsModel.tab != uiHarness.settingsTab {
                controller.settingsModel.selectTab(uiHarness.settingsTab)
            }
            controller.present()
        }

        if uiHarness.openSpeech {
            let controller = speechStatsManager.prepare(model: model)
            controller.present()
        }

        if uiHarness.openModels {
            let controller = modelLibraryManager.prepare(model: model)
            controller.present()
        }
    }

    private func presentWindow<Content: View>(
        title: String,
        size: NSSize,
        rootView: Content
    ) {
        let hosting = NSHostingController(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.title = title
        window.setContentSize(size)
        window.contentMinSize = size
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.center()
        UITestMode.quiet(window)
        window.orderFrontRegardless()
        uiHarnessWindows.append(window)
    }

    private func presentOnboarding(demo: Bool) {
        if let setupController {
            setupController.present()
            return
        }

        let controller = SetupWindowController(
            model: model,
            isDemo: demo,
            onComplete: { [weak self] in
                guard let self else { return }
                self.model.settings.hasCompletedOnboarding = true
                self.closeOnboarding()
            },
            onClose: { [weak self] in
                self?.closeOnboarding()
            }
        )
        setupController = controller
        controller.present()
    }

    private func closeOnboarding() {
        model.isOnboardingActive = false
        model.isHotkeyCaptureActive = false
        setupController?.close()
        setupController = nil
    }

    private func presentSettings() {
        settingsManager.present(model: model)
    }

    private func presentAbout() {
        let options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: "Dictation Helper",
            .applicationVersion: AppInfo.displayVersion,
            .version: "",
        ]
        NSApp.orderFrontStandardAboutPanel(options: options)
        if !UITestMode.isQuiet {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func presentModelLibrary() {
        modelLibraryManager.present(model: model)
    }

    private func presentSpeechStats() {
        speechStatsManager.present(model: model)
    }

    #if DEBUG
    private func startOverlayDemo() {
        let arguments = ProcessInfo.processInfo.arguments
        var text = "Давай"
        var level: Float = 0.75
        var phase = "listening"
        for argument in arguments {
            if argument.hasPrefix("--ui-overlay-text=") {
                text = String(argument.dropFirst("--ui-overlay-text=".count))
            } else if argument.hasPrefix("--ui-overlay-level=") {
                level = Float(argument.dropFirst("--ui-overlay-level=".count)) ?? level
            } else if argument.hasPrefix("--ui-overlay-phase=") {
                phase = String(argument.dropFirst("--ui-overlay-phase=".count))
            }
        }
        let reader = DemoOverlayLevelReader(level: min(max(level, 0), 1))
        let controller = DictationOverlayController(levelReader: reader)
        overlayDemoController = controller
        let id = UUID()
        overlayDemoID = id
        controller.update(state: .recording, language: model.settings.interfaceLanguage)
        controller.sessionStarted(id)
        if !text.isEmpty {
            controller.textUpdated(id, revision: 1, text: text)
        }
        switch phase {
        case "processing":
            controller.beganProcessing(id)
        case "pulse":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                controller?.flashFillerAlert(segmentID: 1)
            }
        case "inserted":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak controller] in
                controller?.inserted(id)
            }
        default:
            break
        }
    }
    #endif

    private static var demoRequestedByProcess: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--onboarding-demo")
            || ProcessInfo.processInfo.environment["DICTATION_ONBOARDING_DEMO"] == "1"
        #else
        false
        #endif
    }

    private static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}


#if DEBUG
nonisolated final class DemoOverlayLevelReader: AudioLevelReading, @unchecked Sendable {
    private let rms: Float

    init(level: Float) {
        let dbfs = Double(level) * 40.0 - 55.0
        self.rms = Float(pow(10.0, dbfs / 20.0))
    }

    func latestMeasurement() -> AudioLevelMeasurement? {
        AudioLevelMeasurement(rms: rms, timestamp: CACurrentMediaTime())
    }
}
#endif
