//
//  Localization.swift
//  dictation helper
//

import Foundation

enum InterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case ru
    case en

    var id: String { rawValue }

    /// The language name written in that language.
    var displayName: String {
        switch self {
        case .ru: return "Русский"
        case .en: return "English"
        }
    }

    var next: InterfaceLanguage {
        self == .ru ? .en : .ru
    }

    /// The macOS preferred language decides the first-run default. Russian
    /// maps to Russian; every other language, including unsupported ones,
    /// falls back to English, which is the app's documented default.
    static func matchingSystemLanguage(_ preferredIdentifier: String?) -> InterfaceLanguage {
        guard let preferredIdentifier,
              Locale(identifier: preferredIdentifier).language.languageCode?.identifier == "ru" else {
            return .en
        }
        return .ru
    }
}

/// All interface strings in one place, so the UI can switch between Russian
/// and English without restarting.
struct Texts: Sendable {
    let language: InterfaceLanguage

    private func s(_ ru: String, _ en: String) -> String {
        language == .ru ? ru : en
    }

    // History panel

    var historyTitle: String { s("История диктовок", "Dictation history") }
    var searchPlaceholder: String { s("Поиск по диктовкам", "Search dictations") }
    var clearSearch: String { s("Очистить поиск", "Clear search") }
    var settingsHelp: String { s("Настройки", "Settings") }
    var interfaceLanguageHelp: String {
        s("Переключить интерфейс на English", "Switch interface to Russian")
    }
    var interfaceLanguageShort: String {
        language == .ru ? "EN" : "РУ"
    }
    var noDictationsTitle: String { s("Пока нет диктовок", "No dictations yet") }
    var noDictationsDetail: String {
        s("Зажмите настроенный хоткей и начните говорить.",
          "Hold your hotkey and start speaking.")
    }
    var nothingFoundTitle: String { s("Ничего не найдено", "Nothing found") }
    var nothingFoundDetail: String { s("Попробуйте другое слово.", "Try another word.") }
    var deletedFeedback: String { s("Диктовка удалена", "Dictation deleted") }
    var copyFailedFeedback: String {
        s("Не удалось скопировать текст.", "Couldn't copy the text.")
    }
    var copyAction: String { s("Скопировать текст", "Copy text") }
    var deleteAction: String { s("Удалить диктовку", "Delete dictation") }
    var copyLabelPrefix: String { s("Скопировать", "Copy") }
    var deleteLabelPrefix: String { s("Удалить", "Delete") }

    // Chip

    var listening: String { s("Слушаю", "Listening") }
    var transcribing: String { s("Распознаю…", "Transcribing…") }
    var chipAccessibilityHint: String { s("Идёт диктовка", "Dictation is in progress") }

    // Settings

