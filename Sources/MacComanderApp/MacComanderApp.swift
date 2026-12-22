import AppKit
import CoreModels
import MacComanderUI
import SwiftUI

/// Делегат приложения для настройки прозрачного главного окна и активации процесса.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.set(220, forKey: "NSInitialToolTipDelay")
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        configureMainWindow()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        configureMainWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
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
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage("interfaceScale") private var storedScale: String = InterfaceScale.standard.rawValue
    @StateObject private var settings: AppSettingsStore
    @StateObject private var workspace: WorkspaceViewModel
    @StateObject private var tools = ToolsCoordinator()

    init() {
        Self.migrateLegacyInterfaceScaleIfNeeded()
        AdminPasswordPrompt.register()
        let store = AppSettingsStore()
        store.applyStartupThemePolicy()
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
        let _ = settings.localizationRevision
        WindowGroup("MacComander") {
            WorkspaceRootView(
                interfaceScale: interfaceScaleBinding,
                workspace: workspace,
                tools: tools,
                settings: settings
            )
            .frame(minWidth: 900, minHeight: 560)
            .background(MainWindowMarker())
            .onAppear {
                settings.updater.onRequestOpenUpdatesSettings = {
                    settings.pendingSettingsTabSelection = "updates"
                    openWindow(id: SettingsWindowPersistence.windowID)
                }
                settings.updater.onRequestOpenPermissionsSettings = {
                    settings.pendingSettingsTabSelection = "permissions"
                    openWindow(id: SettingsWindowPersistence.windowID)
                }
                let bottomPanel = tools.bottomPanel
                appDelegate.onTerminate = { bottomPanel.stopAllSessions() }
                settings.updater.startSchedulerIfNeeded()
            }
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
            MacComanderCommands(
                workspace: workspace,
                tools: tools,
                settings: settings,
                interfaceScale: interfaceScaleBinding,
                openWindow: openWindow,
                dismissWindow: dismissWindow
            )
        }

        Window(L10n.t("settings.window_title", "Настройки приложения «MacComander»"), id: SettingsWindowPersistence.windowID) {
            SettingsWindowView(settings: settings)
                .environment(\.interfaceScale, interfaceScaleBinding.wrappedValue)
        }
        .windowResizability(.contentMinSize)
        .defaultWindowPlacement { _, context in
            let rect = SettingsWindowPersistence.initialSwiftUIPlacementForActiveScreen(
                fallbackDisplayBounds: context.defaultDisplay.bounds
            )
            return WindowPlacement(rect.origin, size: rect.size)
        }

        Window(L10n.t("analyzer.window_title", "Анализатор диска — MacComander"), id: DiskAnalyzerViewModel.windowID) {
            DiskAnalyzerWindowView(viewModel: tools.diskAnalyzer, workspace: workspace, settings: settings, bottomPanel: tools.bottomPanel)
                .environment(\.interfaceScale, interfaceScaleBinding.wrappedValue)
        }
        .defaultSize(width: 960, height: 640)
        .restorationBehavior(.disabled)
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
