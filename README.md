# MacComander

**Русский** | [English](README.en.md)

Нативный двухпанельный файловый менеджер для macOS в стиле **Pearcleaner** с функциональностью **Total Commander**.

Экономим байты данных, поэтому убрали лишнюю букву `m`.

![MacComander — экономим байты](docs/screenshots/why-one-m.jpg)

![Главное окно MacComander](docs/screenshots/maccomander-main.jpg)

| Тёмная тема | Светлая тема |
| --- | --- |
| ![Тёмная тема MacComander](docs/screenshots/maccomander-dark.jpg) | ![Светлая тема MacComander](docs/screenshots/maccomander-light.jpg) |

| Обновлённый интерфейс и встроенный анализатор диска | Анализатор диска (отдельное окно) |
| --- | --- |
| ![Обновлённый интерфейс MacComander со встроенным анализатором диска](docs/screenshots/maccomander-new-ui.jpg) | ![Анализатор диска MacComander](docs/screenshots/maccomander-disk-analyzer.jpg) |

## Возможности

- **Две парящие панели (`HSplitView` + `NSVisualEffectView`)** — нативная прозрачность/vibrancy, поддержка Светлой и Тёмной тем macOS и три режима отображения для каждой вкладки: Таблица (100 000+ строк), Список и Папки.
- **Адаптивный тулбар и 4 пресета масштаба (`S / M / L / XL`)** — Compact, Standard, Large, Extra Large (`Cmd +`, `Cmd -`, `Cmd 0`), поштучное сжатие кнопок дисков в иконки и выпадающее меню, быстрые подсказки.
- **Вкладки и навигация** — обычные и закреплённые (`Locked`) вкладки, breadcrumbs + `Cmd+L`, история переходов (`Alt+Down`), сохранение и восстановление сессии вкладок.
- **Окно настроек (`Cmd+,`)** — управление отображением кнопок закрытия (`x`), закрытие вкладок средней кнопкой мыши, выбор режима правой кнопки мыши (контекстное меню / выделение), подписи кнопок тулбара, переназначение горячих клавиш (`Cmd+T`, `Cmd+W`, `Cmd+D`).
- **Цветовые темы и онлайн-каталоги** — встроенные пресеты (`MacComander Adaptive`, `MacComander Dark Graphite`, `Solarized Dark`, `One Dark Pro`), импорт тем **VS Code** (`.json`/`.jsonc`), **JetBrains / IntelliJ IDEA** (`.theme.json`, `.icls`/`.xml`), **iTerm2-Color-Schemes**, а также встроенные онлайн-каталоги (GitHub `iTerm2-Color-Schemes` и Open VSX `.vsix`).
- **Фоновые файловые операции (`F5`–`F8`)** — очередь задач с отслеживанием скорости и ETA, 6 режимов разрешения конфликтов, инлайн-переименование (`Shift+F6`), Drag-and-Drop.
- **Поиск и фильтр** — мгновенный Quick Filter (`Cmd+S`) и расширенный поиск (`Alt+F7`) по маске, RegEx, содержимому (`UTF-8`/`Windows-1251`), размеру и дате с выгрузкой результатов на панель («Файлы на панель»).
- **Просмотрщик Lister (`F3`) и Quick Look (`Cmd+Y`)** — `mmap`-чтение гигабайтных файлов без загрузки в RAM, переключение `UTF-8`/`CP1251`/`ASCII`, Hex-дамп, подсветка синтаксиса с поддержкой тем, медиа (`AVKit`, `PDFKit`), режим Quick View (`Cmd+Q`).
- **Инструменты** — групповое переименование (`Cmd+M`) с `Undo`, построчный diff файлов, синхронизация каталогов, подсчёт и проверка контрольных сумм (`SHA256`, `MD5`, `CRC32`), VFS для архивов (`.zip`, `.tar`, `.gz`, `.tgz`, `.7z`) и быстрое подключение SFTP/FTP/SMB (`Cmd+K`) с Bonjour-обнаружением и хранением паролей в Keychain.
- **Встроенный PTY-терминал (`Ctrl+O` / `F9`)** — парсер VT100/ANSI (CSI/SGR, OSC, `TIOCSWINSZ`, буферизация UTF-8) и автоматическая синхронизация рабочего каталога (`cd`) с активной панелью.
- **Анализатор диска (Sunburst)** — прогрессивное живое сканирование, кэш размеров папок, встроенная нижняя панель со вкладками (терминалы + анализатор) или отдельное окно, фильтр внешних дисков и быстрая очистка Корзины.
- **Настраиваемый тулбар, языки и темы** — управление набором и порядком кнопок тулбара, отдельное системное меню «Инструменты», локализация интерфейса (RU/EN через внешние `.lang`-файлы), автоматическое переключение тем вслед за системой и ротация тем при запуске.
- **Модульная архитектура SPM (Swift 6 Strict Concurrency)** — 9 изолированных таргетов без `.xcodeproj` и `xcodebuild`.

## Стек

- macOS 15.0+ (Apple Silicon / Intel)
- Swift 6 (`swift-tools-version: 6.0`, strict concurrency)
- SwiftUI, AppKit, QuickLookUI, AVKit, PDFKit, CryptoKit, Compression, AppleArchive, Network, Security
- Swift Testing (`import Testing`)

## Сборка и запуск

```bash
# Сборка
swift build

# Тесты (CommandLineTools без XCTest)
swift test --build-system native --enable-swift-testing --disable-xctest \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xswiftc -load-resolved-plugin -Xswiftc "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib##TestingMacros"

# Сборка dist/MacComander.app с иконкой и ad-hoc подписью
./scripts/build_app.sh

# Упаковка dist/MacComander.dmg
./scripts/package_dmg.sh
```

### Релиз DMG в GitHub

Сборка и публикация `.dmg` в GitHub Releases описаны в `.github/workflows/ci.yml` по релизному тегу (`v*`, `release-*`) или через ручной запуск `workflow_dispatch`:

```bash
git tag -a v1.0.1 -m "Релиз MacComander v1.0.1"
git push origin v1.0.1
```

## Горячие клавиши

| Клавиша | Действие |
| --- | --- |
| `Tab` | Переключить активную панель |
| `Cmd + ,` | Настройки (Вкладки, Хоткеи, Темы) |
| `Cmd + T` | Новая вкладка (настраивается) |
| `Shift + ↑/↓` / `ПКМ` | Диапазонное выделение / выделение файлов или меню (в настройках) |
| `Cmd + 1` / `Cmd + 2` | Левая / Правая панель |
| `Cmd + +` / `Cmd + -` / `Cmd + 0` | Увеличить / Уменьшить / Сбросить масштаб |
| `Cmd + M` / `Alt + F7` / `Cmd + K` | Групповое переименование / Поиск / Подключения SFTP-FTP-SMB |
| `F3` / `Cmd + Q` / `Cmd + Y` | Просмотрщик Lister / Быстрый просмотр / Quick Look |
| `F4` / `Shift + F6` | Правка / Инлайн-переименование |
| `F5` / `F6` / `F7` / `F8` | Копирование / Перемещение / Новая папка / Удаление |
| `Ctrl + O` / `F9` | Встроенный терминал |

## Лицензия

MIT License — см. [LICENSE](LICENSE).

> **Disclaimer:** MacComander is an independent open-source project inspired by Pearcleaner and Total Commander. All product names, logos, and brands are property of their respective owners and are used for reference purposes only.
