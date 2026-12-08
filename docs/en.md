# Dictation Helper — User Guide

[← README](../README.md) · [Русская версия](ru.md) · [License](../LICENSE)

This guide covers installation, macOS permissions, on-device language models, everyday use, data storage, limitations, and troubleshooting. For a short overview, see the [README](../README.md).

> **Download:** get the `.dmg` from [Releases](https://github.com/nustuzhanin/Dictation-Helper/releases). Apple silicon is required.
>
> This guide also covers building from source.

---

## 1. What the app does

Dictation Helper is a menu bar app for macOS. It records while you hold a hotkey, recognizes speech locally with native GigaAM v4 or the system Speech framework, and pastes finished text chunks into the field that was focused when you started.

It is designed for private dictation:

- no cloud recognition fallback;
- no analytics or telemetry;
- local history of the last 10 dictations.

The menu bar microphone opens history, not a recording control. Recording is controlled by the hotkey.

---

## 2. Requirements

- macOS 15.6 or later.
- Apple Silicon, Xcode 26.3 or later, and Metal Toolchain for current source builds.
- An Apple Development certificate, or Xcode’s **Sign to Run Locally**.
- On-device Dictation assets for `ru-RU` and/or `en-US`.
- Microphone, Speech Recognition, and Accessibility permissions.

The project uses system frameworks plus MLX Swift through the local `GigaAMNative` package. GigaAM v4 inference runs directly in Swift without Python. See the [GigaAM setup](../README.md#gigaam-v4-recognition) for model downloads, offline cache reuse, and [runtime checks](../Packages/GigaAMNative/README.md).

---

## 3. Installation

Download the ready-built DMG from **Releases**, open it, drag **Dictation Helper** to Applications, and launch it. The steps below build the app from source.

### 3.1 Get the source

```bash
git clone https://github.com/nustuzhanin/Dictation-Helper.git
cd Dictation-Helper
open "dictation helper.xcodeproj"
```

### 3.2 Configure signing

1. Select the **dictation helper** project.
2. Open **Signing & Capabilities** for the **dictation helper** target.
3. Choose your team.
4. Select an **Apple Development** certificate.
5. Replace the placeholder bundle identifier `com.example.dictation-helper` with your own unique identifier, for example `com.yourname.dictation-helper`.

The repository does not contain a team ID. You must choose your own team in Xcode, or pass `DEVELOPMENT_TEAM` on the command line. The bundle identifier and signing identity are part of the app’s identity for macOS privacy permissions. Changing either one can make macOS treat the build as a different app.

### 3.3 Build

In Xcode, select the **dictation helper** scheme and press `⌘R`.

From the command line:

```bash
xcodebuild \
  -project "dictation helper.xcodeproj" \
  -scheme "dictation helper" \
  -configuration Release \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" \
  DEVELOPMENT_TEAM=TEAMID \
  build
```

Use the identity and team shown in Xcode. If you use automatic signing, omit the manual signing flags and let Xcode manage the profile.

### 3.4 Install the app

Copy `Dictation Helper.app` to `/Applications` and launch it there. Keeping the app in a stable location avoids confusion when macOS records permission grants and when you replace the build with a newer one.

For a locally built app, there is normally no Gatekeeper quarantine. If you ever download a build from the internet and macOS refuses to open it, use right-click → **Open**, or **System Settings → Privacy & Security → Open Anyway**.

### 3.5 First launch

A microphone icon appears in the menu bar. Open it, then open the gear in the history header. The Settings window has two tabs, **Основные** and **Дополнительно**.

Use **Проверить диктовку** in the footer for the first run. It starts a recording without needing a text field and saves the result to history on success.

---

## 4. macOS permissions

| Permission | Required | Purpose |
|---|---|---|
| Microphone | Yes, for recording | Captures audio. |
| Speech Recognition | Yes, for recognition | Allows the app to use the system speech recognizer. |
| Accessibility | Only for automatic paste | Lets the app send the paste shortcut to the focused field. |

### 4.1 Grant permissions

On first use, macOS prompts for Microphone and Speech Recognition. Accept the prompts.

For Accessibility:

1. Open the gear in the history header.
2. Go to **Дополнительно → Разрешения macOS**.
3. Press **Открыть** next to **Универсальный доступ**.
4. Enable `Dictation Helper` in the list.
5. Relaunch the app if the change is not picked up immediately.

If the app is not listed in the Accessibility pane, press `+` and select `/Applications/Dictation Helper.app`.

### 4.2 What happens without Accessibility

The app still records and recognizes. It cannot paste automatically, so the finished transcript is copied to the clipboard. You can paste it manually.

### 4.3 Rebuilding and permission resets

macOS associates permission grants with the app’s code identity. If you rebuild with a different certificate, team, or bundle identifier, macOS may ask for permissions again. This is expected.

If permission prompts never appear, or a grant seems stale, you can reset the app’s TCC records (advanced). Use the bundle identifier you set; the example below uses the placeholder:

```bash
tccutil reset Microphone com.example.dictation-helper
tccutil reset SpeechRecognition com.example.dictation-helper
tccutil reset Accessibility com.example.dictation-helper
```

Relaunch the app afterwards and trigger the corresponding action again.

---

## 5. On-device language models

The app requires on-device recognition. It does not send audio to a server when a model is missing.

### 5.1 Install Dictation languages

1. Open **System Settings → Keyboard → Dictation**.
2. Turn Dictation on.
3. Add Russian and/or English.
4. Wait for macOS to finish downloading the language assets.
5. Relaunch Dictation Helper.

### 5.2 Select the recognition language

In **Settings → Основные → Язык**, choose **Русский** (`ru-RU`) or **Английский** (`en-US`). The recognition language is independent of the interface language. On first launch both follow the macOS language: Russian selects `ru-RU`, and any other language selects `en-US`.

If the selected language’s assets are missing, the app reports that on-device recognition is unavailable. Install the language, wait for the download, and try again.

### 5.3 Microphone

**Settings → Основные → Микрофон** lists available input devices. The default entry follows the system input. If a selected device disappears, the app shows it as unavailable; choose another device or the default.

---

## 6. Everyday use

### 6.1 Dictate into the focused field

1. Put the cursor in a text field.
2. Hold `Right Option` + `/` (the default hotkey) and speak.
3. Release the keys when you finish.

The floating chip shows:

- **«Слушаю»** while recording, with the latest recognized words when available;
- **«Распознаю…»** while the last chunk is finalized.

The target field receives only finalized chunks. There is no live typing into the field.

### 6.2 Chunk timing

The minimum chunk length is configured in **Дополнительно → Длина фрагмента** (4–40 s, default 5 s).

- A chunk closes at the first pause of at least 0.25 s after the minimum length.
- If you do not pause, a hard cap closes the chunk. At the default 5 s, the cap is 8 s.
- Audio captured while a chunk finalizes is buffered and replayed into the next chunk, so speech at the seam is not lost.
- When you release the hotkey, the last segment waits for the recognizer to finalize before the session ends.

### 6.3 Paste or clipboard

With **Автоматически вставлять текст** on, each finalized chunk is pasted into the original field.

With it off, the finished transcript is copied to the clipboard at the end of the session.

If **Восстанавливать буфер обмена** is on, the app saves the clipboard before recording and restores it after pasting. With auto paste off, the transcript replaces the clipboard instead.

### 6.4 Focus changes

The app remembers the focused field when dictation starts. Before each chunk, it checks that the same app is active and the same accessibility element still has focus.

If focus moved or the field disappeared:

- later chunks are not pasted;
- the full transcript is saved in history;
- the clipboard is left untouched (auto paste was on).

This avoids writing the rest of a dictation into the wrong place. If you need the text, open history and copy it.

### 6.5 History

Click the microphone in the menu bar. The history panel opens with the search field focused.

- The last 10 non-empty sessions are stored, newest first.
- One recording session creates one entry with the full transcript, even if it was pasted in chunks.
- Repeat click, `Esc`, or a click outside closes the panel.
- The query resets when the panel opens.
- **Copy** copies the full entry and closes the panel.
- **Delete** removes the entry immediately and keeps the current query.
- The `EN`/`РУ` button switches the interface language.
- The gear closes history and opens Settings.

Rows show a one-line preview. With an active query, the preview centers on the first match and highlights it.

### 6.6 Search

Search matches the full text of each entry.

- Case-insensitive.
- `ё` and `е` are treated as the same letter.
- All words in the query must match, in any order.
- The first match is highlighted.
- An empty history shows “Пока нет диктовок”; a query with no matches shows “Ничего не найдено”.

### 6.7 Test dictation

The footer of the Settings window controls a test recording:

- **Проверить диктовку** — start.
- **Завершить запись** — stop and save to history.
- **Отменить запись** — discard.

Test dictation never pastes into another app. On success, the panel shows “Диктовка сохранена в истории.” On failure, it shows a message to check the microphone and permissions.

---

## 7. Settings reference

| Tab | Setting | Default | Notes |
|---|---|---|---|
| Основные | Горячая клавиша | `правый ⌥ + /` | Press **Изменить**, then press a combination with at least one modifier. `Esc` cancels. |
| Основные | Язык | System language (`ru-RU`/`en-US`) | Recognition language: Russian or English. |
| Основные | Микрофон | System default | Input device. |
| Основные | Автоматически вставлять текст | On | Off copies the transcript to the clipboard. |
| Основные | Восстанавливать буфер обмена | On | Only relevant when auto paste is on. |
| Дополнительно | Длина фрагмента | `5 с` | 4–40 s, step 1. |
| Дополнительно | Ширина виджета | `190 pt` | 140–380 pt, step 10. Long text is truncated from the head. |
| Дополнительно | Разрешения macOS | — | Buttons open the relevant System Settings panes. |
| Дополнительно | Выйти из приложения | — | Quits the app. |
| History header | Язык интерфейса | System language (Russian/English) | `EN`/`РУ` toggle. |

---

## 8. Data and privacy

- **Audio.** Processed locally by GigaAM v4 or the system Speech framework with `requiresOnDeviceRecognition = true`. There is no cloud fallback. Network access is used only to prepare GigaAM weights; audio and transcripts are never uploaded.
- **History.** Stored locally in the app’s `UserDefaults` as plain text. It contains the last 10 non-empty transcripts and is not encrypted, synced, or uploaded.
- **Clipboard.** Used temporarily to paste each chunk. If clipboard restore is enabled, the previous contents are restored after the session.
- **Telemetry.** None.

Because history is plain text on disk, avoid dictating secrets that you do not want stored locally. Delete entries with the trash button in history.

---

## 9. Limitations and non-goals

- **Early 1.0 release.** A notarized DMG is available, but there is no installer wizard, auto-updater, or release channel yet.
- **macOS 15.6+.** The current 1.0 release and source builds require Apple Silicon. Intel is not supported by this release.
- **On-device only.** No cloud accuracy boost, no server-side punctuation, no language switching mid-session.
- **Two recognition languages.** `ru-RU` and `en-US` only.
- **Two interface languages.** Russian and English only.
- **No live insertion.** The target field receives finalized chunks; live text is only in the chip.
- **Short local history.** 10 entries, no export, sync, or full-text archive.
- **Accessibility required for paste.** Some apps may reject synthetic `⌘V`. Use history and copy manually in that case.
- **Conservative focus handling.** A focus change stops pasting for the rest of the session. This is a safety feature, not a bug.
- **No per-app profiles or command mode.** The app does not rewrite selected text or execute voice commands.
- **Signing caveats.** Rebuilding with a different identity can reset macOS permission grants.

---

## 10. Troubleshooting

### The chip appears, but no text is recognized

- Check the selected microphone in **Основные → Микрофон**.
- Speak after the chip appears; very short presses may end before speech is captured.
- Check **Privacy & Security → Microphone** and **Speech Recognition**.
- Try **Проверить диктовку** and watch the feedback line.

### “On-device recognition unavailable”

- Add the selected language in **System Settings → Keyboard → Dictation**.
- Wait for the download to finish.
- Relaunch the app.
- Confirm the recognition language in **Основные → Язык**.

### Text is not pasted

- Enable **Универсальный доступ** in **Дополнительно → Разрешения macOS**.
- Make sure **Автоматически вставлять текст** is on.
- Keep the original field focused while dictating.
- Some apps or secure fields reject synthetic paste; copy from history instead.

### The hotkey does not work

- Another app may use the same combination. Change it in **Основные → Горячая клавиша**.
- Press **Изменить**, then press a combination that includes `⌘`, `⌥`, `⌃`, or `⇧`.
- Check that the menu bar icon is still present.

### Permission prompts do not appear

- Open the relevant pane in **Privacy & Security** and enable the app manually.
- If the app is not listed for Accessibility, add it with `+`.
- Reset the app’s TCC records (see section 4.3) and relaunch.

### The app will not open

- For a downloaded or ad-hoc build, use right-click → **Open**, or **Privacy & Security → Open Anyway**.
- Prefer an Apple Development signature for daily use.

### The Settings window is missing

Click the gear in the history header. The app is a menu bar app, so there is no main window.

---

## 11. Building and signing notes

- **Bundle identifier:** placeholder `com.example.dictation-helper`; replace it with your own unique identifier. The repository contains no team ID. The official notarized DMG uses `com.dictationhelper.mac`.
- **Deployment target:** macOS 15.6.
- **Signing:** Apple Development certificate recommended. **Sign to Run Locally** works but is ad-hoc; rebuilding can invalidate permission grants.
- **Stable install path:** `/Applications/Dictation Helper.app` is recommended.
- **Dependencies:** none; system frameworks only.

Release build command:

```bash
xcodebuild \
  -project "dictation helper.xcodeproj" \
  -scheme "dictation helper" \
  -configuration Release \
  build
```

---

## 12. Project structure

```
DictationHelperApp.swift        App entry point, MenuBarExtra, Settings scene
MenuBarView.swift               History panel: search, copy/delete, language, gear
SettingsView.swift              Two-tab settings window and test dictation
DictationModel.swift            Recording, chunking, paste orchestration, focus guard
RecordingController.swift       AVAudioEngine + SFSpeechRecognizer
DictationHistory.swift          Entries, persistence, search and preview logic
Localization.swift              Russian/English interface strings
InterfaceTheme.swift            Palette, field styles, shared metrics
AppSettings.swift               Persisted settings and defaults
HotkeyManager.swift             Carbon global hotkey
PasteController.swift           Focused-element tracking and ⌘V
ClipboardManager.swift          Clipboard capture and restore
PermissionsManager.swift        Microphone, speech, and accessibility checks
StatusIndicatorController.swift Floating listening chip
AudioInputDeviceManager.swift   Input device discovery
```

---

## 13. Contributing

Issues and pull requests are welcome. Keep changes focused, follow the existing Swift style, keep both interface languages working, and run a Debug build before submitting.

---

## 14. License

MIT. See [LICENSE](../LICENSE). You can use, modify, and distribute the app, including commercially, provided the copyright notice and license text are retained. The software is provided without warranty.
