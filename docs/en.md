# Dictation Helper — User Guide

[← README](../README.md) · [Русская версия](ru.md) · [License](../LICENSE)

This guide covers installation, macOS permissions, on-device language models, everyday use, data storage, limitations, and troubleshooting. For a short overview, see the [README](../README.md).

> **Download:** get the `.dmg` from [Releases](https://github.com/nustuzhanin/Dictation-Helper/releases). Apple silicon is required.
>
> This guide also covers building from source.

---

## 1. What the app does

Hold the shortcut to dictate into the active field. Dictation Helper recognizes speech on your Mac and pastes completed segments. Click the menu bar microphone for history and settings.

Choose Apple Speech or a local model under **General → Recognition**. Download GigaAM v4 or add a compatible Hugging Face repository in the model library. Initial downloads require an internet connection. Language support depends on the selected model.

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

A microphone icon appears in the menu bar. Open it, then open the gear in the history header. Settings has three tabs — **General**, **Advanced** and **Speech**.

Use **Test dictation** in the footer for the first run. It starts a recording without needing a text field and saves the result to history on success.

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
2. Go to **Advanced → macOS permissions**.
3. Press **Open** next to **Accessibility**.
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

In **Settings → General → Language**, choose **Russian** (`ru-RU`) or **English** (`en-US`). The recognition language is independent of the interface language. On first launch both follow the macOS language: Russian selects `ru-RU`, and any other language selects `en-US`.

If the selected language’s assets are missing, the app reports that on-device recognition is unavailable. Install the language, wait for the download, and try again.

### 5.3 Microphone

**Settings → General → Microphone** lists available input devices. The default entry follows the system input. If a selected device disappears, the app shows it as unavailable; choose another device or the default.

---

## 6. Everyday use

### Dictation and paste

Focus a field, hold right Option and /, then release the keys. The indicator responds to your voice and the capsule shows the latest words. Completed segments are pasted as they become available. A recording creates one history entry.

Keep the original field focused. If ChatGPT for macOS does not expose a focused element, the app may check only the original window and process. In this case it cannot distinguish two inaccessible fields in the same window. If pasting fails, open **General → Interface & paste** and click the copy action beside the error message.

### History

Click the menu bar microphone. Hover to see a full transcript. Use the row actions to copy or delete it. The gear opens settings. The menu shows up to ten recent entries regardless of the retention limit.

## 7. Settings

- **General** covers the shortcut, microphone, language, engine, model library and paste options. With auto paste off, dictations go to the clipboard.
- **Advanced** covers segment length from 4 to 40 seconds, widget position, permissions and history. Retain 10, 30 or 100 entries, clear history or disable new entries. Turning history off keeps existing entries.
- **Speech** has one checkbox, **Highlight and count filler words**, initially off. A built-in Russian and English dictionary checks phrases and words. “You know” counts as one match. Highlighting leaves the transcript unchanged. After the first tracked dictation, a chart icon appears next to Settings in the microphone menu. Click it to open statistics. You can select a period or reset statistics there.

## 8. Data and privacy

- Recognition and dictionary matching run on your Mac. Model downloads contact model repositories.
- Local history is encrypted with a key in macOS Keychain. Clearing history leaves separately stored word statistics intact.
- Trial dictations are excluded from statistics and never pasted into other apps.
- When enabled, clipboard restoration saves the previous contents before a temporary write and restores them 1.2 seconds after completion if the clipboard has not changed. If the previous contents cannot be saved safely, auto paste stops.

## 9. Limitations

Dictionary matching cannot account for context. Some matches may be meaningful words. Apps and secure fields can reject automatic paste. Changing the app signature may reset macOS permissions.

## 10. Troubleshooting

### The chip appears, but no text is recognized

- Check the selected microphone in **General → Microphone**.
- Speak after the chip appears; very short presses may end before speech is captured.
- Check **Privacy & Security → Microphone** and **Speech Recognition**.
- Try **Test dictation** and watch the feedback line.

### “On-device recognition unavailable”

- Add the selected language in **System Settings → Keyboard → Dictation**.
- Wait for the download to finish.
- Relaunch the app.
- Confirm the recognition language in **General → Language**.

### Text is not pasted

- Enable **Accessibility** in **Advanced → macOS permissions**.
- Make sure **Paste text automatically** is on.
- Keep the original field focused while dictating.
- Some apps or secure fields reject synthetic paste; copy from history instead.

### The hotkey does not work

- Another app may use the same combination. Change it in **General → Shortcut**.
- Press **Change**, then press a combination that includes `⌘`, `⌥`, `⌃`, or `⇧`.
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
- SwiftPM — GigaAMNative, MLX Swift, MLX Audio Swift, Swift Hugging Face.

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

- `DictationModel.swift` coordinates recording and paste.
- `HistoryPopover.swift`, `SettingsView.swift` and `DictationOverlayView.swift` implement the main views.
- `FillerLexicon.swift` and `FillerAnalyzer.swift` implement dictionary matching. `SpeechHygieneStore.swift` stores statistics.
- `HistoryStore.swift` manages encrypted history.

## 13. Contributing

Issues and pull requests are welcome. Keep changes focused, follow the existing Swift style, keep both interface languages working, and run a Debug build before submitting.

---

## 14. License

MIT. See [LICENSE](../LICENSE). You can use, modify, and distribute the app, including commercially, provided the copyright notice and license text are retained. The software is provided without warranty.
