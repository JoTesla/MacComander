import AppKit
import CoreModels
import MacComanderUI
import SwiftUI

/// Команды главного меню MacComander.
struct MacComanderCommands: Commands {
    let workspace: WorkspaceViewModel
    let tools: ToolsCoordinator
    @ObservedObject var settings: AppSettingsStore
    let interfaceScale: Binding<InterfaceScale>
    let openWindow: OpenWindowAction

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
            Button(L10n.t("menu.panels.equalize", "Уравнять панели")) { workspace.equalizePanels() }
                .boundShortcut(settings.shortcut(for: .equalizePanels))
            Button(L10n.t("menu.panels.open_in_right", "Открыть курсор в правой панели")) { workspace.openCursorInOppositePanel(targetSide: .right) }
                .boundShortcut(settings.shortcut(for: .openCursorInRightPanel))
            Button(L10n.t("menu.panels.open_in_left", "Открыть курсор в левой панели")) { workspace.openCursorInOppositePanel(targetSide: .left) }
                .boundShortcut(settings.shortcut(for: .openCursorInLeftPanel))
            Divider()
            Button(L10n.t("menu.panels.toggle_hidden", "Показать/скрыть скрытые файлы")) { workspace.toggleHiddenFiles() }
                .boundShortcut(settings.shortcut(for: .toggleHiddenFiles))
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
            Menu(L10n.t("menu.panels.view_mode", "Вид вкладки")) {
                ForEach(PaneViewMode.allCases, id: \.self) { mode in
                    Button(mode.title) { workspace.activePane.setActiveTabViewMode(mode) }
                }
            }
            Divider()
            Button(L10n.t("menu.panels.connect_server", "Подключиться к серверу…")) { tools.openRemoteConnections() }
                .boundShortcut(settings.shortcut(for: .connectServer))
            Divider()
            Button(L10n.t("menu.panels.search", "Расширенный поиск…")) { workspace.openSearch() }
                .boundShortcut(settings.shortcut(for: .advancedSearch))
            Button(L10n.t("menu.panels.quick_filter", "Быстрый фильтр")) { workspace.activePane.openQuickFilter() }
                .boundShortcut(settings.shortcut(for: .quickFilter))
            Divider()
            toolCommands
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
    private var toolCommands: some View {
        Button(L10n.t("menu.panels.lister", "Просмотр (Lister)")) {
            let pane = workspace.activePane
            let item = pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }
            tools.openLister(for: item)
        }
        Button(L10n.t("menu.panels.edit", "Правка (F4)")) {
            let pane = workspace.activePane
            let item = pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }
            if !tools.openInExternalEditor(item: item) {
                workspace.postNotification(L10n.t("menu.notice.select_local_file_edit", "Выберите локальный файл для правки (F4)"))
            }
        }
        Button(L10n.t("menu.panels.quick_view", "Quick View")) {
            let pane = workspace.activePane
            let item = pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }
            tools.toggleQuickView(activeSide: workspace.activePanel, targetItem: item)
        }
        .boundShortcut(settings.shortcut(for: .quickView))
        Button(L10n.t("menu.panels.quick_look", "QuickLook")) {
            let pane = workspace.activePane
            let items = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
            let chosen = items.isEmpty
                ? (pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }.map { [$0] } ?? [])
                : items
            let urls: [URL] = chosen.compactMap { if case .local(let u) = $0.location, !$0.isParentEntry { return u }; return nil }
            tools.openQuickLook(urls: urls)
        }
        .boundShortcut(settings.shortcut(for: .quickLook))
        Button(L10n.t("menu.panels.multi_rename", "Групповое переименование…")) {
            let pane = workspace.activePane
            let selected = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
            let chosen = selected.isEmpty
                ? (pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }.map { [$0] } ?? [])
                : selected
            tools.openMultiRename(items: chosen)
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
            let pane = workspace.activePane
            let selected = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
            let chosen = selected.isEmpty
                ? (pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }.map { [$0] } ?? [])
                : selected
            tools.openChecksums(items: chosen, directory: pane.currentURL)
        }
    }
}

private extension View {
    func boundShortcut(_ spec: KeyShortcutSpec) -> some View {
        keyboardShortcut(spec.swiftUIKeyEquivalent, modifiers: spec.swiftUIModifiers)
    }
}
