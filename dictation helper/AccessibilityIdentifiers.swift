//
//  AccessibilityIdentifiers.swift
//  dictation helper
//
//  Stable identifiers for UI tests from the v3 plan.
//

import Foundation

enum AXID {
    enum Menu {
        static let root = "menu.root"
        static let searchField = "menu.searchField"
        static let clearSearchButton = "menu.clearSearchButton"
        static let settingsButton = "menu.settingsButton"
        static let quitButton = "menu.quitButton"
        static let historyList = "menu.historyList"
        static let historyRow = "menu.historyRow"
        static let copyButton = "menu.history.copyButton"
        static let deleteButton = "menu.history.deleteButton"
        static let emptyState = "menu.emptyState"
        static let speechCard = "menu.speechCard"
        static let speechOpenButton = "menu.speech.open"
        static let speechReportDismiss = "menu.speech.reportDismiss"
    }

    enum Settings {
        static let root = "settings.root"
        static let tabs = "settings.tabs"
        static let generalTab = "settings.tab.general"
        static let advancedTab = "settings.tab.advanced"
        static let speechTab = "settings.tab.speech"
        static let testDictationButton = "settings.test"
        static let version = "settings.version"
        static let shortcut = "general.shortcut"
        static let microphonePicker = "general.mic"
        static let modelPicker = "general.model"
        static let languages = "general.languages"
        static let manageModels = "general.manage"
        static let interfaceLanguage = "general.locale"
        static let autoPasteToggle = "general.paste"
        static let restoreClipboardToggle = "general.restore"
        static let chunkLengthField = "advanced.chunk"
        static let chunkLengthIncrement = "advanced.chunk.increment"
        static let chunkLengthDecrement = "advanced.chunk.decrement"
        static let overlayPositionPicker = "advanced.position"
        static let microphonePermission = "advanced.micPermission"
        static let accessibilityPermission = "advanced.accessibility"
        static let quitButton = "advanced.quit"
        static let speechEnabledToggle = "speech.enabled"
    }

    enum ModelLibrary {
        static let root = "models.root"
        static let repositoryField = "models.repositoryField"
        static let addButton = "models.addButton"
        static let closeButton = "models.close"
    }

    enum Speech {
        static let root = "stats.root"
        static let periodPicker = "stats.period"
        static let rate = "stats.rate"
        static let delta = "stats.delta"
        static let goal = "stats.goal"
        static let streak = "stats.streak"
        static let resetButton = "stats.reset"
        static let yesterday = "stats.yesterday"
        static let dismissYesterday = "stats.dismiss"
        static let resetCancel = "reset.cancel"
        static let resetConfirm = "reset.confirm"
        static let tooltip = "stats.tooltip"
        static func bar(_ id: String) -> String { "stats.bar.\(id)" }
        static func word(_ index: Int) -> String { "stats.word.\(index)" }
        static func badge(_ id: String) -> String { "stats.badge.\(id)" }
    }

    enum Onboarding {
        static let root = "setup.root"
        static let title = "setup.title"
        static let step = "setup.step"
        static let shortcut = "setup.shortcut"
        static let changeShortcut = "setup.changeShortcut"
        static let appleEngineRow = "setup.apple"
        static let gigaEngineRow = "setup.giga"
        static let progress = "setup.progress"
        static let retry = "setup.retry"
        static let next = "setup.next"
        static let back = "setup.back"
        static let skip = "setup.skip"
        static let done = "setup.done"
        static let historyPreview = "setup.historyPreview"
        static let primaryButton = "onboarding.primaryButton"
        static let backButton = "onboarding.backButton"
        static let skipButton = "onboarding.skipButton"
        static let closeButton = "onboarding.closeButton"
        static let changeHotkeyButton = "onboarding.changeHotkeyButton"
        static let historyPreviewLegacy = "onboarding.historyPreview"
    }
}

extension AXID {
    enum Overlay {
        static let root = "overlay.root"
        static let orb = "overlay.orb"
        static let text = "overlay.text"
    }
}