    var settingsTitle: String { s("Настройки диктовки", "Dictation settings") }
    var generalTab: String { s("Основные", "General") }
    var advancedTab: String { s("Дополнительно", "Advanced") }
    var closeSettings: String { s("Закрыть настройки", "Close settings") }
    var hotkeyLabel: String { s("Горячая клавиша", "Hotkey") }
    var changeAction: String { s("Изменить", "Change") }
    var cancelAction: String { s("Отмена", "Cancel") }
    var hotkeyCaptureHint: String {
        s("Нажмите новое сочетание с клавишей-модификатором.",
          "Press a new key combination with a modifier key.")
    }
    var recognitionEngineLabel: String { s("Движок распознавания", "Recognition engine") }
    var appleRecognitionEngine: String { s("Системный (Apple)", "System (Apple)") }
    var prepareGigaAMAction: String { s("Подготовить (486 МБ)", "Prepare (486 MB)") }
    var preparingMLXModel: String { s("Подготовка модели…", "Preparing model…") }
    var downloadingMLXModel: String { s("Загрузка модели", "Model download") }
    var initializingMLXModel: String { s("Запуск модели…", "Starting model…") }
    var appleRecognitionUntilReady: String {
        s("До готовности этой модели диктовка работает через Apple Speech.",
          "Dictation uses Apple Speech until this model is ready.")
    }
    var mlxModelReady: String { s("Готова", "Ready") }
    var languageLabel: String { s("Язык распознавания", "Recognition language") }
    var interfaceLanguageLabel: String { s("Язык интерфейса", "Interface language") }
    var russianLanguage: String { s("Русский", "Russian") }
    var englishLanguage: String { s("Английский", "English") }
    var bilingualRecognitionLanguage: String { s("Русский + английский", "Russian + English") }
    var microphoneLabel: String { s("Микрофон", "Microphone") }
    var defaultMicrophone: String { s("По умолчанию", "Default") }
    var unavailableMicrophone: String { s("Недоступен", "Unavailable") }
    var autoPasteLabel: String {
        s("Автоматически вставлять текст", "Paste text automatically")
    }
    var restoreClipboardLabel: String {
        s("Восстанавливать буфер обмена", "Restore clipboard")
    }
    var chunkLengthLabel: String { s("Длина фрагмента", "Chunk length") }
    var secondsUnit: String { s("с", "s") }
    var chipWidthLabel: String { s("Ширина виджета", "Chip width") }
    var permissionsTitle: String { s("Разрешения macOS", "macOS permissions") }
    var microphonePermission: String { s("Микрофон", "Microphone") }
    var speechPermission: String { s("Распознавание речи", "Speech recognition") }
    var accessibilityPermission: String { s("Универсальный доступ", "Accessibility") }
    var openAction: String { s("Открыть", "Open") }
    var quitAction: String { s("Выйти из приложения", "Quit app") }
    var quitMenuAction: String { s("Выход", "Quit") }
    var testDictationAction: String { s("Проверить диктовку", "Test dictation") }
    var stopRecordingAction: String { s("Завершить запись", "Stop recording") }
    var cancelRecordingAction: String { s("Отменить запись", "Cancel recording") }
    var preparingRecording: String { s("Подготовка…", "Preparing…") }
    var transcribingAction: String { s("Распознаю…", "Transcribing…") }
    var dictationSavedFeedback: String {
        s("Диктовка сохранена в истории.", "The dictation was saved to history.")
    }
    var dictationFailedFeedback: String {
        s("Не удалось выполнить диктовку. Проверьте микрофон и разрешения.",
          "Dictation failed. Check the microphone and permissions.")
    }
    var accessibilityNotice: String {
        s("Нужен «Универсальный доступ», чтобы вставлять текст в активное поле.",
          "Accessibility access is needed to paste into the active field.")
    }

    // Onboarding

