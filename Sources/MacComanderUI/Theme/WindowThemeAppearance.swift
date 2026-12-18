import AppKit
import CoreModels
import SwiftUI

public extension AppColorTheme {
    /// Цветовая схема SwiftUI для принудительного согласования системных контролов с выбранной темой.
    var preferredSwiftUIColorScheme: ColorScheme? {
        guard !isAdaptiveSystemDefault else { return nil }
        return isDark ? .dark : .light
    }

    /// AppKit appearance для скроллбаров, диалогов и нативных контролов окна.
    var preferredNSAppearance: NSAppearance? {
        guard !isAdaptiveSystemDefault else { return nil }
        return NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    var resolvedPrimaryText: Color {
        isAdaptiveSystemDefault ? .primary : primaryText.swiftUIColor
    }

    var resolvedSecondaryText: Color {
        isAdaptiveSystemDefault ? .secondary : secondaryText.swiftUIColor
    }

    var resolvedAccentColor: Color {
        isAdaptiveSystemDefault ? .accentColor : accentColor.swiftUIColor
    }
}

/// Отслеживает системный режим macOS (Light / Dark) для корректного сброса `.preferredColorScheme` в SwiftUI.
@MainActor
public final class SystemAppearanceObserver: ObservableObject {
    public static let shared = SystemAppearanceObserver()

    @Published public private(set) var isSystemDark: Bool
    private nonisolated(unsafe) var distributedObserver: NSObjectProtocol?
    private nonisolated(unsafe) var wakeObserver: NSObjectProtocol?
    private nonisolated(unsafe) var activeObserver: NSObjectProtocol?

    public init() {
        self.isSystemDark = Self.readSystemDarkMode()
        self.distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        self.activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    deinit {
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    public func refresh() {
        let updated = Self.readSystemDarkMode()
        if isSystemDark != updated {
            isSystemDark = updated
        }
    }

    public static func readSystemDarkMode(defaults: UserDefaults = .standard) -> Bool {
        let rawStyle = (defaults === UserDefaults.standard
            ? defaults.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String
            : nil) ?? defaults.string(forKey: "AppleInterfaceStyle")
        return rawStyle?.caseInsensitiveCompare("dark") == .orderedSame
    }

    public nonisolated static func resolvedColorScheme(for theme: AppColorTheme, isSystemDark: Bool) -> ColorScheme {
        theme.isAdaptiveSystemDefault ? (isSystemDark ? .dark : .light) : (theme.isDark ? .dark : .light)
    }
}

/// Синхронизирует `NSWindow.appearance` (и при необходимости фон непрозрачного окна) с `AppColorTheme`.
public struct WindowAppearanceBridge: NSViewRepresentable {
    public let theme: AppColorTheme
    public let applyWindowBackground: Bool

    public init(theme: AppColorTheme, applyWindowBackground: Bool = false) {
        self.theme = theme
        self.applyWindowBackground = applyWindowBackground
    }

    public func makeNSView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.theme = theme
        view.applyWindowBackground = applyWindowBackground
        return view
    }

    public func updateNSView(_ nsView: BridgeView, context: Context) {
        nsView.theme = theme
        nsView.applyWindowBackground = applyWindowBackground
        DispatchQueue.main.async { [weak nsView] in
            nsView?.applyToWindow()
        }
    }

    @MainActor
    public final class BridgeView: NSView {
        var theme: AppColorTheme = .macComanderAdaptive
        var applyWindowBackground = false

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                self?.applyToWindow()
            }
        }

        func applyToWindow() {
            guard let window else { return }
            let targetAppearance = theme.preferredNSAppearance
            if window.appearance !== targetAppearance {
                window.appearance = targetAppearance
            }
            if applyWindowBackground {
                let transparentTitlebar = !theme.isAdaptiveSystemDefault
                if window.titlebarAppearsTransparent != transparentTitlebar {
                    window.titlebarAppearsTransparent = transparentTitlebar
                }
                let targetColor: NSColor = theme.isAdaptiveSystemDefault ? .windowBackgroundColor : theme.windowBackground.nsColor
                if window.backgroundColor != targetColor {
                    window.backgroundColor = targetColor
                }
            }
        }

        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}

private struct MacComanderThemeModifier: ViewModifier {
    let theme: AppColorTheme
    let applyWindowBackground: Bool
    @ObservedObject private var systemAppearance = SystemAppearanceObserver.shared

    func body(content: Content) -> some View {
        let resolvedScheme = SystemAppearanceObserver.resolvedColorScheme(
            for: theme,
            isSystemDark: systemAppearance.isSystemDark
        )
        content
            .environment(\.appTheme, theme)
            .environment(\.colorScheme, resolvedScheme)
            .preferredColorScheme(resolvedScheme)
            .tint(theme.isAdaptiveSystemDefault ? nil : theme.accentColor.swiftUIColor)
            .background(WindowAppearanceBridge(theme: theme, applyWindowBackground: applyWindowBackground))
    }
}

public extension View {
    /// Применяет тему MacComander на уровне окна: окружение, colorScheme, tint и NSAppearance.
    func applyMacComanderTheme(_ theme: AppColorTheme, applyWindowBackground: Bool = false) -> some View {
        modifier(MacComanderThemeModifier(theme: theme, applyWindowBackground: applyWindowBackground))
    }
}
