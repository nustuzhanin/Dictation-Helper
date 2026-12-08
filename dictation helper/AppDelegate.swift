//
//  AppDelegate.swift
//  dictation helper
//

import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = DictationModel()

    private var onboardingController: OnboardingWindowController?
    private var showObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        showObserver = NotificationCenter.default.addObserver(
            forName: .dictationShowOnboarding,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                guard let delegate = NSApp.delegate as? AppDelegate else {
                    return
                }
                delegate.presentOnboarding(demo: Self.isDebugBuild)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else {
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
        if let showObserver {
            NotificationCenter.default.removeObserver(showObserver)
        }
    }

    private func presentOnboarding(demo: Bool) {
        if let onboardingController {
            onboardingController.present()
            return
        }

        let controller = OnboardingWindowController(
            model: model,
            isDemo: demo,
            onComplete: { [weak self] in
                guard let self else {
                    return
                }
                self.model.settings.hasCompletedOnboarding = true
                self.closeOnboarding()
            },
            onClose: { [weak self] in
                self?.closeOnboarding()
            }
        )
        onboardingController = controller
        controller.present()
    }

    private func closeOnboarding() {
        model.isOnboardingActive = false
        model.isHotkeyCaptureActive = false
        onboardingController?.close()
        onboardingController = nil
    }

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
