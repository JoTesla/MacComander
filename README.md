# MacComander

Нативный двухпанельный файловый менеджер для macOS в стиле **Pearcleaner** с функциональностью **Total Commander**.  
Native dual-pane file manager for macOS combining the translucent **Pearcleaner** aesthetic with **Total Commander** workflows.

![MacComander Main Window](docs/screenshots/maccomander-main.jpg)

## Почему «MacComander» с одной «M»? / Why one “M”?

Написание **MacComander** с одной буквой `m` — намеренное авторское решение: минимализм без лишних букв и байтов (*Lightweight Edition — 1 M Only!*).  
Spelling **MacComander** with a single `m` is intentional: lightweight minimalism with zero extra bytes (*One 'm' is enough!*).

![Why MacComander has one M](docs/screenshots/why-one-m.jpg)

## Возможности / Features

- **Две парящие панели (`HSplitView` + `NSVisualEffectView`)** — нативная прозрачность/vibrancy, поддержка Светлой и Тёмной тем macOS и `NSTableView` на 100 000+ строк.
- **4 пресета масштабирования (`InterfaceScale`)** — Compact, Standard, Large, Extra Large (`Cmd +`, `Cmd -`, `Cmd 0`).
- **Вкладки и навигация** — обычные и закреплённые (`Locked`) вкладки, breadcrumbs + `Cmd+L`, история переходов (`Alt+Down`), сохранение и восстановление сессии вкладок.
- **Окно настроек (`Cmd+,`)** — управление отображением кнопок закрытия (`x`), закрытие вкладок средней кнопкой мыши, переназначение горячих клавиш (`Cmd+T`, `Cmd+Shift+S`, `Cmd+W`, `Cmd+D`).
- **Цветовые темы и онлайн-каталоги** — встроенные пресеты (`Pearcleaner Adaptive`, `Dark Graphite`, `Solarized Dark`, `One Dark Pro`), импорт тем **VS Code** (`.json`/`.jsonc`), **JetBrains / IntelliJ IDEA** (`.theme.json`, `.icls`/`.xml`), **iTerm2-Color-Schemes**, а также встроенные онлайн-каталоги (GitHub `iTerm2-Color-Schemes` и Open VSX `.vsix`).
- **Фоновые файловые операции (`F5`–`F8`)** — очередь задач с отслеживанием скорости и ETA, 6 режимов разрешения конфликтов, инлайн-переименование (`Shift+F6`), Drag-and-Drop.
- **Поиск и фильтр** — мгновенный Quick Filter (`Cmd+S`) и расширенный поиск (`Alt+F7`) по маске, RegEx, содержимому (`UTF-8`/`Windows-1251`), размеру и дате с выгрузкой результатов на панель («Файлы на панель»).
- **Просмотрщик Lister (`F3`) и Quick Look (`Cmd+Y`)** — `mmap`-чтение гигабайтных файлов без загрузки в RAM, переключение `UTF-8`/`CP1251`/`ASCII`, Hex-дамп, подсветка синтаксиса с поддержкой тем, медиа (`AVKit`, `PDFKit`), режим Quick View (`Cmd+Q`).
- **Инструменты** — групповое переименование (`Cmd+M`) с `Undo`, построчный diff файлов, синхронизация каталогов, подсчёт и проверка контрольных сумм (`SHA256`, `MD5`, `CRC32`), VFS для архивов (`.zip`, `.tar`, `.gz`, `.tgz`, `.7z`) и SFTP/FTP/SMB подключений (`Cmd+K`) с хранением паролей в Keychain.
- **Встроенный PTY-терминал (`Ctrl+O` / `F9`)** — парсер VT100/ANSI (CSI/SGR, OSC, `TIOCSWINSZ`, буферизация UTF-8) и автоматическая синхронизация рабочего каталога (`cd`) с активной панелью.
- **Модульная архитектура SPM (Swift 6 Strict Concurrency)** — 9 изолированных таргетов без `.xcodeproj` и `xcodebuild`.

## Стек / Tech Stack

- macOS 15.0+ (Apple Silicon / Intel)
- Swift 6 (`swift-tools-version: 6.0`, strict concurrency)
- SwiftUI, AppKit, QuickLookUI, AVKit, PDFKit, CryptoKit, Compression, AppleArchive, Network, Security
- Swift Testing (`import Testing`)

## Сборка и запуск / Build & Run

```bash
# Сборка
swift build

# Тесты (CommandLineTools без XCTest)
swift test --enable-swift-testing --disable-xctest \
  -Xswiftc -load-resolved-plugin -Xswiftc "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib##TestingMacros" \
  -Xswiftc -plugin-path -Xswiftc "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"

# Сборка dist/MacComander.app с иконкой и ad-hoc подписью
./scripts/build_app.sh

# Упаковка dist/MacComander.dmg
./scripts/package_dmg.sh
```

### Релиз DMG в GitHub / Automated DMG Release

Сборка и публикация `.dmg` в GitHub Releases настроены в `.github/workflows/ci.yml` только по релизному тегу (`v*`, `release-*`) или через ручной запуск `workflow_dispatch`:

```bash
git tag v1.0.0
git push origin v1.0.0
```

## Горячие клавиши / Hotkeys

| Клавиша / Shortcut | Действие / Action |
| --- | --- |
| `Tab` | Переключить активную панель / Switch active panel |
| `Cmd + ,` | Настройки (Вкладки, Хоткеи, Темы) / Settings |
| `Cmd + T` | Новая вкладка (настраивается) / New tab |
| `Cmd + Shift + S` | Сохранить состояние всех вкладок (настраивается) / Save tabs session |
| `Cmd + 1` / `Cmd + 2` | Левая / Правая панель |
| `Cmd + +` / `Cmd + -` / `Cmd + 0` | Увеличить / Уменьшить / Сбросить масштаб |
| `Cmd + M` / `Alt + F7` / `Cmd + K` | Multi-Rename / Поиск / Подключения SFTP-FTP-SMB |
| `F3` / `Cmd + Q` / `Cmd + Y` | Lister / Quick View / Quick Look |
| `F4` / `Shift + F6` | Правка / Инлайн-переименование |
| `F5` / `F6` / `F7` / `F8` | Копия / Перенос / Новая папка / Удалить |
| `Ctrl + O` / `F9` | Встроенный терминал / Embedded terminal |

## Лицензия / License

MIT License — см. [LICENSE](LICENSE).
