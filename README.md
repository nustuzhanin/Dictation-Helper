<p align="center"><img src="artwork/DictationHelper.png" alt="" width="96"></p>

<h1 align="center">Dictation Helper</h1>

<p align="center"><strong>Dictate anywhere you can type on your Mac.</strong></p>

<p align="center"><a href="README.ru.md">Русский</a> · <strong>English</strong></p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/badge/release-latest-ec7831?style=flat-square" alt="Download latest release"></a>
  <a href="CHANGELOG.md#english">What’s new</a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-70a70b?style=flat-square" alt="MIT License"></a>
</p>

![The widget displays speech as it is recognized. The finished sentence appears at the cursor in Notes.](docs/dictation-demo-en.gif)

## Get started

You’ll need a Mac with Apple silicon running macOS 15.6 or later.

### Install from a DMG

Download the `.dmg` file from the [latest release](../../releases/latest), open it, and drag Dictation Helper into **Applications**. Launch the app. A microphone icon will appear in the menu bar.

### Build from source

You’ll need Xcode. If the Metal Toolchain is missing, download it with `xcodebuild -downloadComponent MetalToolchain`.

From the repository root, build and launch the app.

```bash
xcodebuild \
  -project 'dictation helper.xcodeproj' \
  -scheme 'dictation helper' \
  -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/local \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  build

open 'build/local/Build/Products/Debug/Dictation Helper.app'
```

### Try dictation

Allow the app to use your microphone. Enable **Accessibility** so it can paste text for you. If you use Apple Speech, also grant **Speech Recognition** permission.

Click in a text field, such as the message box in a chat. Hold the right `Option` key and `/`, speak a few words, then release both keys. Your words will appear in the message. You can change the shortcut in settings.

<a name="gigaam-v4-recognition"></a>

## How it works

Dictation Helper recognizes speech on your Mac and pastes the text at your cursor. Choose an engine or open the model library in Settings.

- **Apple Speech** is built into macOS. It uses the language resources installed on your Mac. As you speak, the app pastes each completed segment into the text field.
- **GigaAM v4** is a model you can download from the app’s settings. It recognizes Russian and English in the same recording. Once downloaded, it works offline.

Add compatible recognition models using a Hugging Face link in the model library. Click the menu bar microphone to copy one of your ten most recent dictations.

### Filler words

In **Settings → Speech**, enable **Highlight and count filler words**. The built-in dictionary highlights matches in the widget. For example, “you know” counts as one phrase. Your pasted text stays unchanged. After the first tracked dictation, a chart icon appears next to Settings in the microphone menu. Click it to open statistics.

[User guide](docs/en.md) · [Third-party notices](Packages/GigaAMNative/THIRD_PARTY_NOTICES.md)

Copyright (c) 2026 [Nikita Ustiuzhanin](https://www.linkedin.com/in/nikita-ustyuzhanin/)
