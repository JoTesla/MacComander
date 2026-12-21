import Foundation

/// Категория кнопки верхнего тулбара для группировки и фильтрации в настройках.
public enum ToolbarItemCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case view
    case navigation
    case tools
    case network
    case system

    public var id: String { rawValue }

    /// Локализованное название категории.
    public var title: String {
        switch self {
        case .view:
            return "Вид"
        case .navigation:
            return "Навигация"
        case .tools:
            return "Инструменты"
        case .network:
            return "Сеть"
        case .system:
            return "Система"
        }
    }
}

/// Единый реестр действий (кнопок) верхнего тулбара MacComander.
public enum ToolbarItemID: String, CaseIterable, Identifiable, Codable, Sendable {
    case showHidden
    case syncPanels
    case folderSizes
    case autoFolderSizes
    case multiRename
    case compareFiles
    case syncDirs
    case checksums
    case diskAnalyzer
    case network
    case search
    case terminal
    case settings

    public var id: String { rawValue }

    /// Короткая подпись кнопки в тулбаре и заголовок в списке настроек.
    public var title: String {
        switch self {
        case .showHidden:
            return "Скрытые"
        case .syncPanels:
            return "Уравнять"
        case .folderSizes:
            return "Размеры"
        case .autoFolderSizes:
            return "Авторазмеры"
        case .multiRename:
            return "Имена"
        case .compareFiles:
            return "Сравнить"
        case .syncDirs:
            return "Синхр."
        case .checksums:
            return "Хэши"
        case .diskAnalyzer:
            return "Анализ"
        case .network:
            return "Сеть"
        case .search:
            return "Поиск"
        case .terminal:
            return "Терминал"
        case .settings:
            return "Настройки"
        }
    }

    /// Иконка SF Symbol для неактивного состояния.
    public var symbolName: String {
        switch self {
        case .showHidden:
            return "eye.slash"
        case .syncPanels:
            return "equal.square"
        case .folderSizes:
            return "chart.bar.xaxis"
        case .autoFolderSizes:
            return "chart.bar.doc.horizontal"
        case .multiRename:
            return "pencil.and.outline"
        case .compareFiles:
            return "rectangle.split.2x1"
        case .syncDirs:
            return "arrow.triangle.2.circlepath.doc.on.clipboard"
        case .checksums:
            return "checkmark.shield"
        case .diskAnalyzer:
            return "chart.pie"
        case .network:
            return "network"
        case .search:
            return "magnifyingglass"
        case .terminal:
            return "terminal"
        case .settings:
            return "gearshape"
        }
    }

    /// Иконка SF Symbol для активного состояния (совпадает с обычной, если нет отдельного варианта).
    public var activeSymbolName: String {
        switch self {
        case .showHidden:
            return "eye.fill"
        default:
            return symbolName
        }
    }

    /// Короткая подсказка (tooltip) и описание действия в настройках.
    public var tooltip: String {
        switch self {
        case .showHidden:
            return "Скрытые файлы (Cmd+.)"
        case .syncPanels:
            return "Уравнять панели (Cmd+E)"
        case .folderSizes:
            return "Подсчитать размеры всех папок (Alt+Shift+Enter)"
        case .autoFolderSizes:
            return "Автоматически подсчитывать размеры папок при открытии"
        case .multiRename:
            return "Групповое переименование (Cmd+M)"
        case .compareFiles:
            return "Сравнить каталоги (Shift+F2) или 2 файла по содержимому"
        case .syncDirs:
            return "Синхронизация каталогов"
        case .checksums:
            return "Контрольные суммы (SHA256 / MD5 / CRC32)"
        case .diskAnalyzer:
            return "Анализатор дискового пространства (Sunburst)"
        case .network:
            return "Удалённые подключения (Cmd+K)"
        case .search:
            return "Расширенный поиск (Cmd+F / Alt+F7)"
        case .terminal:
            return "Терминал (Ctrl+O / F9)"
        case .settings:
            return "Настройки (⌘,)"
        }
    }

    /// Категория кнопки в окне настроек.
    public var category: ToolbarItemCategory {
        switch self {
        case .showHidden:
            return .view
        case .syncPanels, .search:
            return .navigation
        case .folderSizes, .autoFolderSizes, .multiRename, .compareFiles, .syncDirs, .checksums, .diskAnalyzer, .terminal:
            return .tools
        case .network:
            return .network
        case .settings:
            return .system
        }
    }

    /// Включена ли кнопка в верхнем тулбаре по умолчанию.
    public var isEnabledByDefault: Bool {
        switch self {
        case .autoFolderSizes:
            return false
        default:
            return true
        }
    }

    /// Набор кнопок, отображаемых по умолчанию при отсутствии сохранённой конфигурации.
    public static var defaultEnabledItems: [ToolbarItemID] {
        allCases.filter(\.isEnabledByDefault)
    }
}
