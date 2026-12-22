# MacComander

[Русский](README.md) | **English**

Native dual-pane file manager for macOS combining the translucent **Pearcleaner** aesthetic with **Total Commander** workflows.

We save bytes of data, so we dropped the extra `m`.

![MacComander — saving bytes](docs/screenshots/why-one-m.jpg)

![MacComander Main Window](docs/screenshots/maccomander-main.jpg)

| Dark Theme | Light Theme |
| --- | --- |
| ![MacComander Dark Theme](docs/screenshots/maccomander-dark.jpg) | ![MacComander Light Theme](docs/screenshots/maccomander-light.jpg) |

| Updated Interface & Docked Disk Analyzer | Disk Space Analyzer (Standalone Window) |
| --- | --- |
| ![MacComander Updated Interface with Docked Disk Analyzer](docs/screenshots/maccomander-new-ui.jpg) | ![MacComander Disk Space Analyzer](docs/screenshots/maccomander-disk-analyzer.jpg) |

## Features

- **Dual floating panes (`HSplitView` + `NSVisualEffectView`)** — native translucency/vibrancy, macOS Light & Dark theme support, and three per-tab view modes: Table (100,000+ rows), Brief list, and Icons.
- **Adaptive toolbar & 4 scale presets (`S / M / L / XL`)** — Compact, Standard, Large, Extra Large (`Cmd +`, `Cmd -`, `Cmd 0`), progressive volume button collapsing into icons/dropdown menu, and fast tooltips.
- **Tabs & navigation** — regular and locked tabs, breadcrumbs + `Cmd+L`, navigation history (`Alt+Down`), and persistent tab session restore.
- **Settings window (`Cmd+,`)** — tab close button visibility (`x`), middle-click tab closing, right-click behavior (context menu / file selection), toolbar button labels toggle, and customizable keyboard shortcuts (`Cmd+T`, `Cmd+W`, `Cmd+D`).
- **Color themes & online catalogs** — built-in presets (`MacComander Adaptive`, `MacComander Dark Graphite`, `Solarized Dark`, `One Dark Pro`), **VS Code** (`.json`/`.jsonc`), **JetBrains / IntelliJ IDEA** (`.theme.json`, `.icls`/`.xml`), and **iTerm2-Color-Schemes** import, plus built-in GitHub `iTerm2-Color-Schemes` and Open VSX `.vsix` catalogs.
- **Background file operations (`F5`–`F8`)** — queued tasks with speed & ETA tracking, 6 conflict resolution modes, inline rename (`Shift+F6`), and Drag-and-Drop.
- **Search & quick filter** — instant Quick Filter (`Cmd+S`) and advanced search (`Alt+F7`) by wildcard, RegEx, content (`UTF-8`/`Windows-1251`), size, and date with "Feed to listbox".
- **Lister viewer (`F3`) & Quick Look (`Cmd+Y`)** — `mmap`-backed gigabyte file viewing with minimal RAM footprint, `UTF-8`/`CP1251`/`ASCII` switching, Hex dump, theme-aware syntax highlighting, media preview (`AVKit`, `PDFKit`), and Quick View (`Cmd+Q`).
- **Built-in tools** — Multi-Rename (`Cmd+M`) with `Undo`, line-by-line file diff, directory synchronization, checksum calculation & verification (`SHA256`, `MD5`, `CRC32`), VFS for archives (`.zip`, `.tar`, `.gz`, `.tgz`, `.7z`), and quick SFTP/FTP/SMB connect (`Cmd+K`) with Bonjour discovery and Keychain credentials.
- **Embedded PTY terminal (`Ctrl+O` / `F9`)** — VT100/ANSI parser (CSI/SGR, OSC, `TIOCSWINSZ`, UTF-8 buffering) with automatic working directory (`cd`) sync to the active pane.
- **Disk Space Analyzer (Sunburst)** — progressive live scanning, cached folder sizes, docked bottom panel with tabs (terminals + analyzer) or standalone window, external volume filter, and Trash cleanup.
- **Customizable toolbar, languages & themes** — show/hide and reorder toolbar actions, dedicated Tools menu bar item, external `.lang` localization (EN/RU), system appearance theme switching, and startup theme rotation.
- **Modular SPM architecture (Swift 6 Strict Concurrency)** — 9 isolated targets without `.xcodeproj` or `xcodebuild`.

## Tech Stack

- macOS 15.0+ (Apple Silicon / Intel)
- Swift 6 (`swift-tools-version: 6.0`, strict concurrency)
- SwiftUI, AppKit, QuickLookUI, AVKit, PDFKit, CryptoKit, Compression, AppleArchive, Network, Security
- Swift Testing (`import Testing`)

## Build & Run

```bash
# Build
swift build

# Run tests (CommandLineTools without XCTest)
swift test --build-system native --enable-swift-testing --disable-xctest \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xswiftc -load-resolved-plugin -Xswiftc "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib##TestingMacros"

# Build dist/MacComander.app with icon and ad-hoc signature
./scripts/build_app.sh

# Package dist/MacComander.dmg
./scripts/package_dmg.sh
```

### Automated DMG Release

Building and publishing `.dmg` to GitHub Releases is configured in `.github/workflows/ci.yml` on release tags (`v*`, `release-*`) or manual `workflow_dispatch`:

```bash
git tag -a v1.0.1 -m "Release MacComander v1.0.1"
git push origin v1.0.1
```

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Tab` | Switch active pane |
| `Cmd + ,` | Settings (Tabs, Hotkeys, Themes) |
| `Cmd + T` | New tab (customizable) |
| `Shift + ↑/↓` / `Right Click` | Range selection / select files or context menu (configurable) |
| `Cmd + 1` / `Cmd + 2` | Left / Right pane |
| `Cmd + +` / `Cmd + -` / `Cmd + 0` | Zoom In / Zoom Out / Reset scale |
| `Cmd + M` / `Alt + F7` / `Cmd + K` | Multi-Rename / Search / SFTP-FTP-SMB Connections |
| `F3` / `Cmd + Q` / `Cmd + Y` | Lister Viewer / Quick View / Quick Look |
| `F4` / `Shift + F6` | Edit / Inline rename |
| `F5` / `F6` / `F7` / `F8` | Copy / Move / New Folder / Delete |
| `Ctrl + O` / `F9` | Embedded terminal |

## License

MIT License — see [LICENSE](LICENSE).

> **Disclaimer:** MacComander is an independent open-source project inspired by Pearcleaner and Total Commander. All product names, logos, and brands are property of their respective owners and are used for reference purposes only.
