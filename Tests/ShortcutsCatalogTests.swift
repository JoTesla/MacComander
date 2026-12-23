import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Shortcuts Catalog Tests", .serialized)
struct ShortcutsCatalogTests {
    @Test("Все 28 настраиваемых команд уникальны, без конфликтов и без Cmd+,")
    @MainActor
    func customizableCatalogCompletenessAndNoConflicts() throws {
        let suiteName = "MC-ShortcutsCatalog-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettingsStore(defaults: defaults, storageKey: "test.shortcuts.catalog")

        #expect(ShortcutAction.allCases.count == 28)
        #expect(ShortcutAction.actions(in: .tabs).count == 3)
        #expect(ShortcutAction.actions(in: .navigation).count == 4)
        #expect(ShortcutAction.toggleFullScreen.category == .panels)
        #expect(ShortcutAction.toggleFullScreen.defaultShortcut == KeyShortcutSpec(key: "f", command: true, control: true))
        #expect(ShortcutAction.toggleFullScreen.allowsModifierlessSpecialKey == true)
        #expect(settings.shortcutConflicts().isEmpty)

        #expect(ShortcutAction.newTerminalTab.defaultShortcut == KeyShortcutSpec(key: "t", command: true, option: true))
        #expect(ShortcutAction.newTerminalTab.defaultShortcut.displayString == "⌥⌘T")
        #expect(ShortcutAction.toggleTerminal.defaultShortcut == KeyShortcutSpec(key: "o", command: false, control: true))
        #expect(ShortcutAction.toggleTerminal.defaultShortcut.displayString == "⌃O")

        // Cmd+, остается зарезервированным за системным окном настроек и не входит в каталог.
        let settingsShortcut = KeyShortcutSpec(key: ",", command: true)
        for action in ShortcutAction.allCases {
            #expect(action.defaultShortcut != settingsShortcut)
            #expect(action.defaultShortcut.displayString != "⌘,")
        }
    }

    @Test("Справочник встроенных клавиш покрывает ключевые сочетания, исключает Cmd+, и локализуется")
    func builtInCatalogCoverageAndLocalization() {
        let manager = LocalizationManager.shared
        let previousLang = manager.currentLanguageCode
        defer { manager.setLanguage(previousLang) }

        manager.setLanguage("ru")
        let ruGroups = BuiltInShortcutGroup.allGroups
        #expect(ruGroups.count == 4)

        let allShortcuts = ruGroups.flatMap { $0.items.map(\.shortcut) }
        let expected = ["F3", "F4", "F5", "F6", "⇧F6", "F7", "F8 / ⌘⌫", "⇧F8", "F9", "⇧F2",
                        "Tab", "⌃Tab", "⌃⇧Tab", "⌘A", "Space / Insert", "Num +", "Num -", "Num *"]
        for key in expected {
            #expect(allShortcuts.contains(key))
        }
        #expect(!allShortcuts.contains("⌘,"))
        #expect(!allShortcuts.contains("Cmd+,"))

        let ruOperationsTitle = ruGroups[0].title
        manager.setLanguage("en")
        let enOperationsTitle = BuiltInShortcutGroup.allGroups[0].title
        #expect(ruOperationsTitle != enOperationsTitle)
        #expect(ruOperationsTitle == "Операции с файлами")
        #expect(enOperationsTitle == "File Operations")
    }

    @Test("Переназначение Cmd+Option+T сохраняется и восстанавливается из UserDefaults")
    @MainActor
    func persistCustomNewTerminalTabShortcut() throws {
        let suiteName = "MC-ShortcutsPersist-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let key = "test.shortcuts.persist"
        let store = AppSettingsStore(defaults: defaults, storageKey: key)
        let custom = KeyShortcutSpec(key: "j", command: true, shift: true)
        store.setShortcut(custom, for: .newTerminalTab)

        let reloaded = AppSettingsStore(defaults: defaults, storageKey: key)
        #expect(reloaded.shortcut(for: .newTerminalTab) == custom)
        #expect(reloaded.shortcut(for: .toggleTerminal) == KeyShortcutSpec(key: "o", command: false, control: true))

        reloaded.resetShortcuts()
        #expect(reloaded.shortcut(for: .newTerminalTab) == KeyShortcutSpec(key: "t", command: true, option: true))
    }
}
