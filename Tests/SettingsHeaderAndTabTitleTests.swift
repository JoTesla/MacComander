import AppKit
import CoreModels
import CoreNetwork
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Settings Header and Tab Title Tests")
struct SettingsHeaderAndTabTitleTests {
    @Test("ExternalThemeImporter: Quiet Light без type определяется светлой и не красит elevated в statusBar.background")
    func quietLightImportsAsLightWithoutPurpleElevatedSurface() throws {
        let json = """
        {
          "name": "Quiet Light",
          "colors": {
            "editor.background": "#F5F5F5",
            "sideBar.background": "#F3F3F3",
            "editor.foreground": "#333333",
            "statusBar.background": "#705697",
            "button.background": "#705697"
          }
        }
        """
        let byLuminance = try ExternalThemeImporter.importTheme(from: Data(json.utf8), fileExtension: "json")
        #expect(!byLuminance.isDark)
        #expect(byLuminance.elevatedBackground.hexString == "#F3F3F3")
        #expect(byLuminance.windowBackground.hexString == "#F3F3F3")
        #expect(byLuminance.primaryText.hexString == "#333333")

        let byHint = try ExternalThemeImporter.importTheme(
            from: Data(json.utf8),
            fallbackName: "Quiet Light",
            fileExtension: "json",
            uiThemeHint: "vs"
        )
        #expect(!byHint.isDark)
        #expect(byHint.elevatedBackground.hexString == "#F3F3F3")
    }

    @Test("ExternalThemeImporter: JetBrains тема без dark определяется по яркости фона")
    func jetBrainsLightWithoutDarkFlagUsesLuminance() throws {
        let json = """
        {
          "name": "IntelliJ Light Sample",
          "ui": {
            "*": {
              "background": "#FFFFFF",
              "foreground": "#111111"
            }
          }
        }
        """
        let theme = try ExternalThemeImporter.importTheme(from: Data(json.utf8), fileExtension: "theme.json")
        #expect(!theme.isDark)
        #expect(theme.windowBackground.hexString == "#FFFFFF")
    }

    @Test("AppSettingsStore: настройка showPathInTabTitle сохраняется и мигрирует со значением по умолчанию true")
    @MainActor
    func appSettingsStorePersistsShowPathInTabTitle() throws {
        let suiteName = "MC-TabPath-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(store.showPathInTabTitle)

        store.showPathInTabTitle = false
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(!reloaded.showPathInTabTitle)

        // Миграция старого JSON без поля showPathInTabTitle -> true.
        let legacyJSON = """
        {
          "showTabCloseButtons": true,
          "closeTabOnMiddleClick": true,
          "restoreTabsOnLaunch": true,
          "showToolbarButtonLabels": true,
          "fastTooltipDelayMs": 250,
          "defaultPaneViewMode": "table",
          "iconsViewSize": 72,
          "briefColumnWidth": 190,
          "shortcuts": {},
          "activeThemeID": "builtin.maccomander-adaptive",
          "customThemes": []
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "legacy.settings")
        let migrated = AppSettingsStore(defaults: defaults, storageKey: "legacy.settings")
        #expect(migrated.showPathInTabTitle)
    }

    @Test("TabAndTerminalTitleFormatter: локальные, удалённые, архивные пути и контекст терминала")
    func tabAndTerminalTitleFormatterFormatsLocalRemoteArchiveAndTerminal() {
        let home = "/Users/tester"
        let shortLocal = PaneTabState(currentURL: URL(fileURLWithPath: "/Users/tester/Projects"), title: "Projects")
        #expect(TabAndTerminalTitleFormatter.tabLabel(for: shortLocal, showPath: false, homeDirectory: home) == "Projects")
        #expect(TabAndTerminalTitleFormatter.tabLabel(for: shortLocal, showPath: true, homeDirectory: home) == "~/Projects")

        let deepLocal = PaneTabState(currentURL: URL(fileURLWithPath: "/Users/tester/Work/Repo/Sources/App"), title: "App")
        #expect(TabAndTerminalTitleFormatter.tabLabel(for: deepLocal, showPath: true, homeDirectory: home) == "~/…/Sources/App")
        #expect(TabAndTerminalTitleFormatter.tabTooltip(for: deepLocal) == "Локально: /Users/tester/Work/Repo/Sources/App")

        let profileID = UUID()
        var remoteTab = PaneTabState(currentURL: URL(fileURLWithPath: "/tmp"), title: "app")
        remoteTab.virtualLocation = .remote(profileID: profileID, path: "/var/www/app")
        let profileMap = [profileID: "Prod"]
        #expect(TabAndTerminalTitleFormatter.tabLabel(for: remoteTab, showPath: true, remoteProfileNames: profileMap) == "Prod: /var/www/app")
        #expect(TabAndTerminalTitleFormatter.tabLabel(for: remoteTab, showPath: true, remoteProfileNames: [:]) == "Сервер: /var/www/app")
        #expect(TabAndTerminalTitleFormatter.tabTooltip(for: remoteTab, remoteProfileNames: profileMap) == "Сервер (Prod): /var/www/app")

        var archiveTab = PaneTabState(currentURL: URL(fileURLWithPath: "/Users/tester"), title: "sub")
        archiveTab.virtualLocation = .archive(archiveURL: URL(fileURLWithPath: "/Users/tester/release.zip"), innerPath: "dir/sub")
        #expect(TabAndTerminalTitleFormatter.tabLabel(for: archiveTab, showPath: true) == "release.zip:/dir/sub")

        let syncURL = URL(fileURLWithPath: "/Users/tester/Projects")
        #expect(TabAndTerminalTitleFormatter.terminalHeaderSubtitle(for: syncURL, isRemotePanelActive: false, homeDirectory: home) == "Локально · ~/Projects")
        #expect(TabAndTerminalTitleFormatter.terminalHeaderSubtitle(for: syncURL, isRemotePanelActive: true, homeDirectory: home) == "Локальный Mac · ~/Projects (активная панель на сервере)")
    }

    @Test("AppSettingsStore: настройка hideDSStoreFiles сохраняется и мигрирует со значением по умолчанию true")
    @MainActor
    func appSettingsStorePersistsHideDSStoreFiles() throws {
        let suiteName = "MC-DSStore-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(store.hideDSStoreFiles)

        store.hideDSStoreFiles = false
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(!reloaded.hideDSStoreFiles)

        let legacyJSON = """
        {
          "showTabCloseButtons": true,
          "closeTabOnMiddleClick": true,
          "restoreTabsOnLaunch": true,
          "showToolbarButtonLabels": true,
          "fastTooltipDelayMs": 250,
          "defaultPaneViewMode": "table",
          "iconsViewSize": 72,
          "briefColumnWidth": 190,
          "shortcuts": {},
          "activeThemeID": "builtin.maccomander-adaptive",
          "customThemes": []
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "legacy.settings")
        let migrated = AppSettingsStore(defaults: defaults, storageKey: "legacy.settings")
        #expect(migrated.hideDSStoreFiles)
    }

