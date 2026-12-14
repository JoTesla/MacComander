import Foundation

/// Пресет масштабирования интерфейса MacCommander.
public enum InterfaceScale: String, CaseIterable, Codable, Sendable {
    case compact
    case standard
    case large
    case extraLarge

    /// Локализованное название пресета.
    public var displayName: String {
        switch self {
        case .compact:
            return "Компактный"
        case .standard:
            return "Стандартный"
        case .large:
            return "Крупный"
        case .extraLarge:
            return "Очень крупный"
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
        case .compact: return "Компакт"
        case .standard: return "Стандарт"
        case .large: return "Крупный"
        case .extraLarge: return "Экстра"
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
        case .table: return "Таблица"
        case .brief: return "Список"
        case .icons: return "Папки"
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
        case .table: return "Табличный вид с колонками"
        case .brief: return "Компактный список колонками"
        case .icons: return "Крупные значки и папки"
        }
    }
}