    var onboardingWindowTitle: String { s("Диктовка", "Dictation") }
    func onboardingStep(_ step: Int, of total: Int) -> String {
        s("Шаг \(step) из \(total)", "Step \(step) of \(total)")
    }
    var onboardingHotkeyTitle: String { s("Начните с хоткея", "Start with the hotkey") }
    var onboardingHotkeyIntro: String {
        s("Зажмите сочетание и говорите. Отпустите клавиши, чтобы завершить диктовку.",
          "Hold the shortcut and speak. Release the keys to finish dictating.")
    }
    var onboardingTryPhrase: String {
        s("Попробуйте сказать «Проверяю диктовку».",
          "Try saying “Testing dictation.”")
    }
    var onboardingChangeHotkey: String { s("Изменить хоткей", "Change hotkey") }
    var onboardingListening: String { s("Слушаю…", "Listening…") }
    var onboardingRecognizing: String { s("Распознаю…", "Transcribing…") }
    var onboardingTrialSaved: String {
        s("Пробная диктовка появилась в истории.",
          "Your test dictation appeared in history.")
    }
    var onboardingTrialFailed: String {
        s("Не удалось распознать речь. Проверьте микрофон и разрешения.",
          "Couldn't recognize the speech. Check the microphone and permissions.")
    }
    var hotkeySavedFeedback: String {
        s("Новое сочетание сохранено. Попробуйте его.",
          "New shortcut saved. Try it now.")
    }
    var hotkeyFailedFeedback: String {
        s("Не удалось назначить сочетание. Возможно, оно уже занято.",
          "Couldn't register that shortcut. It may already be in use.")
    }
    var onboardingModelTitle: String { s("Модель распознавания", "Recognition model") }
    var onboardingModelIntro: String {
        s("GigaAM скачается в фоне после выбора. Можно сразу нажать «Далее».",
          "GigaAM downloads in the background after you choose it. You can continue right away.")
    }
    var onboardingAppleModel: String { s("Системная модель Apple", "Apple system model") }
    var onboardingAppleModelDetail: String {
        s("Системное распознавание macOS", "macOS system recognition")
    }
    var onboardingAppleDefault: String { s("По умолчанию", "Default") }
    var onboardingAppleCurrent: String { s("Используется сейчас", "In use now") }
    var onboardingAppleSystem: String { s("Системная", "System") }
    var onboardingGigaDownloadOnSelect: String {
        s("Скачивание при выборе", "Downloads when selected")
    }
    var onboardingGigaDownloading: String {
        s("Загрузка в фоне", "Downloading in background")
    }
    var onboardingGigaReadyNote: String { s("Готова к работе", "Ready to use") }
    var onboardingGigaFailedNote: String { s("Ошибка", "Error") }
    var onboardingGigaSize: String { s("486 МБ", "486 MB") }
    var onboardingDownloadTitle: String { s("Скачиваем GigaAM v4…", "Downloading GigaAM v4…") }
    var onboardingPreparingTitle: String { s("Подготавливаем модель…", "Preparing model…") }
    var onboardingReadyTitle: String { s("GigaAM v4 готова", "GigaAM v4 is ready") }
    var onboardingDownloadFailedTitle: String {
        s("Не удалось подготовить GigaAM", "Couldn't prepare GigaAM")
    }
    var onboardingDownloadFallback: String {
        s("Пока работает Apple. GigaAM включится для следующей диктовки, когда будет готова.",
          "Apple keeps working for now. GigaAM will be used for the next dictation once it is ready.")
    }
    var onboardingDownloadReadyHelp: String {
        s("Следующая диктовка будет использовать GigaAM.",
          "The next dictation will use GigaAM.")
    }
    var onboardingRetry: String { s("Повторить", "Retry") }
    var onboardingHistoryTitle: String { s("Где найти диктовки", "Where to find dictations") }
    var onboardingHistoryIntro: String {
        s("Нажмите микрофон в строке меню. В истории можно скопировать полный текст или удалить запись.",
          "Click the microphone in the menu bar. From history you can copy the full text or delete an entry.")
    }
    var onboardingHistorySampleLabel: String { s("Пример", "Example") }
    var onboardingHistorySamples: [String] {
        [
            s("Проверяю, как работает диктовка.", "Checking how dictation works."),
            s("Отправить команде план встречи.", "Send the meeting agenda to the team.")
        ]
    }
    var onboardingCopied: String { s("Скопировано", "Copied") }
    var onboardingSkip: String { s("Пропустить", "Skip") }
    var onboardingBack: String { s("Назад", "Back") }
    var onboardingNext: String { s("Далее", "Next") }
    var onboardingDone: String { s("Готово", "Done") }
    var onboardingDemoEnded: String { s("Демо завершено", "Demo complete") }
    var onboardingDemoEndedDetail: String {
        s("Онбординг можно пройти ещё раз.", "You can walk through the onboarding again.")
    }
    var onboardingRestartDemo: String { s("Начать демо заново", "Restart demo") }
    var onboardingClose: String { s("Закрыть", "Close") }
    var developerSectionTitle: String { s("Разработка", "Developer") }
    var onboardingDemoToggle: String {
        s("Показывать онбординг при запуске", "Show onboarding at launch")
    }
    var onboardingDemoShowNow: String { s("Показать онбординг", "Show onboarding") }

    func chunkLengthValue(_ seconds: Int) -> String {
        s("\(seconds) с", "\(seconds) s")
    }

    func chipWidthValue(_ points: Int) -> String {
        "\(points) pt"
    }
}
