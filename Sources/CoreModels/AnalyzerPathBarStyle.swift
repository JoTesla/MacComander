import Foundation

/// Стиль отображения строки пути (хлебных крошек) в окне Анализатора диска.
public enum AnalyzerPathBarStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case compact
    case chips

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .compact:
            return L10n.t("settings.interface.analyzer_path_compact", "Компактный (подсветка при наведении)")
        case .chips:
            return L10n.t("settings.interface.analyzer_path_chips", "Чипсы")
        }
    }
}
