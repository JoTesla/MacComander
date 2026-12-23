import AppKit
import SwiftUI

/// Синхронизация системного пункта меню «Вид -> Перейти в полноэкранный режим» с выбранным сочетанием.
@MainActor
public enum FullScreenMenuShortcutSync {
    @discardableResult
    public static func apply(_ spec: KeyShortcutSpec, to menu: NSMenu?) -> Bool {
        guard let menu else { return false }
        var updated = false
        for item in menu.items {
            if item.action == #selector(NSWindow.toggleFullScreen(_:)) {
                item.keyEquivalent = spec.appKitKeyEquivalent
                item.keyEquivalentModifierMask = spec.appKitModifierMask
                updated = true
            }
            if let submenu = item.submenu, apply(spec, to: submenu) {
                updated = true
            }
        }
        return updated
    }
}

private struct FullScreenMenuShortcutSyncModifier: ViewModifier {
    @ObservedObject var settings: AppSettingsStore

    func body(content: Content) -> some View {
        content
            .onAppear {
                let spec = settings.shortcut(for: .toggleFullScreen)
                FullScreenMenuShortcutSync.apply(spec, to: NSApp.mainMenu)
                DispatchQueue.main.async {
                    FullScreenMenuShortcutSync.apply(settings.shortcut(for: .toggleFullScreen), to: NSApp.mainMenu)
                }
            }
            .onChange(of: settings.shortcuts) { _, _ in
                FullScreenMenuShortcutSync.apply(settings.shortcut(for: .toggleFullScreen), to: NSApp.mainMenu)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                FullScreenMenuShortcutSync.apply(settings.shortcut(for: .toggleFullScreen), to: NSApp.mainMenu)
            }
    }
}

public extension View {
    func syncFullScreenMenuShortcut(with settings: AppSettingsStore) -> some View {
        modifier(FullScreenMenuShortcutSyncModifier(settings: settings))
    }
}
