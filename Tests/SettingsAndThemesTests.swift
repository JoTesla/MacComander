@testable import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

private struct MockThemeFetcher: ThemeNetworkFetching {
    let responses: [String: Data]
    func fetchData(from url: URL) async throws -> Data {
        if let data = responses[url.absoluteString] { return data }
        throw ThemeCatalogError.httpError(404)
    }
}

@Suite("Settings and Themes Tests")
struct SettingsAndThemesTests {
    @Test("Импорт VS Code JSONC с комментариями, URL-строками и висячими запятыми")
    func importVSCodeJSONC() throws {
        let raw = """
        {
          // Комментарий сверху
          "name": "Custom One",
          "type": "dark",
          /* Многострочный
             комментарий */
          "colors": {
            "editor.background": "#1E222A",
            "sideBar.background": "#181A1F",
            "editor.foreground": "#ABB2BF",
            "focusBorder": "#61AFEF",
            "terminal.background": "#16181D",
            "terminal.foreground": "#DCDFE4",
          },
          "tokenColors": [
            { "scope": ["comment"], "settings": { "foreground": "#5C6370" } },
            { "scope": "string", "settings": { "foreground": "#98C379" } },
            { "scope": "keyword", "settings": { "foreground": "#C678DD" } },
            { "scope": "constant.numeric", "settings": { "foreground": "#D19A66" } },
            { "scope": "entity.name.type", "settings": { "foreground": "#E5C07B" } },
          ],
          "homepage": "https://example.com/theme // not a comment",
        }
        """
        let theme = try ExternalThemeImporter.importTheme(from: Data(raw.utf8), fileExtension: "json")
        #expect(theme.name == "Custom One")
        #expect(theme.source == .vscode)
        #expect(theme.isDark)
        #expect(theme.cardBackground.hexString == "#1E222A")
        #expect(theme.windowBackground.hexString == "#181A1F")
        #expect(theme.accentColor.hexString == "#61AFEF")
        #expect(theme.syntax.comment.hexString == "#5C6370")
        #expect(theme.syntax.string.hexString == "#98C379")
        #expect(theme.syntax.keyword.hexString == "#C678DD")
        #expect(theme.syntax.number.hexString == "#D19A66")
        #expect(theme.syntax.type.hexString == "#E5C07B")
    }

    @Test("Импорт iTerm2-Color-Schemes workbench.colorCustomizations")
    func importITerm2Scheme() throws {
        let raw = """
        {
          "workbench.colorCustomizations": {
            "terminal.background": "#002B36",
            "terminal.foreground": "#839496",
            "terminal.ansiBlue": "#268BD2",
            "terminal.ansiGreen": "#859900",
            "terminal.ansiMagenta": "#D33682",
            "terminal.ansiYellow": "#B58900"
          }
        }
        """
        let theme = try ExternalThemeImporter.importTheme(from: Data(raw.utf8), fallbackName: "Solarized")
        #expect(theme.name == "Solarized")
        #expect(theme.source == .iterm2)
        #expect(theme.isDark)
        #expect(theme.terminal.background.hexString == "#002B36")
        #expect(theme.terminal.foreground.hexString == "#839496")
        #expect(theme.fileColors.directory.hexString == "#268BD2")
        #expect(theme.fileColors.executable.hexString == "#859900")
    }

