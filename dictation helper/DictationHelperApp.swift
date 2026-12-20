//
//  DictationHelperApp.swift
//  dictation helper
//

import SwiftUI

@main
struct DictationHelperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
