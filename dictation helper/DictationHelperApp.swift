//
//  DictationHelperApp.swift
//  dictation helper
//

import SwiftUI

@main
struct DictationHelperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(model: appDelegate.model)
        } label: {
            DesignIcon.mic.image
                .accessibilityLabel(appDelegate.model.settings.texts.historyTitle)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: appDelegate.model)
                .frame(width: 484, height: 500)
        }
        .windowResizability(.contentSize)
    }
}