    @Test("Импорт JetBrains .theme.json и IntelliJ .icls XML")
    func importJetBrainsAndXML() throws {
        let jb = """
        {
          "name": "Darcula Custom",
          "dark": true,
          "ui": { "*": { "background": "#2B2B2B", "foreground": "#A9B7C6", "selectionBackground": "#214283" } }
        }
        """
        let jbTheme = try ExternalThemeImporter.importTheme(from: Data(jb.utf8), fileExtension: "theme.json")
        #expect(jbTheme.name == "Darcula Custom")
        #expect(jbTheme.source == .jetbrains)
        #expect(jbTheme.cardBackground.hexString == "#2B2B2B")
        #expect(jbTheme.primaryText.hexString == "#A9B7C6")

        let xml = """
        <scheme name="IntelliJ Night" version="142">
          <colors>
            <option name="CONSOLE_BACKGROUND_KEY" value="1D1F21"/>
            <option name="LINE_NUMBERS_COLOR" value="C5C8C6"/>
          </colors>
          <attributes>
            <option name="DEFAULT_KEYWORD">
              <value><option name="FOREGROUND" value="CC7832"/></value>
            </option>
            <option name="DEFAULT_STRING">
              <value><option name="FOREGROUND" value="6A8759"/></value>
            </option>
          </attributes>
        </scheme>
        """
        let xmlTheme = try ExternalThemeImporter.importTheme(from: Data(xml.utf8), fileExtension: "icls")
        #expect(xmlTheme.name == "IntelliJ Night")
        #expect(xmlTheme.source == .xml)
        #expect(xmlTheme.syntax.keyword.hexString == "#CC7832")
        #expect(xmlTheme.syntax.string.hexString == "#6A8759")
    }

    @Test("Защита от некорректного формата темы")
    func invalidThemeThrowsError() {
        #expect(throws: ThemeImportError.self) {
            _ = try ExternalThemeImporter.importTheme(from: Data("not json".utf8), fileExtension: "json")
        }
        #expect(throws: ThemeImportError.self) {
            _ = try ExternalThemeImporter.importTheme(from: Data(#"{"hello":"world"}"#.utf8), fileExtension: "json")
        }
    }

    @Test("ThemeCatalogService: получение GitHub + Open VSX и установка JSON-темы")
    func catalogServiceMocked() async throws {
        let ghURL = "https://api.github.com/repos/mbadolato/iTerm2-Color-Schemes/contents/vscode"
        let ovsxURL = "https://open-vsx.org/api/-/search?category=Themes&size=25&sortBy=downloadCount&sortOrder=desc"
        let rawThemeURL = "https://raw.githubusercontent.com/mbadolato/iTerm2-Color-Schemes/master/vscode/Dracula.json"

        let ghList = #"[{"name":"Dracula.json","download_url":"\#(rawThemeURL)"}]"#
        let ovsxList = #"{"extensions":[{"name":"onedark","displayName":"One Dark","namespace":"zhuangtongfa","files":{"download":"https://example.com/onedark.vsix"}}]}"#
        let themeJSON = ##"{"workbench.colorCustomizations":{"terminal.background":"#282A36","terminal.foreground":"#F8F8F2"}}"##

        let fetcher = MockThemeFetcher(responses: [
            ghURL: Data(ghList.utf8),
            ovsxURL: Data(ovsxList.utf8),
            rawThemeURL: Data(themeJSON.utf8)
        ])
        let service = ThemeCatalogService(fetcher: fetcher)

        let ghItems = try await service.fetchITerm2Catalog()
        #expect(ghItems.count == 1)
        #expect(ghItems[0].name == "Dracula")

        let ovsxItems = try await service.fetchOpenVSXCatalog()
        #expect(ovsxItems.count == 1)
        #expect(ovsxItems[0].name == "One Dark")
        #expect(ovsxItems[0].isVSIX)

        let installed = try await service.install(item: ghItems[0])
        #expect(installed.name == "Dracula")
        #expect(installed.terminal.background.hexString == "#282A36")
    }

    @Test("AppSettingsStore: вкладки, хоткеи, конфликты и сброс")
    @MainActor
    func settingsStorePersistenceAndConflicts() {
        let suiteName = "mc.settings.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test-settings")
        store.showTabCloseButtons = false
        store.closeTabOnMiddleClick = false
        store.restoreTabsOnLaunch = false
        store.setShortcut(KeyShortcutSpec(key: "n", command: true, shift: true), for: .newTab)
        store.setShortcut(KeyShortcutSpec(key: "n", command: true, shift: true), for: .saveTabsSession)

        #expect(!store.shortcutConflicts().isEmpty)

        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test-settings")
        #expect(!reloaded.showTabCloseButtons)
        #expect(!reloaded.closeTabOnMiddleClick)
        #expect(!reloaded.restoreTabsOnLaunch)
        #expect(reloaded.newTabShortcut.displayString == "⇧⌘N")

