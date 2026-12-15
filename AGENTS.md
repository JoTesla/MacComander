# AGENTS.md — MacComander

## Общая информация
- **Проект:** MacComander — нативный двухпанельный файловый менеджер для macOS (стиль Pearcleaner + функционал Total Commander).
- **Контур Mem0 (`{company}`):** `maccomander` (`maccomander_codebase`, `maccomander_tests`, `maccomander_eval`, `maccomander_agent`).
- **Целевая платформа и стек:**
  - `macOS 15.0+` (Apple Silicon / Intel), Swift `6.4+`, `swift-tools-version: 6.0`.
  - **Только Swift Package Manager (`Package.swift`)**. Категорически запрещено создавать `.xcodeproj`, `.xcworkspace` и вызывать `xcodebuild`.
  - Чистые системные фреймворки: `SwiftUI`, `AppKit`, `UniformTypeIdentifiers`, `QuickLookUI`, `Quartz`, `PDFKit`, `AVKit`, `AVFoundation`, `CryptoKit`, `Compression`, `AppleArchive`, `Network`, `Security`, `Synchronization`, `os`.

## Модульная архитектура SPM (9 таргетов)
1. `CoreModels` — `FileItem`, `FilePermissions`, `SortDescriptor`, `InterfaceScale`, `ColorRule`, `VFSProvider` и протоколы (без внешних зависимостей).
2. `CoreFileSystem` — локальное чтение ФС (`FileManager` + POSIX `Darwin.lstat`), мониторинг (`DispatchSource`), асинхронный подсчет размеров папок, `xattr`, маски.
3. `CoreOperations` — очередь фоновых операций (копирование/перемещение/удаление/разрешение конфликтов), поиск файлов (`FileSearchEngine`), `MultiRenameEngine`, `FileCompareEngine`, `DirectorySyncEngine`, `ChecksumEngine`.
4. `CoreArchives` — VFS для архивов `.zip`, `.tar`, `.gz`, `.tgz`, `.7z`.
5. `CoreNetwork` — VFS для SFTP/FTP/SMB и хранение кредов в macOS Keychain.
6. `ViewerEngine` — движок Lister: `mmap` чтение гигабайтных файлов, декодирование `UTF-8`/`CP1251`/`ASCII`, Hex-дамп, подсветка синтаксиса.
7. `MacComanderUI` — UI в стиле Pearcleaner (`NSVisualEffectView`, `HSplitView`, парящие карточки `cornerRadius: 12`), 4 пресета `InterfaceScale`, высокопроизводительный `NSTableView`, `QLPreviewPanel`, встроенный PTY-терминал, диалоги и листы операций.
8. `MacComanderApp` — точка входа `@main`, меню, глобальные хоткеи, управление прозрачным окном.
9. `Tests` — юнит-тесты исключительно на `Swift Testing` (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`).

## Строгие инженерные инварианты
1. **Swift 6 Strict Concurrency:** все модели и дескрипторы должны быть `Sendable`. Весь файловый, сетевой и архивный I/O — строго в фоне (`async/await`, `actor`, `AsyncThrowingStream`) с поддержкой `Task.checkCancellation()`. `@MainActor` применяется только для UI и ViewModel.
2. **Тестирование (CommandLineTools без Xcode):** `XCTest.framework` в окружении отсутствует. Использовать только `import Testing`. Никаких `import XCTest`. Проверка через `swift test` (при необходимости с `--enable-swift-testing --disable-xctest`).
3. **Инвариант 300 строк (`ast-index`):** файлы исходного кода проектировать компактными (80–260 строк, не более 300 строк).
4. **Запрет заглушек и мусора:** никаких `// TODO`, `// FIXME`, пустых методов, фиктивных `null`/`0` заглушек в продакшн-коде.
5. **Безопасность системных ресурсов:**
   - Дескрипторы `O_EVTONLY` в `DispatchSource` закрывать строго в `setCancelHandler`.
   - Для `mmap` проверять `size > 0` до вызова `mmap` (для пустых файлов `0` байт не вызывать `mmap`) и гарантировать `munmap` + `close(fd)` в `deinit`.
   - Для PTY в macOS использовать `posix_openpt` + `grantpt` + `unlockpt` + `ptsname` (без `forkpty`).
   - В `QLPreviewPanelDataSource` использовать `nonisolated` `NSObject`-координатор с `OSAllocatedUnfairLock`.
6. **Запрет `>/dev/null`:** никогда не использовать `>/dev/null` в shell-командах и скриптах (`build_app.sh`, `package_dmg.sh`); при необходимости перенаправлять в `tmp/<name>.log`.
7. **Дизайн-система Pearcleaner:**
   - 4 фиксированных пресета `InterfaceScale`: `compact` (`18/11/14`), `standard` (`22/13/16`), `large` (`28/15/20`), `extraLarge` (`34/17/24`) для `rowHeight`/`fontSize`/`iconSize`.
   - Прозрачность через `NSVisualEffectView` (`.underWindowBackground` / `.sidebar`), парящие карточки (`cornerRadius: 12`, `strokeBorder`), адаптация к Светлой и Темной теме macOS.
   - Цветовая дифференциация TC: папки, симлинки, архивы, видео/аудио, исполняемые, скрытые.

## Git и релиз
- Все команды `git`, сборки и выпуска релизов выполняет агент — пользователь не запускает их вручную.
- В этом проекте всегда фиксировать проверенные правки коммитом (`git commit` по стандарту без `Co-authored-by`, с префиксом кода задачи `MC-...`) и отправлять в удалённый репозиторий `origin` (`develop`, а при релизной сборке также `main`).
- **Релизы (GitHub Releases + DMG):** никогда не создавать релизный тег молча. По завершении крупной задачи спрашивать пользователя («Выпускаем релиз `vX.Y.Z`?»), либо сразу выпускать релиз по прямой команде.
- **Процедура выпуска релиза агентом:**
  1. Убедиться, что рабочее дерево чистое, `swift test`, `./scripts/build_app.sh` и `./scripts/package_dmg.sh` проходят без ошибок, а `develop` и `main` синхронизированы с `origin`.
  2. Вычислить следующую версию по `git tag --list 'v*' --sort=-v:refname | head -n 1` (первый релиз — `v1.0.0`).
  3. Создать аннотированный тег `git tag -a vX.Y.Z -m "Релиз MacComander vX.Y.Z: <краткое описание на русском>"` (без эмодзи и без `Co-authored-by`) и отправить `git push origin vX.Y.Z`.
  4. Сразу после этого напрямую опубликовать собранный `dist/MacComander.dmg` и `dist/SHA256SUMS.txt` в GitHub Releases через `gh release create vX.Y.Z ...` (при необходимости версионированной копии `MacComander-X.Y.Z.dmg` для релиза собирать её во временную папку `tmp/` и удалять после публикации) и проверить через `gh release view vX.Y.Z`, что файл `.dmg` появился на странице проекта (не полагаться на очередь GitHub Actions).
- **Правило папки `dist/` и локального DMG:**
  - После каждого вызова `./scripts/build_app.sh` обязательно сразу запускать `./scripts/package_dmg.sh`, чтобы локальный `dist/MacComander.dmg` всегда соответствовал актуальной сборке.
  - В папке `dist/` должны храниться ТОЛЬКО `MacComander.app`, `MacComander.dmg` и `SHA256SUMS.txt` (запрещено оставлять версионированные копии вроде `MacComander-X.Y.Z.dmg` в `dist/`).
- Сборка приложения: `./scripts/build_app.sh` -> валидация `codesign --verify --deep --strict dist/MacComander.app`.
- Сборка DMG: `./scripts/package_dmg.sh` -> `dist/MacComander.dmg` и `dist/SHA256SUMS.txt`.
