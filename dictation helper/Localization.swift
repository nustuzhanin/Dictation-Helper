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

    // Start failures (typed so the window and menu can offer the right action)
    var openSystemSettingsAction: String { s("Открыть настройки…", "Open Settings…") }
    var copyFailedTitle: String { s("Не удалось скопировать текст", "Couldn't copy the text") }
    var pasteMissingField: String {
        s("Не удалось определить поле ввода. Текст можно скопировать вручную.",
          "Couldn’t identify the text field. You can copy the text manually.")
    }
    var pasteInvalidTarget: String {
        s("Поле ввода изменилось или защищено. Текст можно скопировать вручную.",
          "The text field changed or is protected. You can copy the text manually.")
    }
    var pasteClipboardUnavailable: String {
        s("Не удалось сохранить содержимое буфера обмена. Текст можно скопировать вручную.",
          "Couldn’t preserve the clipboard contents. You can copy the text manually.")
    }
    var pasteUnconfirmedMessage: String {
        s("Команда вставки отправлена. Если текст не появился, скопируйте его вручную.",
          "Paste command sent. If the text didn’t appear, copy it manually.")
    }
    var pasteFailedMessage: String {
        s("Не удалось вставить текст. Его можно скопировать вручную.",
          "Couldn't paste the text. You can copy it manually.")
    }
    var copiedFeedback: String { s("Текст скопирован в буфер обмена.", "Text copied to the clipboard.") }

    func startFailureMessage(_ failure: DictationStartFailure) -> String {
        switch failure {
        case .microphoneDenied:
            return s("Нет разрешения на микрофон. Включите доступ в Системных настройках > Конфиденциальность и безопасность > Микрофон.",
                     "Microphone access is denied. Enable it in System Settings > Privacy & Security > Microphone.")
        case .speechDenied:
            return s("Нет разрешения на распознавание речи. Включите доступ в Системных настройках > Конфиденциальность и безопасность > Распознавание речи.",
                     "Speech Recognition access is denied. Enable it in System Settings > Privacy & Security > Speech Recognition.")
        case .speechRestricted:
            return s("Распознавание речи ограничено на этом Mac.",
                     "Speech Recognition is restricted on this Mac.")
        case .microphoneUnavailable:
            return s("Микрофон не найден или недоступен. Подключите микрофон и попробуйте снова.",
                     "No microphone is available. Connect a microphone and try again.")
        case .speechUnavailable(let locale):
            return s("Системное распознавание недоступно для \(locale).",
                     "System speech recognition is unavailable for \(locale).")
        case .onDeviceRecognitionUnavailable(let locale):
            return s("Локальное распознавание недоступно для \(locale). Добавьте язык в Диктовку macOS.",
                     "On-device recognition is unavailable for \(locale). Add this language in macOS Dictation.")
        case .speechAssetsMissing(let locale):
            return s("Не хватает языковых данных распознавания для \(locale). Загрузите язык в Диктовке macOS.",
                     "Speech recognition language files for \(locale) are missing. Download the language in macOS Dictation.")
        case .dictationDisabled:
            return s("Диктовка macOS отключена. Включите её в Системных настройках > Клавиатура > Диктовка.",
                     "macOS Dictation is off. Turn it on in System Settings > Keyboard > Dictation.")
        case .inputDeviceUnavailable(let name):
            return s("Выбранный микрофон недоступен: \(name).",
                     "The selected microphone is unavailable: \(name).")
        case .audioConversionFailed:
            return s("Не удалось обработать звук микрофона.",
                     "Couldn't process the microphone audio.")
        case .other(let message):
            return message
        }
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
    var recognitionEngineLabel: String { s("Модель распознавания", "Recognition model") }
    var appleRecognitionEngine: String { s("Системный (Apple)", "System (Apple)") }
    var prepareGigaAMAction: String { s("Подготовить (486 МБ)", "Prepare (486 MB)") }
    var preparingMLXModel: String { s("Подготовка модели…", "Preparing model…") }
    var downloadingMLXModel: String { s("Загрузка модели", "Model download") }
    var initializingMLXModel: String { s("Запуск модели…", "Starting model…") }
    var appleRecognitionUntilReady: String {
        s("До готовности этой модели диктовка работает через Apple Speech.",
          "Dictation uses Apple Speech until this model is ready.")
    }
    var languageLabel: String { s("Язык распознавания", "Recognition language") }
    var languagesLabel: String { s("Языки", "Languages") }
    var settingsModelLabel: String { s("Модель", "Model") }
    var interfaceLanguageLabel: String { s("Язык интерфейса", "Interface language") }
    var settingsDictationSection: String { s("Диктовка", "Dictation") }
    var settingsRecognitionSection: String { s("Распознавание", "Recognition") }
    var settingsInterfaceSection: String { s("Интерфейс и вставка", "Interface & paste") }
    var settingsRecordingSection: String { s("Запись и виджет", "Recording & widget") }
    var settingsSpeechSection: String { s("Статистика речи", "Speech statistics") }
    func modelActiveWhileLoading(_ name: String) -> String {
        s("Сейчас активна: \(name)", "Active now: \(name)")
    }
    var russianLanguage: String { s("Русский", "Russian") }
    var englishLanguage: String { s("Английский", "English") }
    var bilingualRecognitionLanguage: String { s("Русский + английский", "Russian + English") }
    var modelDefaultLanguage: String { s("Язык модели", "Model default") }
    var microphoneLabel: String { s("Микрофон", "Microphone") }
    var defaultMicrophone: String { s("По умолчанию", "Default") }
    var unavailableMicrophone: String { s("Недоступен", "Unavailable") }
    var autoPasteLabel: String {
        s("Автоматически вставлять текст", "Paste text automatically")
    }
    var restoreClipboardLabel: String {
        s("Восстанавливать буфер обмена", "Restore clipboard")
    }
    var speechReportNotificationTitle: String {
        s("Статистика речи", "Speech report")
    }
    var speechReportNotificationBody: String {
        s("Посмотрите, какие слова-паразиты чаще встречались. Откройте приложение.",
          "See which filler words came up most. Open the app.")
    }
    var speechTabTitle: String { s("Речь", "Speech") }
    var speechTitle: String { s("Статистика речи", "Speech statistics") }
    var speechIntro: String { s("Слова-паразиты и прогресс", "Filler words and progress") }
    var speechTodayTitle: String { s("Речь сегодня", "Speech today") }
    var speechDay: String { s("День", "Day") }
    var speechWeek: String { s("Неделя", "Week") }
    var speechMonth: String { s("Месяц", "Month") }
    var speechAllTime: String { s("Всё время", "All time") }
    var speechRateUnit: String { s("на 100 слов", "per 100 words") }
    var speechFillerWordsTitle: String { s("Слов-паразитов", "Filler words") }
    var speechChartTitle: String { s("Слова-паразиты на 100 слов", "Filler words per 100 words") }
    var speechFrequentTitle: String { s("Частые слова и выражения", "Frequent words and phrases") }
    var speechTopWordsTitle: String { s("Частые слова и выражения", "Frequent words and phrases") }
    var speechNoData: String { s("Нет данных", "No data") }
    var speechNoFillersDetected: String {
        s("Слов-паразитов не обнаружено", "No filler words detected")
    }
    var speechNoDictationsToday: String { s("Сегодня ещё не было диктовок.", "No dictations today yet.") }
    var speechGoalLabel: String { s("Цель", "Goal") }
    var speechStreakLabel: String { s("Серия", "Streak") }
    var speechAchievementsTitle: String { s("Достижения", "Achievements") }
    var speechYesterdayTitle: String { s("Вчера", "Yesterday") }
    var speechReportDismiss: String { s("Понятно", "Got it") }
    var speechEnabledLabel: String {
        s("Выделять слова-паразиты и вести статистику", "Highlight and count filler words")
    }
    var speechReportDenied: String {
        s("Уведомления запрещены в Системных настройках.",
          "Notifications are disabled in System Settings.")
    }
    var speechReset: String { s("Сбросить статистику…", "Reset statistics…") }
    var speechResetTitle: String { s("Сбросить статистику речи?", "Reset speech statistics?") }
    var speechResetMessage: String {
        s("Сводки и достижения будут удалены. История диктовок сохранится.",
          "Summaries and achievements will be deleted. Dictation history will be kept.")
    }
    var speechResetConfirm: String { s("Сбросить", "Reset") }
    var speechBadgeFirstClean: String { s("Первый чистый день", "First clean day") }
    var speechBadgeSevenStreak: String { s("7 дней подряд", "7-day streak") }
    var speechBadgeRecord: String { s("Личный рекорд", "Personal best") }
    var speechAchievementFirstCleanCondition: String {
        s("Есть хотя бы один день без слов-паразитов.",
          "At least one recorded day had no filler words.")
    }
    var speechAchievementSevenStreakCondition: String {
        s("7 дней подряд с частотой не выше цели.",
          "7 consecutive days with data at or under the goal.")
    }
    var speechAchievementPersonalBestCondition: String {
        s("Сегодня лучший результат за всё время, минимум два дня с данными.",
          "Today is your best result overall, with at least two recorded days.")
    }
    var speechYesterdayTotalLabel: String { s("Всего", "Total") }
    var speechYesterdayGoalDetail: String { s("в пределах цели", "within the goal") }
    var speechChartGoalLabel: String { s("Цель", "Goal") }
    var speechDeltaBetter: String { s("лучше прошлого периода", "better than last period") }
    var speechDeltaWorse: String { s("хуже прошлого периода", "worse than last period") }

    func speechRate(_ value: Double) -> String {
        SpeechStatisticsFormatting.decimal(value, language: language)
    }

    func speechGoalValue(_ rate: Double) -> String {
        let value = SpeechStatisticsFormatting.decimal(rate, language: language)
        return s("\(value) на 100 слов", "\(value) per 100 words")
    }

    func speechStreak(_ days: Int) -> String {
        s("Серия: \(days)", "Streak: \(days)")
    }

    func speechFillerCount(_ count: Int) -> String {
        s("Слов-паразитов: \(count)", "Filler words: \(count)")
    }

    func speechWordCount(_ count: Int) -> String {
        s("\(count) слов", "\(count) words")
    }

    func speechDeltaLine(_ value: Double, period: SpeechHygienePeriod) -> String {
        let amount = SpeechStatisticsFormatting.decimal(abs(value), language: language)
        let arrow = value <= 0 ? "↓" : "↑"
        return "\(arrow) \(amount) \(SpeechStatisticsFormatting.periodWord(period, language: language))"
    }
    var chunkLengthLabel: String { s("Длина фрагмента", "Chunk length") }
    var secondsUnit: String { s("с", "s") }
    var chunkLengthNotANumber: String { s("Введите число.", "Enter a number.") }
    func chunkLengthOutOfRange(minimum: String, maximum: String) -> String {
        s("Допустимо от \(minimum) до \(maximum) с.",
          "Enter a value from \(minimum) to \(maximum) s.")
    }
    func chunkLengthOffStep(_ step: String) -> String {
        s("Шаг изменения — \(step) с.", "The step is \(step) s.")
    }
    var chipWidthLabel: String { s("Ширина виджета", "Chip width") }
    var settingsHistorySection: String { s("История диктовок", "Dictation history") }
    var historySaveLabel: String { s("Сохранять историю", "Save history") }
    var historySaveHint: String {
        s("Новые диктовки не сохраняются. Прежние записи остаются до очистки.",
          "New dictations are not saved. Existing entries stay until you clear them.")
    }
    var historyLimitLabel: String { s("Хранить последних", "Keep last") }
    func historyLimitValue(_ count: Int) -> String {
        s("\(count) записей", "\(count) entries")
    }
    func historyStoredCount(_ count: Int) -> String {
        s("Сохранено записей: \(count)", "Stored entries: \(count)")
    }
    var historyClearAction: String { s("Очистить всю историю…", "Clear all history…") }
    var historyClearConfirm: String { s("Очистить", "Clear") }
    var historyClearTitle: String { s("Очистить всю историю?", "Clear all history?") }
    func historyClearMessage(_ count: Int) -> String {
        s("Будет удалено записей: \(count). Статистика речи и настройки останутся без изменений.",
          "Entries to delete: \(count). Speech statistics and settings will not be changed.")
    }
    var historyLimitConfirmTitle: String { s("Уменьшить лимит истории?", "Reduce history limit?") }
    var historyLimitConfirmAction: String { s("Уменьшить", "Reduce") }
    func historyLimitConfirmMessage(limit: Int, removed: Int) -> String {
        s("Будет удалено \(removed) старых записей, останется \(limit).",
          "\(removed) older entries will be deleted; \(limit) will remain.")
    }
    func historyMigrationPending(_ detail: String) -> String {
        s("Прежняя история не перенесена: \(detail)",
          "Previous history was not migrated: \(detail)")
    }

    func historyErrorText(_ error: Error) -> String {
        if let historyError = error as? HistoryStoreError {
            switch historyError {
            case .keyUnavailable:
                return s("Ключ шифрования истории недоступен в связке ключей. Данные не изменены.",
                         "The history encryption key is unavailable in Keychain. Data was not changed.")
            case .invalidKey:
                return s("Сохранённый ключ шифрования истории повреждён.",
                         "The stored history encryption key is invalid.")
            case .corruptFile:
                return s("Зашифрованный файл истории повреждён и не был перезаписан.",
                         "The encrypted history file is damaged and was not overwritten.")
            case .legacyDecodeFailed:
                return s("Прежняя история не перенесена: не удалось прочитать старые данные. Исходные данные сохранены.",
                         "Previous history was not migrated: the old data could not be read. The source was preserved.")
            case .verificationFailed:
                return s("Не удалось проверить запись истории. Изменение не подтверждено.",
                         "The history write could not be verified. The change was not confirmed.")
            case .writeFailed:
                return s("Не удалось сохранить историю на диск.",
                         "The history could not be saved to disk.")
            }
        }
        return error.localizedDescription
    }
    var permissionsTitle: String { s("Разрешения macOS", "macOS permissions") }
    var microphonePermission: String { s("Микрофон", "Microphone") }
    var speechPermission: String { s("Распознавание речи", "Speech recognition") }
    var accessibilityPermission: String { s("Универсальный доступ", "Accessibility") }
    var openAction: String { s("Открыть", "Open") }
    var quitAction: String { s("Выйти из приложения", "Quit app") }
    var quitMenuAction: String { s("Выход", "Quit") }
    var versionPrefix: String { s("Версия", "Version") }
    var testDictationAction: String { s("Проверить диктовку", "Test dictation") }
    var stopRecordingAction: String { s("Завершить запись", "Stop recording") }
    var cancelRecordingAction: String { s("Отменить запись", "Cancel recording") }
    var preparingRecording: String { s("Подготовка…", "Preparing…") }
    var transcribingAction: String { s("Распознаю…", "Transcribing…") }

    // Dictation overlay & setup

    var dictationInserted: String { s("Текст вставлен", "Text inserted") }
    var dictationErrorTitle: String { s("Ошибка диктовки", "Dictation error") }
    var dictationAccessibilityListening: String { s("Диктовка: слушаю", "Dictation: listening") }
    var setupTryDictationTitle: String { s("Попробуйте диктовку", "Try dictation") }
    var setupTryDictationIntro: String {
        s("Зажмите клавиши и говорите. Отпустите, чтобы закончить.",
          "Hold the keys and speak. Release them to finish.")
    }
    var setupChangeShortcut: String { s("Изменить сочетание", "Change shortcut") }
    var setupModelTitle: String { s("Модель распознавания", "Recognition model") }
    var setupModelIntro: String {
        s("Выберите модель или добавьте свою. Apple Speech работает без загрузки.",
          "Pick a model or add your own. Apple Speech works without downloading.")
    }
    var setupAppleActive: String { s("Сейчас активна", "Active now") }
    var setupAllModels: String { s("Все модели и Hugging Face…", "All models and Hugging Face…") }
    var setupHistoryTitle: String { s("История диктовок", "Dictation history") }
    var setupHistoryIntro: String {
        s("Нажмите на микрофон в строке меню.", "Click the microphone in the menu bar.")
    }
    var setupDownloadInBackground: String { s("Загрузка в фоне", "Downloading in background") }
    var setupPreparingInBackground: String { s("Подготовка модели в фоне", "Preparing model in background") }
    var setupRetry: String { s("Повторить", "Retry") }
    var setupDownloadFailed: String { s("Не удалось загрузить модель", "Couldn't load the model") }
    var setupDownloadingTitle: String { s("Загрузка модели", "Model download") }
    var setupPreparingTitle: String { s("Подготовка модели", "Preparing model") }
    var setupDone: String { s("Готово", "Done") }
    var setupSkip: String { s("Пропустить", "Skip") }
    var setupBack: String { s("Назад", "Back") }
    var setupNext: String { s("Далее", "Next") }
    var setupHotkeyHint: String {
        s("Правый Option и / по умолчанию. Нажмите «Изменить сочетание», чтобы выбрать другое.",
          "Right Option and / by default. Choose “Change shortcut” to pick another.")
    }
    var setupTestDictationHint: String {
        s("Проверьте: текст появится только в истории, без вставки в чужие окна.",
          "Test it: the text goes to history only, never into another app.")
    }
    var menuAbout: String { s("О приложении", "About") }
    var menuSpeechToday: String { s("Речь сегодня", "Speech today") }
    var menuSpeechOpen: String { s("Открыть статистику речи", "Open speech statistics") }
    var menuSearch: String { s("Поиск по истории", "Search history") }
    var menuCloseSearch: String { s("Скрыть поиск", "Hide search") }
    var menuRowCopied: String { s("Скопировано", "Copied") }
    var overlayPositionLabel: String { s("Положение виджета", "Widget position") }
    var overlayPositionTopRight: String { s("Сверху справа", "Top right") }
    var overlayPositionTopLeft: String { s("Сверху слева", "Top left") }
    var overlayPositionBottomRight: String { s("Снизу справа", "Bottom right") }
    var overlayPositionBottomLeft: String { s("Снизу слева", "Bottom left") }
    func overlayPositionName(_ position: OverlayPosition) -> String {
        switch position {
        case .topRight: return overlayPositionTopRight
        case .topLeft: return overlayPositionTopLeft
        case .bottomRight: return overlayPositionBottomRight
        case .bottomLeft: return overlayPositionBottomLeft
        }
    }

    var dictationSavedFeedback: String {
        s("Диктовка сохранена в истории.", "The dictation was saved to history.")
    }
    var dictationHistoryDisabledFeedback: String {
        s("Речь распознана. История отключена.", "Speech recognized. History is off.")
    }
    var dictationSaveFailedFeedback: String {
        s("Речь распознана, но сохранить текст не удалось.", "Speech recognized, but the text could not be saved.")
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
        s("Выберите модель или добавьте свою. Apple Speech работает без загрузки.",
          "Pick a model or add your own. Apple Speech works without downloading.")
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
    var onboardingDownloadTitle: String { s("Скачиваем модель…", "Downloading model…") }
    var onboardingPreparingTitle: String { s("Подготавливаем модель…", "Preparing model…") }
    var onboardingReadyTitle: String { s("Модель готова", "The model is ready") }
    var onboardingDownloadFailedTitle: String {
        s("Не удалось подготовить модель", "Couldn't prepare the model")
    }
    var onboardingDownloadFallback: String {
        s("Пока работает Apple. Выбранная модель включится для следующей диктовки, когда будет готова.",
          "Apple keeps working for now. The selected model will be used for the next dictation once it is ready.")
    }
    var onboardingDownloadReadyHelp: String {
        s("Следующая диктовка будет использовать выбранную модель.",
          "The next dictation will use the selected model.")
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
            s("Проверяю диктовку.", "Checking dictation."),
            s("Отправить план встречи.", "Send the meeting agenda.")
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

    // Model library

    var modelLibraryTitle: String { s("Модели распознавания", "Recognition models") }
    var modelLibraryIntro: String {
        s("Модели скачиваются один раз и затем работают локально. Apple Speech доступен всегда.",
          "Models download once and then run locally. Apple Speech is always available.")
    }
    var installedModelsTitle: String { s("Установленные", "Installed") }
    var recommendedModelsTitle: String { s("Рекомендуемые", "Recommended") }
    var downloadsSectionTitle: String { s("Загрузки", "Downloads") }
    var noInstalledModels: String { s("Пока ничего не установлено", "Nothing installed yet") }
    var addModelAction: String { s("Добавить модель", "Add model") }
    var manageModelsAction: String { s("Управлять моделями…", "Manage models…") }
    var appleModelName: String { s("Системная модель Apple", "Apple system model") }
    var useModelAction: String { s("Использовать", "Use") }
    var inUseLabel: String { s("Используется", "In use") }
    var downloadAction: String { s("Скачать", "Download") }
    var deleteModelAction: String { s("Удалить", "Delete") }
    var disconnectModelAction: String { s("Отключить", "Disconnect") }
    var reconnectModelAction: String { s("Подключить", "Connect") }
    var deleteLocalGigaAMMessage: String {
        s("Будет удалена только локальная копия модели в папке приложения. Общий кэш Hugging Face и внешние файлы останутся без изменений.",
          "Only the local model copy in the app's folder will be deleted. The shared Hugging Face cache and external files will stay untouched.")
    }
    var retryAction: String { s("Повторить", "Retry") }
    var closeAction: String { s("Закрыть", "Close") }
    var customModelTitle: String { s("Своя модель Hugging Face", "Custom Hugging Face model") }
    var customModelPlaceholder: String { "owner/repo" }
    var customModelFieldLabel: String { s("Репозиторий Hugging Face", "Hugging Face repository") }
    var modelLibraryFooterHint: String {
        s("Модели работают локально после загрузки.", "Models run locally after download.")
    }
    var customModelHint: String {
        s("Вставьте owner/repo или ссылку на репозиторий Hugging Face. Ссылка на отдельный файл весов не подойдёт.",
          "Enter owner/repo or paste a Hugging Face repository link. A link to a single weight file won't work.")
    }
    var transformersLayoutError: String {
        s("Этот репозиторий в формате PyTorch/transformers и не запускается на встроенном движке MLX. Используйте MLX-конверсию модели (например, репозиторий с тегом mlx-audio).",
          "This repository uses the PyTorch/transformers layout and can't run on the on-device MLX engine. Use an MLX conversion instead (for example a repository tagged mlx-audio).")
    }
    var addCustomModelAction: String { s("Добавить", "Add") }
    var inspectingModel: String { s("Проверяем репозиторий…", "Inspecting repository…") }
    var downloadFailedTitle: String { s("Не удалось скачать модель", "Couldn't download the model") }
    var modelNotSupported: String { s("Архитектура не поддерживается", "Architecture not supported") }
    var modelReadyForUse: String { s("Готова к работе", "Ready to use") }
    var streamingModeLabel: String { s("Потоковая", "Streaming") }
    var segmentedModeLabel: String { s("Пакетная", "Batch") }
    var downloadingModelLabel: String { s("Скачивание модели", "Downloading model") }
    var modelLanguagesLabel: String { s("Языки", "Languages") }
    var modelLicenseLabel: String { s("Лицензия", "License") }

    /// Localizes user-facing errors at the UI boundary. Errors from the
    /// GigaAM package have no app-level type and fall back to their own text.
    func errorText(_ error: Error) -> String {
        if let error = error as? RecordingError {
            switch error {
            case .recognizerUnavailable(let locale):
                return s("Распознавание речи недоступно для \(locale). Проверьте Системные настройки > Клавиатура > Диктовка и попробуйте снова.",
                         "Speech recognition is unavailable for \(locale). Check System Settings > Keyboard > Dictation and try again.")
            case .onDeviceRecognitionUnavailable(let locale):
                return s("Распознавание на устройстве недоступно для \(locale). Включите диктовку в Системных настройках > Клавиатура и добавьте этот язык. Если это не помогло, попробуйте другой язык.",
                         "On-device speech recognition is unavailable for \(locale). Turn on Dictation in System Settings > Keyboard and add this language. If it remains unavailable, try another language.")
            case .speechAssetsMissing(let locale):
                return s("В macOS отсутствуют файлы распознавания для \(locale). Добавьте язык в Системных настройках > Клавиатура > Диктовка и дождитесь загрузки.",
                         "macOS is missing speech recognition files for \(locale). In System Settings > Keyboard > Dictation, add this language and let the download finish.")
            case .dictationDisabled:
                return s("Диктовка macOS отключена. Включите её в Системных настройках > Клавиатура > Диктовка.",
                         "macOS Dictation is disabled. Turn it on in System Settings > Keyboard > Dictation.")
            case .recognitionFailed(let locale, let nsError):
                return s("Не удалось распознать речь для \(locale): \(nsError.localizedDescription) (\(nsError.domain) \(nsError.code)).",
                         "Speech recognition failed for \(locale): \(nsError.localizedDescription) (\(nsError.domain) \(nsError.code)).")
            case .noSpeechDetected:
                return s("Речь не распознана. Проверьте выбранный микрофон и язык распознавания и попробуйте снова.",
                         "No speech was recognized. Check the selected microphone and recognition language, then try again.")
            case .audioInputUnavailable:
                return s("Нет доступного аудиовхода.", "No audio input is available.")
            case .audioConversionFailed:
                return s("Не удалось преобразовать аудио микрофона в 16 кГц моно для MLX.",
                         "Could not convert microphone audio to 16 kHz mono for MLX.")
            case .audioQueueOverflow:
                return s("Обработка звука не успевает за записью. Захват остановлен, чтобы не переполнить очередь.",
                         "Audio processing fell behind the recording. Capture was stopped to avoid an unbounded queue.")
            case .inputDeviceSelectionFailed(let name):
                return s("Не удалось использовать выбранный микрофон: \(name).",
                         "Could not use selected microphone: \(name).")
            case .noActiveRecording:
                return s("Нет активной записи.", "There is no active recording.")
            }
        }

        if let error = error as? PermissionError {
            switch error {
            case .microphoneDenied:
                return s("Требуется разрешение на микрофон. Включите его в Системных настройках > Конфиденциальность и безопасность > Микрофон.",
                         "Microphone permission is required. Check System Settings > Privacy & Security > Microphone and enable it for this app.")
            case .speechDenied:
                return s("Требуется разрешение на распознавание речи. Включите его в Системных настройках > Конфиденциальность и безопасность > Распознавание речи.",
                         "Speech Recognition permission is required. Check System Settings > Privacy & Security > Speech Recognition and enable it for this app.")
            case .speechRestricted:
                return s("Распознавание речи ограничено на этом Mac.",
                         "Speech Recognition is restricted on this Mac.")
            }
        }

        if let error = error as? AudioInputDeviceError {
            switch error {
            case .selectedDeviceUnavailable(let name):
                return s("Выбранный микрофон недоступен: \(name). Выберите другой микрофон в меню.",
                         "Selected microphone is unavailable: \(name). Choose another microphone from the menu.")
            case .couldNotSetInputDevice(let name):
                return s("Не удалось использовать выбранный микрофон: \(name).",
                         "Could not use selected microphone: \(name).")
            }
        }

        if let error = error as? MLXModelStoreError {
            switch error {
            case .invalidRepository:
                return s("Введите репозиторий как owner/repo.", "Enter a repository as owner/repo.")
            case .invalidResponse:
                return s("Сервер Hugging Face вернул нечитаемый ответ.",
                         "The Hugging Face server returned an unreadable response.")
            case .httpError(let code):
                return s("Hugging Face вернул HTTP \(code).", "Hugging Face returned HTTP \(code).")
            case .missingConfig:
                return s("В репозитории нет config.json, поэтому это не модель.",
                         "The repository has no config.json, so it is not a model.")
            case .unsupportedArchitecture(let type):
                return type.map {
                    s("Архитектура модели (\($0)) не поддерживается.",
                      "This model architecture (\($0)) is not supported.")
                } ?? s("Архитектура модели не поддерживается.",
                       "This model architecture is not supported.")
            case .transformersLayout:
                return transformersLayoutError
            case .unsafePath(let path):
                return s("Репозиторий содержит небезопасный путь файла: \(path).",
                         "The repository contains an unsafe file path: \(path).")
            case .configTooLarge(let bytes):
                return s("config.json в репозитории слишком большой (\(bytes) байт).",
                         "The repository's config.json is too large (\(bytes) bytes).")
            case .directoryCollision(let repositoryID):
                return s("Этот репозиторий использует тот же каталог кэша, что и \(repositoryID). Выберите другой репозиторий.",
                         "This repository would share a cache directory with \(repositoryID). Choose a different repository.")
            case .incompleteFile(let name):
                return s("Загруженный файл \(name) неполный.", "The downloaded file \(name) is incomplete.")
            case .checksumMismatch(let name):
                return s("Загруженный файл \(name) не прошёл проверку контрольной суммы.",
                         "The downloaded file \(name) failed its checksum.")
            case .notInstalled:
                return s("Модель не установлена.", "The model is not installed.")
            case .metalUnavailable:
                return s("Metal недоступен на этом Mac, поэтому локальные MLX-модели не могут работать. Можно использовать системную модель Apple.",
                         "Metal is not available on this Mac, so local MLX models can't run. You can use the Apple system model instead.")
            }
        }

        return error.localizedDescription
    }

    func modelSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return s("0 МБ", "0 MB") }
        let megabytes = Double(bytes) / 1_000_000
        if megabytes >= 1024 {
            let gigabytes = megabytes / 1024
            let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), gigabytes)
                .replacingOccurrences(of: ".", with: language == .ru ? "," : ".")
            return s("\(text) ГБ", "\(text) GB")
        }
        return s("\(Int(megabytes.rounded())) МБ", "\(Int(megabytes.rounded())) MB")
    }

    func modelLanguages(_ codes: [String]) -> String {
        let names = codes.map { code -> String in
            switch code {
            case "ru": return russianLanguage
            case "en": return englishLanguage
            default: return code.uppercased()
            }
        }
        return names.joined(separator: ", ")
    }

    func chunkLengthValue(_ seconds: Int) -> String {
        s("\(seconds) с", "\(seconds) s")
    }

    func chipWidthValue(_ points: Int) -> String {
        "\(points) pt"
    }
}
