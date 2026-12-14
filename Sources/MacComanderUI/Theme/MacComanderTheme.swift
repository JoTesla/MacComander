import AppKit
import CoreModels
import SwiftUI

/// Псевдоним кросс-модульного цвета RGBA для совместимости UI-слоя.
public typealias FileColorRGBA = RGBAColor

/// Системный размытый фон окна MacComander.
public struct VisualEffectBackground: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .underWindowBackground,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// Ключ окружения SwiftUI для активного пресета масштабирования.
private struct InterfaceScaleEnvironmentKey: EnvironmentKey {
    static let defaultValue: InterfaceScale = .standard
}

/// Ключ окружения SwiftUI для активной цветовой темы приложения.
private struct AppThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppColorTheme = .macComanderAdaptive
}

public extension EnvironmentValues {
    /// Текущий пресет масштабирования интерфейса MacComander.
    var interfaceScale: InterfaceScale {
        get { self[InterfaceScaleEnvironmentKey.self] }
        set { self[InterfaceScaleEnvironmentKey.self] = newValue }
    }

    /// Активная цветовая тема интерфейса MacComander.
    var appTheme: AppColorTheme {
        get { self[AppThemeEnvironmentKey.self] }
        set { self[AppThemeEnvironmentKey.self] = newValue }
    }
}

/// Конвертация цветов `CoreModels` в `SwiftUI.Color` и `NSColor`.
public extension RGBAColor {
    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

public extension AdaptiveColor {
    /// Возвращает цвет для указанной темы оформления.
    func rgba(isDarkMode: Bool) -> RGBAColor {
        isDarkMode ? dark : light
    }

    /// Возвращает `NSColor` для указанной темы.
    func nsColor(isDarkMode: Bool) -> NSColor {
        rgba(isDarkMode: isDarkMode).nsColor
    }

    /// Динамический `NSColor`, автоматически адаптирующийся к Light/Dark macOS.
    var dynamicNSColor: NSColor {
        let lightColor = light
        let darkColor = dark
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return (match == .darkAqua ? darkColor : lightColor).nsColor
        }
    }

    /// Возвращает `SwiftUI.Color` для указанной цветовой схемы.
    func swiftUIColor(for colorScheme: ColorScheme) -> Color {
        rgba(isDarkMode: colorScheme == .dark).swiftUIColor
    }
}

/// Палитра и константы дизайн-системы MacComander.
public enum MacComanderTheme {
    public static let cardCornerRadius: CGFloat = 12
    public static let cardBorderWidth: CGFloat = 1
    public static let activeBorderWidth: CGFloat = 1.5

    public static func cardFill(for colorScheme: ColorScheme, theme: AppColorTheme = .macComanderAdaptive) -> Color {
        if !theme.isAdaptiveSystemDefault { return theme.cardBackground.swiftUIColor }
        return colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.72)
    }

    public static func cardStroke(isActive: Bool, colorScheme: ColorScheme, theme: AppColorTheme = .macComanderAdaptive) -> Color {
        if !theme.isAdaptiveSystemDefault {
            return isActive ? theme.accentColor.swiftUIColor.opacity(0.85) : theme.borderColor.swiftUIColor
        }
        if isActive { return Color.accentColor.opacity(colorScheme == .dark ? 0.78 : 0.65) }
        return colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
    }

    public static func cardShadowColor(isActive: Bool, colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark { return Color.black.opacity(isActive ? 0.45 : 0.28) }
        return Color.black.opacity(isActive ? 0.14 : 0.08)
    }

    public static func surfaceOverlay(for colorScheme: ColorScheme, theme: AppColorTheme = .macComanderAdaptive) -> Color {
        if !theme.isAdaptiveSystemDefault { return theme.elevatedBackground.swiftUIColor.opacity(0.75) }
        return colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.03)
    }
}

/// Модификатор парящей карточки интерфейса MacComander.
private struct SurfaceCardModifier: ViewModifier {
    let isActive: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: MacComanderTheme.cardCornerRadius, style: .continuous)
        content
            .background { shape.fill(MacComanderTheme.cardFill(for: colorScheme, theme: appTheme)) }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    MacComanderTheme.cardStroke(isActive: isActive, colorScheme: colorScheme, theme: appTheme),
                    lineWidth: isActive ? MacComanderTheme.activeBorderWidth : MacComanderTheme.cardBorderWidth
                )
            }
            .shadow(
                color: MacComanderTheme.cardShadowColor(isActive: isActive, colorScheme: colorScheme),
                radius: isActive ? 10 : 6, x: 0, y: 3
            )
    }
}

public extension View {
    /// Оформляет представление как парящую карточку со скруглением 12 pt.
    func surfaceCard(isActive: Bool = false) -> some View {
        modifier(SurfaceCardModifier(isActive: isActive))
    }
}
