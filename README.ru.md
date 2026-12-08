<p align="center"><img src="artwork/DictationHelper.png" alt="" width="96"></p>

<h1 align="center">Dictation Helper</h1>

<p align="center"><strong>Диктуйте везде, где на Mac можно набрать текст.</strong></p>

<p align="center"><strong>Русский</strong> · <a href="README.md">English</a></p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/badge/release-v1.0.1-ec7831?style=flat-square" alt="Скачать релиз v1.0.1"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-70a70b?style=flat-square" alt="Лицензия MIT"></a>
</p>

![Правый Option и / запускают диктовку. Распознанные фразы появляются в заметке на месте курсора.](docs/dictation-demo-ru.gif)

## С чего начать

Понадобится Mac с Apple Silicon и macOS 15.6 или новее.

### Установить из DMG

Скачайте файл `.dmg` из [последнего релиза](../../releases/latest), откройте его и перетащите Dictation Helper в папку **Программы**. Запустите приложение. В строке меню появится значок микрофона.

### Собрать из исходников

Для сборки нужен Xcode. Если Metal Toolchain ещё не установлен, загрузите его командой `xcodebuild -downloadComponent MetalToolchain`.

Из корня репозитория соберите и запустите приложение.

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

### Попробовать диктовку

Разрешите приложению использовать микрофон. Для автоматической вставки текста включите **Универсальный доступ**. Если используете движок Apple, также разрешите **Распознавание речи**.

Поставьте курсор, например, в поле сообщения. Зажмите правый `Option` и `/`, продиктуйте фразу и отпустите клавиши. Текст появится в сообщении. Сочетание клавиш можно изменить в настройках.

<a name="распознавание-через-gigaam-v4"></a>

## Как это работает

Dictation Helper распознаёт речь на вашем Mac и вставляет текст туда, где стоит курсор. В настройках можно выбрать один из двух движков.

- **Apple Speech** — встроенный движок macOS. Пока вы говорите, приложение вставляет в текстовое поле готовые фрагменты. Для диктовки используются языковые ресурсы macOS.
- **GigaAM v4** — модель, которую можно скачать из настроек приложения. Она распознаёт русский и английский в одной записи. На моих диктовках GigaAM делает меньше ошибок. После загрузки модель работает офлайн.

Чтобы вернуться к надиктованному тексту, нажмите на микрофон в строке меню. В истории можно найти нужную фразу и скопировать её.

[Руководство пользователя](docs/ru.md) · [Лицензии зависимостей](Packages/GigaAMNative/THIRD_PARTY_NOTICES.md)

Автор — [Никита Устюжанин](https://www.linkedin.com/in/nikita-ustyuzhanin/).
