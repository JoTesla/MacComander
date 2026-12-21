import Foundation

/// Режим ротации установленных цветовых схем при запуске приложения.
public enum ThemeRotationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case sequential
    case random

    public var id: String { rawValue }

    /// Локализованное название режима для UI настроек.
    public var title: String {
        switch self {
        case .sequential:
            return L10n.t("theme_rotation.sequential", "По порядку")
        case .random:
            return L10n.t("theme_rotation.random", "Случайная")
        }
    }
}
