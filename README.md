<p align="center"><img src="artwork/DictationHelper.png" alt="" width="96"></p>

<h1 align="center">Dictation Helper</h1>

<p align="center"><strong>Dictate anywhere you can type on your Mac.</strong></p>

<p align="center"><a href="README.ru.md">Русский</a> · <strong>English</strong></p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/badge/release-v1.0.0-ec7831?style=flat-square" alt="Download release v1.0.0"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-70a70b?style=flat-square" alt="MIT License"></a>
</p>

![Hold right Option and / to dictate into a note. Recognized phrases appear at the cursor.](docs/dictation-demo-en.gif)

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

Dictation Helper recognizes speech on your Mac and pastes the text at your cursor. You can choose between two engines in settings.

- **Apple Speech** is built into macOS. It uses the language resources installed on your Mac. As you speak, the app pastes each completed segment into the text field.
- **GigaAM v4** is a model you can download from the app’s settings. It recognizes Russian and English in the same recording. In my own dictation, GigaAM makes fewer mistakes. Once downloaded, it works offline.

To find something you dictated earlier, click the microphone in the menu bar. From there, you can search your history and copy the text.

[User guide](docs/en.md) · [Third-party notices](Packages/GigaAMNative/THIRD_PARTY_NOTICES.md)

Copyright (c) 2026 [Nikita Ustiuzhanin](https://www.linkedin.com/in/nikita-ustyuzhanin/)
