import AppKit
import CoreModels
import MacComanderUI
import SwiftUI

/// Команды главного меню MacComander.
struct MacComanderCommands: Commands {
    @ObservedObject var workspace: WorkspaceViewModel
    let tools: ToolsCoordinator
    @ObservedObject var settings: AppSettingsStore
    let interfaceScale: Binding<InterfaceScale>
    let openWindow: OpenWindowAction
    let dismissWindow: DismissWindowAction

    var body: some Commands {
        let _ = settings.localizationRevision
        CommandMenu(L10n.t("menu.tabs", "Вкладки")) {
            Button(L10n.t("menu.tabs.new", "Новая вкладка")) { workspace.activePane.addTab(viewMode: settings.defaultPaneViewMode) }
                .keyboardShortcut(settings.newTabShortcut.swiftUIKeyEquivalent, modifiers: settings.newTabShortcut.swiftUIModifiers)
            Button(L10n.t("menu.tabs.duplicate", "Дублировать вкладку")) {
                let pane = workspace.activePane
                pane.duplicateTab(at: pane.activeTabIndex)
            }
            .keyboardShortcut(settings.duplicateTabShortcut.swiftUIKeyEquivalent, modifiers: settings.duplicateTabShortcut.swiftUIModifiers)
            Button(L10n.t("menu.tabs.close", "Закрыть вкладку")) {
                let pane = workspace.activePane
                pane.closeTab(at: pane.activeTabIndex)
            }
            .keyboardShortcut(settings.closeTabShortcut.swiftUIKeyEquivalent, modifiers: settings.closeTabShortcut.swiftUIModifiers)
            Divider()
            Button(L10n.t("menu.tabs.next", "Следующая вкладка")) { workspace.activePane.selectNextTab() }
                .keyboardShortcut(.tab, modifiers: .control)
            Button(L10n.t("menu.tabs.previous", "Предыдущая вкладка")) { workspace.activePane.selectPreviousTab() }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
        }

        CommandMenu(L10n.t("menu.scale", "Масштаб")) {
            Button(L10n.t("menu.scale.zoom_in", "Увеличить")) { interfaceScale.wrappedValue = interfaceScale.wrappedValue.zoomIn() }
                .boundShortcut(settings.shortcut(for: .zoomIn))
            Button(L10n.t("menu.scale.zoom_out", "Уменьшить")) { interfaceScale.wrappedValue = interfaceScale.wrappedValue.zoomOut() }
                .boundShortcut(settings.shortcut(for: .zoomOut))
            Button(L10n.t("menu.scale.reset", "Стандартный")) { interfaceScale.wrappedValue = InterfaceScale.reset() }
                .boundShortcut(settings.shortcut(for: .zoomReset))
        }

        CommandMenu(L10n.t("menu.panels", "Панели")) {
            Button(L10n.t("menu.panels.activate_left", "Активировать левую панель")) { workspace.activatePanel(.left) }
                .boundShortcut(settings.shortcut(for: .activateLeftPanel))
            Button(L10n.t("menu.panels.activate_right", "Активировать правую панель")) { workspace.activatePanel(.right) }
                .boundShortcut(settings.shortcut(for: .activateRightPanel))
            Button(L10n.t("menu.panels.open_in_right", "Открыть курсор в правой панели")) { workspace.openCursorInOppositePanel(targetSide: .right) }
                .boundShortcut(settings.shortcut(for: .openCursorInRightPanel))
            Button(L10n.t("menu.panels.open_in_left", "Открыть курсор в левой панели")) { workspace.openCursorInOppositePanel(targetSide: .left) }
                .boundShortcut(settings.shortcut(for: .openCursorInLeftPanel))
            Divider()
            Menu(L10n.t("menu.panels.view_mode", "Вид вкладки")) {
                ForEach(PaneViewMode.allCases, id: \.self) { mode in
                    Button(mode.title) { workspace.activePane.setActiveTabViewMode(mode) }
                }
            }
            Button(L10n.t("menu.panels.quick_filter", "Быстрый фильтр")) { workspace.activePane.openQuickFilter() }
                .boundShortcut(settings.shortcut(for: .quickFilter))
            Divider()
            previewCommands
        }

        CommandMenu(L10n.t("menu.tools", "Инструменты")) {
            toolbarToolsCommands
        }

        CommandGroup(replacing: .appInfo) {
            Button(L10n.t("menu.app.about", "О программе MacComander")) {
                settings.pendingSettingsTabSelection = "about"
                openWindow(id: SettingsWindowPersistence.windowID)
            }
        }

        CommandGroup(replacing: .appSettings) {
            Button(L10n.t("menu.app.settings", "Настройки…")) {
                openWindow(id: SettingsWindowPersistence.windowID)
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandGroup(replacing: .appTermination) {
            Button(L10n.t("menu.app.quit", "Выход из MacComander")) { NSApp.terminate(nil) }
                .boundShortcut(settings.shortcut(for: .quitApp))
        }
    }

    @ViewBuilder
    private var previewCommands: some View {
        Button(L10n.t("menu.panels.lister", "Просмотр (Lister)")) {
            tools.openLister(for: currentCursorItem())
        }
        Button(L10n.t("menu.panels.edit", "Правка (F4)")) {
            if !tools.openInExternalEditor(item: currentCursorItem()) {
                workspace.postNotification(L10n.t("menu.notice.select_local_file_edit", "Выберите локальный файл для правки (F4)"))
            }
        }
        Button(L10n.t("menu.panels.quick_view", "Quick View")) {
            tools.toggleQuickView(activeSide: workspace.activePanel, targetItem: currentCursorItem())
        }
        .boundShortcut(settings.shortcut(for: .quickView))
        Button(L10n.t("menu.panels.quick_look", "QuickLook")) {
            let urls: [URL] = selectedOrCursorItems().compactMap {
                if case .local(let u) = $0.location, !$0.isParentEntry { return u }
                return nil
            }
            tools.openQuickLook(urls: urls)
        }
        .boundShortcut(settings.shortcut(for: .quickLook))
    }

    @ViewBuilder
    private var toolbarToolsCommands: some View {
        Button(L10n.t("menu.panels.toggle_hidden", "Показать/скрыть скрытые файлы")) { workspace.toggleHiddenFiles() }
            .boundShortcut(settings.shortcut(for: .toggleHiddenFiles))
        Button(L10n.t("menu.panels.equalize", "Синхронизировать путь")) { workspace.equalizePanels() }
            .boundShortcut(settings.shortcut(for: .equalizePanels))
        Divider()
        Button(L10n.t("menu.tools.folder_sizes", "Подсчитать размеры папок")) {
            workspace.activePane.calculateSizesForAllDirectories()
        }
        Toggle(
            L10n.t("menu.tools.auto_folder_sizes", "Автоподсчёт размеров папок"),
            isOn: Binding(
                get: { workspace.autoCalculateFolderSizes },
                set: { _ in workspace.toggleAutoFolderSizes() }
            )
        )
        Button(L10n.t("menu.tools.disk_analyzer", "Анализатор диска")) { openDiskAnalyzerFromMenu() }
        Divider()
        Button(L10n.t("menu.panels.multi_rename", "Групповое переименование…")) {
            tools.openMultiRename(items: selectedOrCursorItems())
        }
        .boundShortcut(settings.shortcut(for: .multiRename))
        Button(L10n.t("menu.panels.compare_dirs", "Сравнить каталоги")) {
            let summary = tools.compareDirectories(leftPane: workspace.leftPane, rightPane: workspace.rightPane)
            workspace.postNotification(summary.statusMessage)
        }
        Button(L10n.t("menu.panels.compare_files", "Сравнить файлы по содержимому…")) {
            if let message = tools.openCompareFilesOnly(
                activePane: workspace.activePane, leftPane: workspace.leftPane, rightPane: workspace.rightPane
            ) {
                workspace.postNotification(message)
            }
        }
        Button(L10n.t("menu.panels.sync_dirs", "Синхронизация каталогов…")) {
            tools.openSyncDirs(leftURL: workspace.leftPane.currentURL, rightURL: workspace.rightPane.currentURL)
        }
        Button(L10n.t("menu.panels.checksums", "Контрольные суммы…")) {
            tools.openChecksums(items: selectedOrCursorItems(), directory: workspace.activePane.currentURL)
        }
        Divider()
        Button(L10n.t("menu.panels.search", "Расширенный поиск…")) { workspace.openSearch() }
            .boundShortcut(settings.shortcut(for: .advancedSearch))
        Button(L10n.t("menu.panels.connect_server", "Подключиться к серверу…")) { tools.openRemoteConnections() }
            .boundShortcut(settings.shortcut(for: .connectServer))
        Button(L10n.t("menu.panels.terminal", "Встроенный терминал")) {
            tools.bottomPanel.toggleTerminal(syncURL: workspace.activePane.currentURL)
            workspace.showTerminal = tools.bottomPanel.isVisible
        }
        .boundShortcut(settings.shortcut(for: .toggleTerminal))
        Button(L10n.t("menu.panels.new_terminal", "Новая вкладка терминала")) {
            _ = tools.bottomPanel.openNewTerminalTab(syncURL: workspace.activePane.currentURL)
            workspace.showTerminal = tools.bottomPanel.isVisible
        }
        .boundShortcut(settings.shortcut(for: .newTerminalTab))
        Divider()
        Button(L10n.t("menu.tools.customize_toolbar", "Настроить кнопки тулбара…")) {
            settings.pendingSettingsTabSelection = "toolbar"
            openWindow(id: SettingsWindowPersistence.windowID)
        }
        Button(L10n.t("menu.app.settings", "Настройки…")) {
            openWindow(id: SettingsWindowPersistence.windowID)
        }
    }

    private func openDiskAnalyzerFromMenu() {
        if settings.diskAnalyzerDisplayMode == .bottomPanel {
            tools.diskAnalyzer.isSeparateWindowPresented = false
            dismissWindow(id: DiskAnalyzerViewModel.windowID)
            tools.bottomPanel.openOrToggleDiskAnalyzer(
                syncURL: workspace.activePane.currentURL,
                currentScanRoot: tools.diskAnalyzer.scanRootURL,
                hasLoadedContent: tools.diskAnalyzer.currentNode != nil || tools.diskAnalyzer.isScanning
            ) { url in
                tools.openDiskAnalyzer(rootURL: url)
            }
            workspace.showTerminal = tools.bottomPanel.isVisible
        } else {
            tools.bottomPanel.closeDiskAnalyzerTab()
            workspace.showTerminal = tools.bottomPanel.isVisible
            tools.openDiskAnalyzer(rootURL: workspace.activePane.currentURL)
            openWindow(id: DiskAnalyzerViewModel.windowID)
        }
    }

    private func currentCursorItem() -> FileItem? {
        let pane = workspace.activePane
        return pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }
    }

    private func selectedOrCursorItems() -> [FileItem] {
        let pane = workspace.activePane
        let selected = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
        return selected.isEmpty ? (currentCursorItem().map { [$0] } ?? []) : selected
    }
}

private extension View {
    func boundShortcut(_ spec: KeyShortcutSpec) -> some View {
        keyboardShortcut(spec.swiftUIKeyEquivalent, modifiers: spec.swiftUIModifiers)
    }
}
