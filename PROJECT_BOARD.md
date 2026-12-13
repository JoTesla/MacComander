# PROJECT BOARD — MacCommander

> **Стек:** Swift 6.4+ / SPM (`swift-tools-version: 6.0`) / macOS 15.0+ / Swift Testing (`import Testing`)
> **Репозиторий:** `https://github.com/JoTesla/MacComander.git`
> **Стиль UI:** Pearcleaner (vibrancy, карточки `cornerRadius: 12`, 4 пресета масштаба) + эргономика Total Commander

---

## Беклог

### ЭПИК 1: Каркас проекта, UI-система, прозрачность и масштабирование (`EPIC-001`)
_(завершен)_

### ЭПИК 2: Файловый движок, навигация, вкладки и клавиатурное управление (`EPIC-002`)
_(завершен)_

### ЭПИК 3: Менеджер фоновых файловых операций (`EPIC-003`)
_(завершен)_

### ЭПИК 4: Поиск файлов (`Alt+F7` / `Cmd+F`) и Быстрый фильтр (`EPIC-004`)
_(завершен)_

### ЭПИК 5: Встроенный просмотрщик Lister (`F3`) и Quick Look (`EPIC-005`)
_(завершен)_

### ЭПИК 6: Групповое переименование (`Cmd+M` - Multi-Rename Tool) (`EPIC-006`)
_(завершен)_

### ЭПИК 7: Сравнение файлов, синхронизация каталогов и контрольные суммы (`EPIC-007`)
_(завершен)_

### ЭПИК 8: Виртуальная файловая система (VFS) — Архивы и SFTP (`EPIC-008`)
_(завершен)_

### ЭПИК 9: Терминал VT100, Настройки (Вкладки, Хоткеи, Темы VS Code/IntelliJ) и Релиз (`EPIC-009`)
_(завершен)_

---

## В работе

_(пусто)_

## Тестирование QA

_(пусто)_

## Код ревью

_(пусто)_

## Готово

- [x] `EPIC-009` — Терминал VT100, Настройки (Вкладки, Хоткеи, Темы VS Code/IntelliJ) и Релиз
- [x] `TASK-019` — Скриншот в `README.md`, финальная сборка `.app`/`.dmg`, инициализирующий коммит и push в GitHub
- [x] `TASK-018` — Окно настроек (`Cmd+,`): настройки вкладок, хоткеи (`Cmd+T`, `Cmd+Shift+S`), цветовые темы VS Code/IntelliJ/iTerm2 + онлайн-каталоги и однострочное усечение таблицы (`...`)
- [x] `TASK-017` — Парсер VT100/ANSI escape-последовательностей, буфер UTF-8 и `TIOCSWINSZ` во встроенном терминале + `TerminalANSIParserTests`

- [x] `EPIC-008` — Виртуальная файловая система (VFS) — Архивы и SFTP
- [x] `TASK-016` — UI подключений (`Cmd+K`), интеграция VFS в панели (`Enter` в архив, `F5` распаковка/упаковка, `F4` правка) и финальная сборка `dist/MacCommander.app` + `dist/MacCommander.dmg`

- [x] `TASK-015` — `ArchiveVFSProvider` (`.zip`, `.tar`, `.gz`, `.tgz`, `.7z`), `KeychainAndProfilesStore` (macOS Keychain), `NetworkVFSProvider` (SFTP/FTP/SMB) + `VFSArchivesNetworkTests`

- [x] `EPIC-007` — Сравнение файлов, синхронизация каталогов и контрольные суммы
- [x] `TASK-014` — UI сравнения файлов (`CompareFilesSheetView`), синхронизации каталогов (`SyncDirsSheetView`) и контрольных сумм (`ChecksumSheetView`)

- [x] `TASK-013` — `FileCompareEngine` (Myers/LCS diff), `DirectorySyncEngine` (`->`, `<-`, `=`, `!=`) и `ChecksumEngine` (`SHA256`, `MD5`, `CRC32` `.sfv`) + `CompareSyncChecksumTests`

- [x] `EPIC-006` — Групповое переименование (`Cmd+M` - Multi-Rename Tool)
- [x] `TASK-012` — UI `MultiRenameSheetView` (`Cmd+M`) с таблицей предпросмотра в реальном времени и кнопкой отката

