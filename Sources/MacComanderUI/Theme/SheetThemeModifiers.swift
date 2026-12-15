import AppKit
import CoreModels
import SwiftUI

/// Варианты кнопок внутри диалоговых окон (`.sheet`).
public enum ThemedSheetButtonVariant: Sendable {
    case primary
    case secondary
    case destructive
}

/// Единый стиль кнопок для диалоговых окон с учётом текущей цветовой темы и контрастности.
public struct ThemedSheetButtonStyle: ButtonStyle {
    public let variant: ThemedSheetButtonVariant
    public let theme: AppColorTheme
    @Environment(\.isEnabled) private var isEnabled

    public init(variant: ThemedSheetButtonVariant, theme: AppColorTheme) {
        self.variant = variant
        self.theme = theme
    }

    public static func relativeLuminance(of color: RGBAColor) -> Double {
        0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
    }

    public static func contrastingForegroundColor(for color: RGBAColor) -> Color {
        relativeLuminance(of: color) > 0.58
            ? Color(red: 0.08, green: 0.09, blue: 0.10)
            : .white
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: variant == .primary ? .medium : .regular))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: borderColor == .clear ? 0 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .brightness(configuration.isPressed ? (theme.isDark ? 0.08 : -0.06) : 0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1.0) : 0.45)
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            if theme.isAdaptiveSystemDefault { return .white }
            return Self.contrastingForegroundColor(for: theme.accentColor)
        case .destructive:
            return .white
        case .secondary:
            return theme.isAdaptiveSystemDefault ? .primary : theme.resolvedPrimaryText
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .primary:
            return theme.isAdaptiveSystemDefault ? .accentColor : theme.accentColor.swiftUIColor
        case .destructive:
            return Color.red.opacity(theme.isDark ? 0.85 : 0.9)
        case .secondary:
            return theme.isAdaptiveSystemDefault
                ? Color(nsColor: .controlBackgroundColor)
                : theme.elevatedBackground.swiftUIColor
        }
    }

    private var borderColor: Color {
        switch variant {
        case .primary:
            return theme.isAdaptiveSystemDefault ? .clear : theme.accentColor.swiftUIColor.opacity(0.6)
        case .destructive:
            return Color.red.opacity(0.45)
        case .secondary:
            return theme.isAdaptiveSystemDefault
                ? Color(nsColor: .separatorColor)
                : theme.borderColor.swiftUIColor
        }
    }
}

/// Модификатор полей ввода (TextField / SecureField) для диалогов под выбранную тему.
public struct ThemedSheetFieldModifier: ViewModifier {
    public let theme: AppColorTheme

    public init(theme: AppColorTheme) {
        self.theme = theme
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        if theme.isAdaptiveSystemDefault {
            content.textFieldStyle(.roundedBorder)
        } else {
            content
                .textFieldStyle(.plain)
                .foregroundStyle(theme.resolvedPrimaryText)
                .tint(theme.resolvedAccentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.cardBackground.swiftUIColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(theme.borderColor.swiftUIColor, lineWidth: 1)
                )
        }
    }
}

/// Модификатор контейнеров списков, таблиц и форм внутри диалогов.
public struct ThemedSheetSurfaceModifier: ViewModifier {
    public let theme: AppColorTheme
    public let cornerRadius: CGFloat

    public init(theme: AppColorTheme, cornerRadius: CGFloat = 8) {
        self.theme = theme
        self.cornerRadius = cornerRadius
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        if theme.isAdaptiveSystemDefault {
            content.scrollContentBackground(.automatic)
        } else {
            content
                .scrollContentBackground(.hidden)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(theme.cardBackground.swiftUIColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(theme.borderColor.swiftUIColor, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

/// Разделитель внутри диалоговых окон с цветом текущей темы.
public struct ThemedSheetDivider: View {
    public let theme: AppColorTheme

    public init(theme: AppColorTheme) {
        self.theme = theme
    }

    public var body: some View {
        Divider()
            .overlay(theme.isAdaptiveSystemDefault ? Color.clear : theme.borderColor.swiftUIColor)
    }
}

/// Верхнеуровневый модификатор окна `.sheet`: красит `NSWindow`, передаёт тему и цвет текста.
public struct MacComanderSheetStyleModifier: ViewModifier {
    public let theme: AppColorTheme

    public init(theme: AppColorTheme) {
        self.theme = theme
    }

    public func body(content: Content) -> some View {
        content
            .foregroundStyle(theme.resolvedPrimaryText)
            .background(
                (theme.isAdaptiveSystemDefault ? Color.clear : theme.windowBackground.swiftUIColor)
                    .ignoresSafeArea()
            )
            .applyMacComanderTheme(theme, applyWindowBackground: true)
    }
}

public extension View {
    func themedSheetField(_ theme: AppColorTheme) -> some View {
        modifier(ThemedSheetFieldModifier(theme: theme))
    }

    func themedSheetSurface(_ theme: AppColorTheme, cornerRadius: CGFloat = 8) -> some View {
        modifier(ThemedSheetSurfaceModifier(theme: theme, cornerRadius: cornerRadius))
    }

    func macComanderSheetStyle(_ theme: AppColorTheme) -> some View {
        modifier(MacComanderSheetStyleModifier(theme: theme))
    }
}
