import Foundation

/// Пресет масштабирования интерфейса MacComander.
public enum InterfaceScale: String, CaseIterable, Codable, Sendable {
    case compact
    case standard
    case large
    case extraLarge

    /// Локализованное название пресета.
    public var displayName: String {
        switch self {
        case .compact: return L10n.t("scale.compact.name", "Компактный")
        case .standard: return L10n.t("scale.standard.name", "Стандартный")
        case .large: return L10n.t("scale.large.name", "Крупный")
        case .extraLarge: return L10n.t("scale.extra_large.name", "Очень крупный")
        }
    }

    /// Короткое буквенное обозначение для компактного переключателя масштаба.
    public var shortSymbol: String {
        switch self {
        case .compact: return "S"
        case .standard: return "M"
        case .large: return "L"
        case .extraLarge: return "XL"
        }
    }

    /// Короткая подпись пресета для высокой панели инструментов.
    public var compactLabel: String {
        switch self {
        case .compact: return L10n.t("scale.compact.short", "Компакт")
        case .standard: return L10n.t("scale.standard.short", "Стандарт")
        case .large: return L10n.t("scale.large.short", "Крупный")
        case .extraLarge: return L10n.t("scale.extra_large.short", "Экстра")
        }
    }

    /// Высота строки таблицы файлов.
    public var rowHeight: Double {
        switch self {
        case .compact: return 18
        case .standard: return 22
        case .large: return 28
        case .extraLarge: return 34
        }
    }

    /// Размер основного шрифта панели файлов.
    public var fontSize: Double {
        switch self {
        case .compact: return 11
        case .standard: return 13
        case .large: return 15
        case .extraLarge: return 17
        }
    }

    /// Размер иконок файлов и папок.
    public var iconSize: Double {
        switch self {
        case .compact: return 14
        case .standard: return 16
        case .large: return 20
        case .extraLarge: return 24
        }
    }

    /// Высота панели вкладок.
    public var tabHeight: Double {
        switch self {
        case .compact: return 24
        case .standard: return 28
        case .large: return 34
        case .extraLarge: return 40
        }
    }

    /// Базовый отступ элементов интерфейса.
    public var padding: Double {
        switch self {
        case .compact: return 6
        case .standard: return 8
        case .large: return 10
        case .extraLarge: return 14
        }
    }

    /// Коэффициент масштабирования относительно стандартного пресета (1.0).
    public var scaleFactor: CGFloat {
        CGFloat(fontSize / 13.0)
    }

    /// Размер вспомогательного шрифта подписей.
    public var captionFontSize: CGFloat {
        switch self {
        case .compact: return 10
        case .standard: return 11
        case .large: return 13
        case .extraLarge: return 15
        }
    }

    /// Размер заголовков секций и карточек.
    public var headlineFontSize: CGFloat {
        switch self {
        case .compact: return 12
        case .standard: return 13
        case .large: return 15
        case .extraLarge: return 18
        }
    }

    /// Размер иконок кнопок верхнего тулбара.
    public var toolbarIconSize: CGFloat {
        switch self {
        case .compact: return 11.5
        case .standard: return 13.5
        case .large: return 15.5
        case .extraLarge: return 18.0
        }
    }

    /// Размер подписей под кнопками верхнего тулбара.
    public var toolbarLabelFontSize: CGFloat {
        switch self {
        case .compact: return 8.5
        case .standard: return 9.0
        case .large: return 10.5
        case .extraLarge: return 12.0
        }
    }

    /// Переход к следующему более крупному пресету.
    public func zoomIn() -> InterfaceScale {
        switch self {
        case .compact: return .standard
        case .standard: return .large
        case .large: return .extraLarge
        case .extraLarge: return .extraLarge
        }
    }

    /// Переход к предыдущему более компактному пресету.
    public func zoomOut() -> InterfaceScale {
        switch self {
        case .compact: return .compact
        case .standard: return .compact
        case .large: return .standard
        case .extraLarge: return .large
        }
    }

    /// Сброс масштаба к стандартному пресету.
    public static func reset() -> InterfaceScale {
        .standard
    }
}

/// Режим отображения содержимого вкладки (Таблица, Список колонками или Папки/Значки).
public enum PaneViewMode: String, CaseIterable, Codable, Hashable, Sendable {
    case table
    case brief
    case icons

    public var title: String {
        switch self {
        case .table: return L10n.t("view_mode.table.title", "Таблица")
        case .brief: return L10n.t("view_mode.brief.title", "Список")
        case .icons: return L10n.t("view_mode.icons.title", "Папки")
        }
    }

    public var systemImage: String {
        switch self {
        case .table: return "list.bullet"
        case .brief: return "rectangle.split.3x1"
        case .icons: return "square.grid.2x2"
        }
    }

    public var tooltip: String {
        switch self {
        case .table: return L10n.t("view_mode.table.tooltip", "Табличный вид с колонками")
        case .brief: return L10n.t("view_mode.brief.tooltip", "Компактный список колонками")
        case .icons: return L10n.t("view_mode.icons.tooltip", "Крупные значки и папки")
        }
    }
}

/// Способ открытия анализатора дискового пространства.
public enum DiskAnalyzerDisplayMode: String, CaseIterable, Codable, Sendable {
    case bottomPanel
    case separateWindow

    public var displayName: String {
        switch self {
        case .bottomPanel:
            return L10n.t("settings.interface.analyzer_mode_bottom", "В нижней панели")
        case .separateWindow:
            return L10n.t("settings.interface.analyzer_mode_window", "В отдельном окне")
        }
    }
}