    @Test("FilePaneViewModel: скрывает .DS_Store при включённом отображении скрытых файлов и показывает при отключении")
    @MainActor
    func filePaneFiltersDSStoreWhenHiddenFilesShown() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mc-dsstore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("hi".utf8).write(to: dir.appendingPathComponent("README.md"))
        try Data("*.log".utf8).write(to: dir.appendingPathComponent(".gitignore"))
        try Data([1, 2, 3]).write(to: dir.appendingPathComponent(".DS_Store"))

        let pane = FilePaneViewModel(initialURL: dir, showHiddenFiles: true)
        #expect(pane.hideDSStoreFiles)

        pane.reload()
        for _ in 0..<40 {
            if !pane.isLoading && pane.items.contains(where: { $0.name == "README.md" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let hiddenNames = pane.visibleItems.map(\.name)
        #expect(hiddenNames.contains("README.md"))
        #expect(hiddenNames.contains(".gitignore"))
        #expect(!hiddenNames.contains(".DS_Store"))
        #expect(!pane.items.contains(where: { $0.name == ".DS_Store" }))

        pane.hideDSStoreFiles = false
        pane.reload()
        for _ in 0..<40 {
            if !pane.isLoading && pane.items.contains(where: { $0.name == ".DS_Store" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(pane.visibleItems.contains(where: { $0.name == ".DS_Store" }))
    }

    @Test("SettingsWindowBridge.BridgeView.hitTest не перехватывает клики, а placement учитывает visibleFrame")
    @MainActor
    func settingsBridgeHitTestAndActiveScreenPlacement() throws {
        let suite = "SettingsHeaderClick-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let persistence = SettingsWindowPersistence(defaults: defaults, storageKey: "test.bridge.size")
        let bridgeView = SettingsWindowBridge.BridgeView(persistence: persistence)
        bridgeView.frame = NSRect(x: 0, y: 0, width: 720, height: 540)
        #expect(bridgeView.hitTest(NSPoint(x: 100, y: 20)) == nil)

        let fallback = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let placement = SettingsWindowPersistence.initialSwiftUIPlacementForActiveScreen(
            defaults: defaults,
            storageKey: "test.bridge.size",
            fallbackDisplayBounds: fallback
        )
        #expect(placement.width >= SettingsWindowPersistence.minSize.width)
        #expect(placement.height >= SettingsWindowPersistence.minSize.height)
    }
}
