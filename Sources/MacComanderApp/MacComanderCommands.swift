import AppKit
import CoreModels
import MacComanderUI
import SwiftUI

/// Команды главного меню MacComander.
struct MacComanderCommands: Commands {
    let workspace: WorkspaceViewModel
    let tools: ToolsCoordinator
    let settings: AppSettingsStore
    let interfaceScale: Binding<InterfaceScale>
    let openWindow: OpenWindowAction

    var body: some Commands {
        CommandMenu("Вкладки") {
            Button("Новая вкладка") { workspace.activePane.addTab(viewMode: settings.defaultPaneViewMode) }
                .keyboardShortcut(settings.newTabShortcut.swiftUIKeyEquivalent, modifiers: settings.newTabShortcut.swiftUIModifiers)
            Button("Дублировать вкладку") {
                let pane = workspace.activePane
                pane.duplicateTab(at: pane.activeTabIndex)
            }
            .keyboardShortcut(settings.duplicateTabShortcut.swiftUIKeyEquivalent, modifiers: settings.duplicateTabShortcut.swiftUIModifiers)
            Button("Закрыть вкладку") {
                let pane = workspace.activePane
                pane.closeTab(at: pane.activeTabIndex)
            }
            .keyboardShortcut(settings.closeTabShortcut.swiftUIKeyEquivalent, modifiers: settings.closeTabShortcut.swiftUIModifiers)
            Divider()
            Button("Следующая вкладка") { workspace.activePane.selectNextTab() }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Предыдущая вкладка") { workspace.activePane.selectPreviousTab() }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
        }

        CommandMenu("Масштаб") {
            Button("Увеличить масштаб") { interfaceScale.wrappedValue = interfaceScale.wrappedValue.zoomIn() }
                .keyboardShortcut("+", modifiers: [.command])
            Button("Уменьшить масштаб") { interfaceScale.wrappedValue = interfaceScale.wrappedValue.zoomOut() }
                .keyboardShortcut("-", modifiers: [.command])
            Button("Стандартный масштаб") { interfaceScale.wrappedValue = InterfaceScale.reset() }
                .keyboardShortcut("0", modifiers: [.command])
        }

        CommandMenu("Панели") {
            Button("Активировать левую панель") { workspace.activatePanel(.left) }
                .keyboardShortcut("1", modifiers: [.command])
            Button("Активировать правую панель") { workspace.activatePanel(.right) }
                .keyboardShortcut("2", modifiers: [.command])
            Button("Уравнять панели") { workspace.equalizePanels() }
                .keyboardShortcut("e", modifiers: [.command])
            Button("Открыть в правой панели") { workspace.openCursorInOppositePanel(targetSide: .right) }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
            Button("Открыть в левой панели") { workspace.openCursorInOppositePanel(targetSide: .left) }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
            Divider()
            Button("Показать/скрыть скрытые файлы") { workspace.toggleHiddenFiles() }
                .keyboardShortcut(".", modifiers: [.command])
            Button("Встроенный терминал") { workspace.toggleTerminal() }
                .keyboardShortcut("o", modifiers: [.control])
            Divider()
            Menu("Вид вкладки") {
                ForEach(PaneViewMode.allCases, id: \.self) { mode in
                    Button(mode.title) { workspace.activePane.setActiveTabViewMode(mode) }
                }
            }
            Divider()
            Button("Подключиться к серверу (SMB / FTP / SFTP)...") { tools.openRemoteConnections() }
                .keyboardShortcut("k", modifiers: [.command])
            Divider()
            Button("Расширенный поиск") { workspace.openSearch() }
                .keyboardShortcut("f", modifiers: [.command])
            Button("Быстрый фильтр") { workspace.activePane.openQuickFilter() }
                .keyboardShortcut("s", modifiers: [.command])
            Divider()
            toolCommands
        }

        CommandGroup(replacing: .appInfo) {
            Button("О программе MacComander") {
                settings.pendingSettingsTabSelection = "about"
                openWindow(id: SettingsWindowPersistence.windowID)
            }
        }

        CommandGroup(replacing: .appSettings) {
            Button("Настройки…") {
                openWindow(id: SettingsWindowPersistence.windowID)
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandGroup(replacing: .appTermination) {
            Button("Выход из MacComander") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: [.command, .option])
        }
    }

    @ViewBuilder
    private var toolCommands: some View {
        Button("Просмотр (Lister)") {
            let pane = workspace.activePane
            let item = pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }
            tools.openLister(for: item)
        }
        Button("Правка во внешнем редакторе (F4)") {
            let pane = workspace.activePane
            let item = pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }
            if !tools.openInExternalEditor(item: item) {
                workspace.postNotification("Выберите локальный файл для правки (F4)")
            }
        }
        Button("Быстрый просмотр (Quick View)") {
            let pane = workspace.activePane
            let item = pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }
            tools.toggleQuickView(activeSide: workspace.activePanel, targetItem: item)
        }
        .keyboardShortcut("q", modifiers: [.command])
        Button("QuickLook") {
            let pane = workspace.activePane
            let items = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
            let chosen = items.isEmpty
                ? (pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }.map { [$0] } ?? [])
                : items
            let urls: [URL] = chosen.compactMap { if case .local(let u) = $0.location, !$0.isParentEntry { return u }; return nil }
            tools.openQuickLook(urls: urls)
        }
        .keyboardShortcut("y", modifiers: [.command])
        Button("Групповое переименование") {
            let pane = workspace.activePane
            let selected = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
            let chosen = selected.isEmpty
                ? (pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }.map { [$0] } ?? [])
                : selected
            tools.openMultiRename(items: chosen)
        }
        .keyboardShortcut("m", modifiers: [.command])
        Button("Сравнить каталоги (Shift+F2)") {
            let summary = tools.compareDirectories(leftPane: workspace.leftPane, rightPane: workspace.rightPane)
            workspace.postNotification(summary.statusMessage)
        }
        Button("Сравнить файлы по содержимому") {
            if let message = tools.openCompareFilesOnly(
                activePane: workspace.activePane, leftPane: workspace.leftPane, rightPane: workspace.rightPane
            ) {
                workspace.postNotification(message)
            }
        }
        Button("Синхронизация каталогов") {
            tools.openSyncDirs(leftURL: workspace.leftPane.currentURL, rightURL: workspace.rightPane.currentURL)
        }
        Button("Контрольные суммы") {
            let pane = workspace.activePane
            let selected = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
            let chosen = selected.isEmpty
                ? (pane.cursorID.flatMap { id in pane.visibleItems.first(where: { $0.id == id }) }.map { [$0] } ?? [])
                : selected
            tools.openChecksums(items: chosen, directory: pane.currentURL)
        }
    }
}
