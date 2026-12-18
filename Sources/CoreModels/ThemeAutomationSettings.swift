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
            return "По порядку"
        case .random:
            return "Случайная"
        }
    }
}
