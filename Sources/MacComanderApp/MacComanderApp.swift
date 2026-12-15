import AppKit
import CoreModels
import MacComanderUI
import SwiftUI

/// Делегат приложения для настройки прозрачного главного окна и активации процесса.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.set(220, forKey: "NSInitialToolTipDelay")
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        configureMainWindow()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        configureMainWindow()
    }

    private func configureMainWindow() {
        guard let window = NSApp.windows.first(where: {
            $0.identifier == NSUserInterfaceItemIdentifier("MacComanderMainWindow")
        }) else {
            return
        }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 900, height: 560)
    }
}

/// Точка входа приложения MacComander.
@main
struct MacComanderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("interfaceScale") private var storedScale: String = InterfaceScale.standard.rawValue
    @StateObject private var settings: AppSettingsStore
    @StateObject private var workspace: WorkspaceViewModel
    @StateObject private var tools = ToolsCoordinator()

    init() {
        Self.migrateLegacyInterfaceScaleIfNeeded()
        let store = AppSettingsStore()
        _settings = StateObject(wrappedValue: store)
        _workspace = StateObject(wrappedValue: WorkspaceViewModel(restoreTabsOnLaunch: store.restoreTabsOnLaunch))
    }

    private static func migrateLegacyInterfaceScaleIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "interfaceScale") == nil,
              let legacy = UserDefaults(suiteName: "com.maccommander.app")?.string(forKey: "interfaceScale") else {
            return
        }
        defaults.set(legacy, forKey: "interfaceScale")
    }

    private var interfaceScaleBinding: Binding<InterfaceScale> {
        Binding(
            get: { InterfaceScale(rawValue: storedScale) ?? .standard },
            set: { storedScale = $0.rawValue }
        )
    }

    var body: some Scene {
        WindowGroup("MacComander") {
            WorkspaceRootView(
                interfaceScale: interfaceScaleBinding,
                workspace: workspace,
                tools: tools,
                settings: settings
            )
            .frame(minWidth: 900, minHeight: 560)
            .background(MainWindowMarker())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultWindowPlacement { _, context in
            if let rect = WindowFramePersistence.initialSwiftUIPlacement(
                fallbackDisplayBounds: context.defaultDisplay.bounds
            ) {
                return WindowPlacement(rect.origin, size: rect.size)
            }
            return WindowPlacement(size: CGSize(width: 1120, height: 700))
        }
        .commands {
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
            }
            CommandMenu("Масштаб") {
                Button("Увеличить масштаб") {
                    interfaceScaleBinding.wrappedValue = interfaceScaleBinding.wrappedValue.zoomIn()
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button("Уменьшить масштаб") {
                    interfaceScaleBinding.wrappedValue = interfaceScaleBinding.wrappedValue.zoomOut()
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button("Стандартный масштаб") {
                    interfaceScaleBinding.wrappedValue = InterfaceScale.reset()
                }
                .keyboardShortcut("0", modifiers: [.command])
            }

            CommandMenu("Панели") {
                Button("Активировать левую панель") {
                    workspace.activatePanel(.left)
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button("Активировать правую панель") {
                    workspace.activatePanel(.right)
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button("Уравнять панели") {
                    workspace.equalizePanels()
                }
                .keyboardShortcut("e", modifiers: [.command])

                Button("Открыть в правой панели") {
                    workspace.openCursorInOppositePanel(targetSide: .right)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command])

                Button("Открыть в левой панели") {
                    workspace.openCursorInOppositePanel(targetSide: .left)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command])

                Divider()

                Button("Показать/скрыть скрытые файлы") {
                    workspace.toggleHiddenFiles()
                }
                .keyboardShortcut(".", modifiers: [.command])

                Button("Встроенный терминал") {
                    workspace.toggleTerminal()
                }
                .keyboardShortcut("o", modifiers: [.control])

                Divider()

                Menu("Вид вкладки") {
                    ForEach(PaneViewMode.allCases, id: \.self) { mode in
                        Button(mode.title) {
                            workspace.activePane.setActiveTabViewMode(mode)
                        }
                    }
                }

                Divider()

                Button("Подключиться к серверу (SMB / FTP / SFTP)...") {
                    tools.openRemoteConnections()
                }
                .keyboardShortcut("k", modifiers: [.command])

                Divider()

                Button("Расширенный поиск") {
                    workspace.openSearch()
                }
                .keyboardShortcut("f", modifiers: [.command])

                Button("Быстрый фильтр") {
                    workspace.activePane.openQuickFilter()
                }
                .keyboardShortcut("s", modifiers: [.command])

                Divider()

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
                        activePane: workspace.activePane,
                        leftPane: workspace.leftPane,
                        rightPane: workspace.rightPane
                    ) {
                        workspace.postNotification(message)
                    }
                }

                Button("Синхронизация каталогов") {
                    tools.openSyncDirs(
                        leftURL: workspace.leftPane.currentURL,
                        rightURL: workspace.rightPane.currentURL
                    )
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

            CommandGroup(replacing: .appTermination) {
                Button("Выход из MacComander") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsWindowView(settings: settings)
        }
        .windowResizability(.contentMinSize)
    }
}

private struct MainWindowMarker: NSViewRepresentable {
    func makeNSView(context: Context) -> HostView { HostView() }
    func updateNSView(_ nsView: HostView, context: Context) {}

    @MainActor
    final class HostView: NSView {
        private let persistence = WindowFramePersistence()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else {
                persistence.detach()
                return
            }
            window.identifier = NSUserInterfaceItemIdentifier("MacComanderMainWindow")
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.minSize = NSSize(width: 900, height: 560)
            persistence.attach(to: window)
        }
    }
}
