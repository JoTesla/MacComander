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
        case .view: return L10n.t("toolbar.category.view", "Вид")
        case .navigation: return L10n.t("toolbar.category.navigation", "Навигация")
        case .tools: return L10n.t("toolbar.category.tools", "Инструменты")
        case .network: return L10n.t("toolbar.category.network", "Сеть")
        case .system: return L10n.t("toolbar.category.system", "Система")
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
        case .showHidden: return L10n.t("toolbar.item.show_hidden.title", "Скрытые")
        case .syncPanels: return L10n.t("toolbar.item.sync_panels.title", "Синхр. путь")
        case .folderSizes: return L10n.t("toolbar.item.folder_sizes.title", "Размеры")
        case .autoFolderSizes: return L10n.t("toolbar.item.auto_folder_sizes.title", "Авторазмеры")
        case .multiRename: return L10n.t("toolbar.item.multi_rename.title", "Имена")
        case .compareFiles: return L10n.t("toolbar.item.compare_files.title", "Сравнить")
        case .syncDirs: return L10n.t("toolbar.item.sync_dirs.title", "Синхр.")
        case .checksums: return L10n.t("toolbar.item.checksums.title", "Хэши")
        case .diskAnalyzer: return L10n.t("toolbar.item.disk_analyzer.title", "Диск")
        case .network: return L10n.t("toolbar.item.network.title", "Сеть")
        case .search: return L10n.t("toolbar.item.search.title", "Поиск")
        case .terminal: return L10n.t("toolbar.item.terminal.title", "Терминал")
        case .settings: return L10n.t("toolbar.item.settings.title", "Настройки")
        }
    }

    /// Иконка SF Symbol для неактивного состояния.
    public var symbolName: String {
        switch self {
        case .showHidden:
            return "eye.slash"
        case .syncPanels:
            return "arrow.left.arrow.right.square"
        case .folderSizes:
            return "chart.bar.xaxis"
        case .autoFolderSizes:
            return "chart.bar.doc.horizontal"
        case .multiRename:
            return "pencil.and.outline"
        case .compareFiles:
            return "rectangle.split.2x1"
        case .syncDirs:
            return "arrow.triangle.2.circlepath"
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
        case .showHidden: return L10n.t("toolbar.item.show_hidden.tooltip", "Скрытые файлы (Cmd+.)")
        case .syncPanels: return L10n.t("toolbar.item.sync_panels.tooltip", "Синхронизировать путь: открыть текущую папку в соседней панели (Cmd+E)")
        case .folderSizes: return L10n.t("toolbar.item.folder_sizes.tooltip", "Подсчитать размеры всех папок (Alt+Shift+Enter)")
        case .autoFolderSizes: return L10n.t("toolbar.item.auto_folder_sizes.tooltip", "Автоматически подсчитывать размеры папок при открытии")
        case .multiRename: return L10n.t("toolbar.item.multi_rename.tooltip", "Групповое переименование (Cmd+M)")
        case .compareFiles: return L10n.t("toolbar.item.compare_files.tooltip", "Сравнить каталоги (Shift+F2) или 2 файла по содержимому")
        case .syncDirs: return L10n.t("toolbar.item.sync_dirs.tooltip", "Сравнить и синхронизировать папки слева и справа")
        case .checksums: return L10n.t("toolbar.item.checksums.tooltip", "Контрольные суммы (SHA256 / MD5 / CRC32)")
        case .diskAnalyzer: return L10n.t("toolbar.item.disk_analyzer.tooltip", "Анализатор дискового пространства")
        case .network: return L10n.t("toolbar.item.network.tooltip", "Удалённые подключения (Cmd+K)")
        case .search: return L10n.t("toolbar.item.search.tooltip", "Расширенный поиск (Cmd+F / Alt+F7)")
        case .terminal: return L10n.t("toolbar.item.terminal.tooltip", "Терминал (Ctrl+O / F9)")
        case .settings: return L10n.t("toolbar.item.settings.tooltip", "Настройки (⌘,)")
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