- [x] `TASK-011` — `MultiRenameEngine`: плейсхолдеры (`[N]`, `[N1-5]`, `[E]`, `[C]`, `[YMD]`, `[hms]`), RegEx-замена, регистр, коллизии, двухфазное переименование с `Undo` + `MultiRenameTests`

- [x] `EPIC-005` — Встроенный просмотрщик Lister (`F3`) и Quick Look
- [x] `TASK-010` — Окно `Lister` (`F3`), режим `Quick View` (`Cmd+Q`) в соседней панели, медиа (`AVKit`, `PDFKit`, зум изображений) и нативный `QLPreviewPanel` (`Cmd+Y` / `Shift+Space`)

- [x] `TASK-009` — `ViewerEngine`: `mmap`-ридер гигабайтных файлов (UTF-8 / CP1251 / ASCII), Hex-дамп, подсветка синтаксиса (JSON, YAML, Swift, Python, XML, Markdown) + `ViewerEngineTests`

- [x] `EPIC-004` — Поиск файлов (`Alt+F7` / `Cmd+F`) и Быстрый фильтр (`Quick Search`)
- [x] `TASK-008` — Быстрый фильтр `QuickFilterBarView` (`Cmd+S` / ввод на лету) и окно поиска `Alt+F7` с кнопкой «Файлы на панель» (`Feed to listbox`)

- [x] `TASK-007` — `FileSearchEngine`: потоковый поиск по маске, RegEx, содержимому UTF-8/Windows-1251, размеру и дате + `FileSearchTests`

- [x] `EPIC-003` — Менеджер фоновых файловых операций (F5, F6, F7, F8)
- [x] `TASK-006` — UI операций (`F5`-`F8`, окно конфликтов, фоновая панель очереди), инлайн-переименование `Shift+F6` и нативный macOS Drag-and-Drop

- [x] `TASK-005` — `CoreOperations`: очередь операций с прогрессом (МБ/с, ETA), копирование `F5` с масками/симлинками/`xattr`, перемещение `F6`, вложенные папки `F7`, удаление `F8`/`Shift+F8`, 6 режимов конфликтов и `CoreOperationsTests`

- [x] `EPIC-002` — Файловый движок, навигация, вкладки и клавиатурное управление
- [x] `TASK-004` — `NSTableView` 100k+ строк, кэш иконок, `Locked Tabs` и сессии вкладок, `Breadcrumbs` + `Cmd+L`, клавиатура TC (`Tab`, `Insert`, `Space`, `Num +/-/*`, `Cmd+E`), встроенный PTY-терминал (`Ctrl+O`) и `PaneNavigationTests`

- [x] `TASK-003` — `CoreFileSystem`: чтение директорий (`FileManager` + `lstat`), `VolumeInfoReader`, подсчет размера папок, `DispatchSource` watcher, `xattr`, маски и `CoreFileSystemTests`

- [x] `EPIC-001` — Каркас проекта, UI-система, прозрачность и масштабирование
- [x] `TASK-001` — Инициализация `Package.swift` (9 таргетов), `CoreModels` (`FileItem`, `InterfaceScale`, `ColorRule`, `VFSProvider`) и тесты `CoreModelsTests`
- [x] `TASK-002` — Прозрачное окно `NSVisualEffectView`, тема Pearcleaner, переключатель 4 пресетов масштаба, `scripts/build_app.sh`, `scripts/package_dmg.sh`, `README.md`, `LICENSE`, `ci.yml`

---

## Definition of Done (для каждой задачи)
1. Чистая компиляция `swift build` без ошибок и без предупреждений Swift 6.
2. Покрытие бизнес-логики тестами на `Swift Testing` (`import Testing`) и прохождение `swift test` (`0` failures, `0` skipped).
3. Static Pre-Gate (`tester`): отсутствие `TODO`, `FIXME`, заглушек, `import XCTest`, `>/dev/null`.
4. Кросс-модельное ревью (`surgical-reviewer`): `VERDICT: PASS` (нет блокировок `@MainActor`, утечек FD/`mmap`, соблюдены дизайн-система Pearcleaner и лимит 300 строк).
5. Финальная проверка проекта: `./scripts/build_app.sh`, `codesign --verify --deep --strict dist/MacCommander.app`, `./scripts/package_dmg.sh`.