        reloaded.resetShortcuts()
        #expect(reloaded.shortcutConflicts().isEmpty)
        #expect(reloaded.newTabShortcut == ShortcutAction.newTab.defaultShortcut)
    }

    @Test("WorkspaceViewModel.saveAllTabsSession сохраняет обе панели")
    @MainActor
    func saveAllTabsSession() {
        let suiteName = "mc.session.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let vm = WorkspaceViewModel(defaults: defaults, sessionKey: "sess", loadInitialData: false, restoreTabsOnLaunch: false)
        vm.leftPane.addTab(url: URL(fileURLWithPath: "/tmp"))
        vm.rightPane.addTab(url: URL(fileURLWithPath: "/usr"))
        vm.saveAllTabsSession()

        let loaded = WorkspaceSessionSnapshot.load(from: defaults, key: "sess")
        #expect(loaded != nil)
        #expect(loaded?.leftTabs.count == 2)
        #expect(loaded?.rightTabs.count == 2)
        #expect(vm.lastNotification == "Сессия вкладок сохранена")
    }

    @Test("AppSettingsStore: миграция старого JSON, подписи тулбара и задержка хинтов")
    @MainActor
    func toolbarLabelsTooltipSettingsAndMigration() {
        let suiteName = "mc.toolbar.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyJSON = """
        {"showTabCloseButtons":false,"closeTabOnMiddleClick":true,"restoreTabsOnLaunch":false,"shortcuts":{},"activeThemeID":"one-dark-pro","customThemes":[]}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "legacy-key")

        let migrated = AppSettingsStore(defaults: defaults, storageKey: "legacy-key")
        #expect(!migrated.showTabCloseButtons)
        #expect(!migrated.restoreTabsOnLaunch)
        #expect(migrated.activeThemeID == "one-dark-pro")
        #expect(migrated.showToolbarButtonLabels)
        #expect(migrated.fastTooltipDelayMs == 250)

        migrated.showToolbarButtonLabels = false
        migrated.fastTooltipDelayMs = 150
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "legacy-key")
        #expect(!reloaded.showToolbarButtonLabels)
        #expect(reloaded.fastTooltipDelayMs == 150)
    }

    @Test("FastTooltipPresenter.clampedOrigin: центрирование, кламп по краю и переворот вверх")
    @MainActor
    func fastTooltipClampedOrigin() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let tipSize = CGSize(width: 200, height: 26)

        let centerOrigin = FastTooltipPresenter.clampedOrigin(
            anchorFrame: CGRect(x: 500, y: 700, width: 40, height: 30),
            tooltipSize: tipSize,
            visibleScreen: screen
        )
        #expect(centerOrigin.x == 420)
        #expect(centerOrigin.y == 668)

        let rightEdgeOrigin = FastTooltipPresenter.clampedOrigin(
            anchorFrame: CGRect(x: 1150, y: 500, width: 40, height: 30),
            tooltipSize: tipSize,
            visibleScreen: screen
        )
        #expect(rightEdgeOrigin.x == 994)

        let bottomFlipOrigin = FastTooltipPresenter.clampedOrigin(
            anchorFrame: CGRect(x: 300, y: 8, width: 40, height: 24),
            tooltipSize: tipSize,
            visibleScreen: screen
        )
        #expect(bottomFlipOrigin.y == 38)
    }

    @Test("AppSettingsStore мигрирует настройки со старого ключа com.maccommander.settings.v1")
    @MainActor
    func legacyMacCommanderKeyMigration() {
        let suiteName = "MacComanderLegacyKey.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyJSON = """
        {
          "showTabCloseButtons": false,
          "restoreTabsOnLaunch": false,
          "activeThemeID": "solarized-dark",
          "showToolbarButtonLabels": false,
          "fastTooltipDelayMs": 120
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "com.maccommander.settings.v1")

        let store = AppSettingsStore(defaults: defaults, storageKey: AppSettingsStore.defaultStorageKey)
        #expect(!store.showTabCloseButtons)
        #expect(!store.restoreTabsOnLaunch)
        #expect(store.activeThemeID == "solarized-dark")
        #expect(!store.showToolbarButtonLabels)
        #expect(store.fastTooltipDelayMs == 120)
    }
}
