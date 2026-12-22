import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Toolbar Configuration & Customization Tests")
struct ToolbarConfigurationTests {

    private func makeDefaults(_ label: String) -> (UserDefaults, String) {
        let suite = "MC-ToolbarConfig-\(label)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test("Набор по умолчанию при чистых UserDefaults включает 12 кнопок без autoFolderSizes")
    @MainActor
    func defaultsOnFreshStorage() {
        let (defaults, suite) = makeDefaults("Defaults")
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.test")
        #expect(store.enabledItems == ToolbarItemID.defaultEnabledItems)
        #expect(store.orderedItems == ToolbarItemID.allCases)
        #expect(!store.isEnabled(.autoFolderSizes))
        #expect(store.isEnabled(.diskAnalyzer))
        #expect(store.isEnabled(.settings))
        #expect(store.enabledItems.count == 12)
        #expect(ToolbarItemID.allCases.count == 13)
    }

    @Test("Сериализация видимости кнопок (включая скрытие settings и пустой список)")
    @MainActor
    func toggleAndEmptyPersistence() {
        let (defaults, suite) = makeDefaults("Persist")
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.test")
        store.setEnabled(.settings, false)
        store.setEnabled(.autoFolderSizes, true)
        store.setEnabled(.multiRename, false)

        let reloaded = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.test")
        #expect(!reloaded.isEnabled(.settings))
        #expect(reloaded.isEnabled(.autoFolderSizes))
        #expect(!reloaded.isEnabled(.multiRename))

        reloaded.setEnabledItems([])
        let reloadedEmpty = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.test")
        #expect(reloadedEmpty.enabledItems.isEmpty)
        #expect(reloadedEmpty.orderedItems.count == ToolbarItemID.allCases.count)
    }

    @Test("Сохранение пользовательского порядка, позиции скрытой кнопки и сброс по умолчанию")
    @MainActor
    func reorderAndResetToDefaults() {
        let (defaults, suite) = makeDefaults("Reorder")
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.test")
        store.moveItem(id: .terminal, toIndex: 0)
        #expect(store.orderedItems.first == .terminal)
        #expect(store.enabledItems.first == .terminal)

        store.moveItems(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(store.orderedItems[2] == .terminal)

        // Скрытие и повторное включение сохраняют позицию кнопки
        store.setEnabled(.terminal, false)
        #expect(!store.enabledItems.contains(.terminal))
        #expect(store.orderedItems[2] == .terminal)
        store.setEnabled(.terminal, true)
        #expect(store.enabledItems.firstIndex(of: .terminal) == 2)

        let reloaded = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.test")
        #expect(reloaded.orderedItems[2] == .terminal)
        #expect(reloaded.enabledItems.firstIndex(of: .terminal) == 2)

        reloaded.resetToDefaults()
        #expect(reloaded.orderedItems == ToolbarItemID.allCases)
        #expect(reloaded.enabledItems == ToolbarItemID.defaultEnabledItems)
    }

    @Test("Устойчивость к неизвестным ID, дубликатам, повреждённому JSON и новым дефолтным кнопкам")
    @MainActor
    func resilienceToUnknownAndFutureIDs() {
        let (defaults, suite) = makeDefaults("Resilience")
        defer { defaults.removePersistentDomain(forName: suite) }

        // JSON-объект с неизвестными ID, дубликатами и старым knownItemIDs (без search и settings)
        let jsonObject = """
        {
          "enabledItemIDs": ["futureButton", "terminal", "terminal", "network", "legacyGhost"],
          "orderedItemIDs": ["unknownTop", "terminal", "network", "compareFiles"],
          "knownItemIDs": ["showHidden", "syncPanels", "folderSizes", "autoFolderSizes", "multiRename", "compareFiles", "syncDirs", "checksums", "network", "terminal"]
        }
        """
        defaults.set(Data(jsonObject.utf8), forKey: "toolbar.obj")
        let objStore = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.obj")
        #expect(objStore.enabledItems.first == .terminal)
        #expect(objStore.enabledItems.contains(.network))
        #expect(objStore.enabledItems.contains(.search))
        #expect(objStore.enabledItems.contains(.settings))
        #expect(objStore.enabledItems.filter { $0 == .terminal }.count == 1)
        #expect(objStore.orderedItems.count == ToolbarItemID.allCases.count)

        // Простой JSON-массив строк
        let jsonArray = """
        ["ghost_item", "search", "checksums", "search"]
        """
        defaults.set(Data(jsonArray.utf8), forKey: "toolbar.arr")
        let arrStore = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.arr")
        #expect(arrStore.enabledItems == [.search, .checksums])
        #expect(arrStore.orderedItems.count == ToolbarItemID.allCases.count)

        // Повреждённый JSON
        defaults.set(Data("{invalid-json".utf8), forKey: "toolbar.bad")
        let badStore = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.bad")
        #expect(badStore.enabledItems == ToolbarItemID.defaultEnabledItems)
        #expect(badStore.orderedItems == ToolbarItemID.allCases)
    }

    @Test("TopToolbarView корректно верстается при 0, 3, 11 и 12 кнопках на всех 4 пресетах масштаба")
    @MainActor
    func toolbarLayoutAcrossScalesAndCounts() {
        let (defaults, suite) = makeDefaults("Layout")
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = WorkspaceViewModel(
            defaults: defaults,
            sessionKey: "toolbar.layout.session",
            loadInitialData: false,
            restoreTabsOnLaunch: false
        )
        workspace.refreshVolumes()

        let store = ToolbarConfigurationStore(defaults: defaults, storageKey: "toolbar.layout.cfg")
        let configurations: [[ToolbarItemID]] = [
            [],
            [.showHidden, .search, .terminal],
            ToolbarItemID.defaultEnabledItems,
            ToolbarItemID.allCases
        ]

        for scale in InterfaceScale.allCases {
            var currentScale = scale
            let binding = Binding<InterfaceScale>(get: { currentScale }, set: { currentScale = $0 })
            for items in configurations {
                store.setEnabledItems(items)
                for showLabels in [true, false] {
                    let width: CGFloat = 1050
                    let toolbar = TopToolbarView(
                        workspace: workspace,
                        interfaceScale: binding,
                        showToolbarButtonLabels: showLabels,
                        toolbarConfig: store
                    )
                    .frame(width: width)
                    let hosting = NSHostingView(rootView: toolbar)
                    hosting.frame = NSRect(x: 0, y: 0, width: width, height: 80)
                    hosting.layoutSubtreeIfNeeded()
                    let fitting = hosting.fittingSize
                    #expect(fitting.width <= width)
                    #expect(fitting.height > 0)
                }
            }
        }
    }

    @Test("WorkspaceViewModel.toggleAutoFolderSizes синхронизирует обе панели и ToolbarAdaptiveLayoutPlanner учитывает 0 кнопок")
    @MainActor
    func autoFolderSizesToggleAndZeroWidthPlanner() {
        let (defaults, suite) = makeDefaults("AutoSizes")
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = WorkspaceViewModel(
            defaults: defaults,
            sessionKey: "toolbar.autosize.session",
            loadInitialData: false,
            restoreTabsOnLaunch: false
        )
        #expect(!workspace.autoCalculateFolderSizes)
        #expect(!workspace.leftPane.autoCalculateFolderSizes)
        #expect(!workspace.rightPane.autoCalculateFolderSizes)

        workspace.toggleAutoFolderSizes()
        #expect(workspace.autoCalculateFolderSizes)
        #expect(workspace.leftPane.autoCalculateFolderSizes)
        #expect(workspace.rightPane.autoCalculateFolderSizes)

        workspace.toggleAutoFolderSizes()
        #expect(!workspace.autoCalculateFolderSizes)
        #expect(!workspace.leftPane.autoCalculateFolderSizes)
        #expect(!workspace.rightPane.autoCalculateFolderSizes)

        #expect(ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(items: [], showLabel: true) == 0)
        #expect(ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(items: [], showLabel: false) == 0)
        #expect(ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(items: ToolbarItemID.allCases, showLabel: true)
            > ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(items: [.search], showLabel: true))
    }

    @Test("Системное меню Инструменты содержит все 13 действий тулбара и переводы RU/EN")
    func toolsCommandMenuCoversAllToolbarActions() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let commandsURL = root.appendingPathComponent("Sources/MacComanderApp/MacComanderCommands.swift")
        let source = try String(contentsOf: commandsURL, encoding: .utf8)

        #expect(source.contains(#"CommandMenu(L10n.t("menu.tools""#))
        let requiredCalls = [
            "toggleHiddenFiles()",
            "equalizePanels()",
            "calculateSizesForAllDirectories()",
            "toggleAutoFolderSizes()",
            "openOrToggleDiskAnalyzer(",
            "openMultiRename(",
            "openCompareFilesOnly(",
            "openSyncDirs(",
            "openChecksums(",
            "openSearch()",
            "openRemoteConnections()",
            "toggleTerminal(",
            "SettingsWindowPersistence.windowID"
        ]
        for call in requiredCalls {
            #expect(source.contains(call), "Отсутствует вызов \(call) в MacComanderCommands.swift")
        }

        let cmdCommaCount = source.components(separatedBy: #".keyboardShortcut(",", modifiers: .command)"#).count - 1
        #expect(cmdCommaCount == 1)

        let manager = LocalizationManager.shared
        let ruKeys = manager.allKeys(for: "ru")
        let enKeys = manager.allKeys(for: "en")
        for key in ["menu.tools", "menu.tools.folder_sizes", "menu.tools.auto_folder_sizes", "menu.tools.disk_analyzer", "menu.tools.customize_toolbar"] {
            #expect(ruKeys.contains(key))
            #expect(enKeys.contains(key))
        }
    }
}
