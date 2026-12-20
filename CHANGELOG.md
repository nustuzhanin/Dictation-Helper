# Dictation Helper 1.1.0

[Русский](#русский) · [English](#english)

## Русский

Изменения относительно публичной версии **1.0.1** (`cf37c2a`).

### Распознавание речи и модели

- Появилась библиотека локальных моделей. Можно загрузить рекомендованную GigaAM v4 или добавить совместимую модель по ссылке на Hugging Face. Поддерживаются также Parakeet 110M и Qwen3-ASR 0.6B.
- Во время загрузки виден прогресс. Если выбранная модель ещё не готова, приложение может использовать Apple Speech. Движок для текущей записи выбирается в начале диктовки.
- Добавлены проверки загрузки и хранения моделей, обработка ошибок распознавания и автоматические тесты основных сценариев.

### Интерфейс

- Новый индикатор записи реагирует на громкость голоса. Рядом появляется однострочная капсула с распознаваемым текстом. При длинной фразе виден её конец. Положение виджета можно изменить.
- В меню микрофона видны до десяти последних диктовок. Наведите указатель на строку, чтобы прочитать её целиком. Можно скопировать весь текст, удалить запись, открыть настройки, посмотреть сведения о приложении или выйти.
- Обновлены первый запуск, пробная диктовка, библиотека моделей и настройки на русском и английском языках. Настройки разделены на «Основные», «Дополнительно» и «Речь».

### Слова-паразиты и статистика

- Вкладка «Речь» содержит один флажок «Выделять слова-паразиты и вести статистику». На новой установке он выключен. Флажок одновременно управляет подсветкой и учётом новых диктовок.
- Встроенный русско-английский словарь сопоставляет слова и фразы локально. Например, «ну вот» считается один раз. Совпадения подсвечиваются в виджете. Приложение сохраняет и вставляет текст без исправлений.
- После первой учтённой диктовки в меню микрофона рядом с настройками появится значок диаграммы. Нажмите его, чтобы открыть статистику. В подробной статистике доступны периоды, частота на 100 слов, динамика и рейтинг фраз. Пробные диктовки исключены. Отключение проверки сохраняет предыдущие результаты.
- Слова в словаре могут быть уместны по смыслу. Подсветка служит подсказкой и не оценивает контекст.

### История и конфиденциальность

- История хранится локально в зашифрованном виде. Ключ хранится в Связке ключей macOS. При обновлении приложение переносит прежние записи и проверяет новую копию.
- Можно отключить сохранение, очистить историю или выбрать лимит в 10, 30 либо 100 записей. Перед уменьшением лимита приложение запрашивает подтверждение, если потребуется удалить записи.
- Исправлены сообщения о сбоях сохранения, очистки и изменения лимита. Статистика слов хранится отдельно от истории.

### Вставка и стабильность

- Перед вставкой приложение проверяет активное приложение, окно и доступное поле. При отказе доступно ручное копирование с проверкой результата. Новое содержимое буфера, скопированное пользователем, имеет приоритет над отложенным восстановлением.
- Если ChatGPT для macOS не сообщает поле ввода, приложение повторяет запрос и может использовать идентификатор исходного активного окна. В таком режиме переход между двумя недоступными полями одного окна неразличим. Оставляйте курсор в нужном поле до конца диктовки.
- Исправлены быстрый повторный запуск, отпускание горячей клавиши, отмена пробы при закрытии окна и обработка запоздалых событий предыдущей записи.
- Ограничен объём аудио в очереди. Переполнение обрабатывается как ошибка. Сокращены повторные расчёты при отображении длинных фраз.
- Добавлены проверка доступности Metal и проверка целостности файлов GigaAM. Модель из внешнего кэша можно отключить без удаления исходных файлов.

## English

Changes since **1.0.1** (`cf37c2a`), the previous public release.

### Recognition and model library

- Download the recommended GigaAM v4 model or add a compatible Hugging Face repository. Supported recognition models also include Parakeet 110M and Qwen3-ASR 0.6B.
- Follow download progress in the model library. Apple Speech can handle dictation while a model is preparing. Engine selection stays fixed for each recording.
- Added model storage checks, clearer recognition errors and automated coverage of core workflows.

### Interface changes

- A voice-responsive indicator and a single-line live transcript show the latest words as you speak. You can reposition the widget.
- The microphone menu shows up to ten recent dictations. Hover for the full text, copy or delete an entry, open Settings or About, or quit.
- Updated onboarding, trial dictation, the model library and settings in English and Russian. Settings now has General, Advanced and Speech tabs.

### Filler words and statistics

- The Speech tab has one checkbox, **Highlight and count filler words**. It starts off on a fresh installation and controls both highlighting and statistics.
- A built-in Russian and English dictionary matches phrases before individual words. “You know” counts as one match. Highlights appear only in the widget. The inserted and saved text stays unchanged.
- After the first tracked dictation, a chart icon appears next to Settings in the microphone menu. Click it to open statistics. You can compare periods, review trends and see rates per 100 words and phrase rankings. Trials are excluded. Turning the feature off preserves existing counts.
- Dictionary matches can include meaningful uses of a word. Treat highlights as prompts for review.

### History and privacy

- Local history is encrypted with a key stored in macOS Keychain. The app migrates previous history and checks the new copy.
- Disable history, clear it or retain 10, 30 or 100 entries. Reducing the limit asks for confirmation if entries would be deleted.
- Improved error reporting for saving, clearing and changing retention. Filler statistics are stored separately.

### Paste and reliability

- The app checks the active application, window and available field before pasting. Manual copy verifies the result. Clipboard restoration respects newer user copies.
- When ChatGPT for macOS does not expose its editor, the app retries and may use the original active window ID. It cannot distinguish two inaccessible fields in the same window. Keep the cursor in the intended field until dictation finishes.
- Fixed quick restarts, shortcut release, cancellation of trials on window close and late events from previous recordings.
- Bounded audio buffering, added overflow handling and reduced repeated layout work for long transcripts.
- Added Metal availability and GigaAM integrity checks. Disconnect externally cached models without deleting their files.
