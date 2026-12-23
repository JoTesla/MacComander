import CoreModels
import Foundation

/// Действия с настраиваемыми горячими клавишами (без `Cmd+,` — настройки всегда системные).
public enum ShortcutAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case newTab
    case closeTab
    case duplicateTab
    case scrollToTop
    case scrollToBottom
    case pageUp
    case pageDown
    case selectLeftDrive
    case selectRightDrive
    case activateLeftPanel
    case activateRightPanel
    case equalizePanels
    case openCursorInRightPanel
    case openCursorInLeftPanel
    case toggleHiddenFiles
    case toggleFullScreen
    case toggleTerminal
    case newTerminalTab
    case connectServer
    case advancedSearch
    case quickFilter
    case quickView
    case quickLook
    case multiRename
    case zoomIn
    case zoomOut
    case zoomReset
    case quitApp

    public var id: String { rawValue }

    public var category: ShortcutCategory {
        switch self {
        case .newTab, .closeTab, .duplicateTab: return .tabs
        case .scrollToTop, .scrollToBottom, .pageUp, .pageDown: return .navigation
        case .selectLeftDrive, .selectRightDrive: return .drives
        case .activateLeftPanel, .activateRightPanel, .equalizePanels,
             .openCursorInRightPanel, .openCursorInLeftPanel, .toggleHiddenFiles, .toggleFullScreen:
            return .panels
        case .toggleTerminal, .newTerminalTab: return .terminal
        case .connectServer, .advancedSearch, .quickFilter,
             .quickView, .quickLook, .multiRename:
            return .tools
        case .zoomIn, .zoomOut, .zoomReset, .quitApp: return .scale
        }
    }

    public var allowsModifierlessSpecialKey: Bool { category == .navigation || self == .toggleFullScreen }

    public static func actions(in category: ShortcutCategory) -> [ShortcutAction] {
        allCases.filter { $0.category == category }
    }

    public var title: String {
        switch self {
        case .newTab: return L10n.t("pane.tab.new", "Новая вкладка")
        case .closeTab: return L10n.t("pane.tab.close", "Закрыть вкладку")
        case .duplicateTab: return L10n.t("pane.tab.duplicate", "Дублировать вкладку")
        case .scrollToTop: return L10n.t("shortcuts.act.top", "В начало списка")
        case .scrollToBottom: return L10n.t("shortcuts.act.bottom", "В конец списка")
        case .pageUp: return L10n.t("shortcuts.act.page_up", "Страница вверх")
        case .pageDown: return L10n.t("shortcuts.act.page_down", "Страница вниз")
        case .selectLeftDrive: return L10n.t("shortcuts.act.left_drive", "Выбор диска для левой панели")
        case .selectRightDrive: return L10n.t("shortcuts.act.right_drive", "Выбор диска для правой панели")
        case .activateLeftPanel: return L10n.t("shortcuts.act.activate_left", "Активировать левую панель")
        case .activateRightPanel: return L10n.t("shortcuts.act.activate_right", "Активировать правую панель")
        case .equalizePanels: return L10n.t("shortcuts.act.equalize_panels", "Синхронизировать путь (открыть в соседней панели)")
        case .openCursorInRightPanel: return L10n.t("shortcuts.act.open_in_right", "Открыть курсор в правой панели")
        case .openCursorInLeftPanel: return L10n.t("shortcuts.act.open_in_left", "Открыть курсор в левой панели")
        case .toggleHiddenFiles: return L10n.t("shortcuts.act.toggle_hidden", "Показать/скрыть скрытые файлы")
        case .toggleFullScreen: return L10n.t("shortcuts.act.toggle_full_screen", "Полноэкранный режим")
        case .toggleTerminal: return L10n.t("shortcuts.act.toggle_terminal", "Показать/скрыть терминал")
        case .newTerminalTab: return L10n.t("shortcuts.act.new_terminal_tab", "Новая вкладка терминала")
        case .connectServer: return L10n.t("shortcuts.act.connect_server", "Подключиться к серверу")
        case .advancedSearch: return L10n.t("shortcuts.act.advanced_search", "Расширенный поиск")
        case .quickFilter: return L10n.t("shortcuts.act.quick_filter", "Быстрый фильтр")
        case .quickView: return L10n.t("shortcuts.act.quick_view", "Быстрый просмотр (Quick View)")
        case .quickLook: return L10n.t("shortcuts.act.quick_look", "QuickLook")
        case .multiRename: return L10n.t("shortcuts.act.multi_rename", "Групповое переименование")
        case .zoomIn: return L10n.t("shortcuts.act.zoom_in", "Увеличить масштаб")
        case .zoomOut: return L10n.t("shortcuts.act.zoom_out", "Уменьшить масштаб")
        case .zoomReset: return L10n.t("shortcuts.act.zoom_reset", "Стандартный масштаб")
        case .quitApp: return L10n.t("shortcuts.act.quit_app", "Выход из MacComander")
        }
    }

    public var defaultShortcut: KeyShortcutSpec {
        switch self {
        case .newTab: return KeyShortcutSpec(key: "t", command: true)
        case .closeTab: return KeyShortcutSpec(key: "w", command: true)
        case .duplicateTab: return KeyShortcutSpec(key: "d", command: true)
        case .scrollToTop: return KeyShortcutSpec(key: "home", command: false)
        case .scrollToBottom: return KeyShortcutSpec(key: "end", command: false)
        case .pageUp: return KeyShortcutSpec(key: "pageup", command: false)
        case .pageDown: return KeyShortcutSpec(key: "pagedown", command: false)
        case .selectLeftDrive: return KeyShortcutSpec(key: "f1", command: false, control: true)
        case .selectRightDrive: return KeyShortcutSpec(key: "f2", command: false, control: true)
        case .activateLeftPanel: return KeyShortcutSpec(key: "1", command: true)
        case .activateRightPanel: return KeyShortcutSpec(key: "2", command: true)
        case .equalizePanels: return KeyShortcutSpec(key: "e", command: true)
        case .openCursorInRightPanel: return KeyShortcutSpec(key: "right", command: true)
        case .openCursorInLeftPanel: return KeyShortcutSpec(key: "left", command: true)
        case .toggleHiddenFiles: return KeyShortcutSpec(key: ".", command: true)
        case .toggleFullScreen: return KeyShortcutSpec(key: "f", command: true, control: true)
        case .toggleTerminal: return KeyShortcutSpec(key: "o", command: false, control: true)
        case .newTerminalTab: return KeyShortcutSpec(key: "t", command: true, option: true)
        case .connectServer: return KeyShortcutSpec(key: "k", command: true)
        case .advancedSearch: return KeyShortcutSpec(key: "f", command: true)
        case .quickFilter: return KeyShortcutSpec(key: "s", command: true)
        case .quickView: return KeyShortcutSpec(key: "q", command: true)
        case .quickLook: return KeyShortcutSpec(key: "y", command: true)
        case .multiRename: return KeyShortcutSpec(key: "m", command: true)
        case .zoomIn: return KeyShortcutSpec(key: "+", command: true)
        case .zoomOut: return KeyShortcutSpec(key: "-", command: true)
        case .zoomReset: return KeyShortcutSpec(key: "0", command: true)
        case .quitApp: return KeyShortcutSpec(key: "q", command: true, option: true)
        }
    }
}

/// Элемент справочного раздела встроенных (фиксированных) горячих клавиш.
public struct BuiltInShortcutItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let shortcut: String

    public init(id: String, title: String, shortcut: String) {
        self.id = id
        self.title = title
        self.shortcut = shortcut
    }
}

/// Группа встроенных горячих клавиш для отображения в настройках.
public struct BuiltInShortcutGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let items: [BuiltInShortcutItem]

    public init(id: String, title: String, items: [BuiltInShortcutItem]) {
        self.id = id
        self.title = title
        self.items = items
    }

    /// Динамический список групп с актуальной локализацией (без `Cmd+,`).
    public static var allGroups: [BuiltInShortcutGroup] {
        [
            BuiltInShortcutGroup(
                id: "operations",
                title: L10n.t("shortcuts.builtin.cat.operations", "Операции с файлами"),
                items: [
                    BuiltInShortcutItem(id: "f3", title: L10n.t("shortcuts.builtin.lister", "Просмотр файла (Lister)"), shortcut: "F3"),
                    BuiltInShortcutItem(id: "f4", title: L10n.t("shortcuts.builtin.edit", "Правка во внешнем редакторе"), shortcut: "F4"),
                    BuiltInShortcutItem(id: "f5", title: L10n.t("shortcuts.builtin.copy", "Копирование"), shortcut: "F5"),
                    BuiltInShortcutItem(id: "f6", title: L10n.t("shortcuts.builtin.move", "Перемещение"), shortcut: "F6"),
                    BuiltInShortcutItem(id: "shift_f6", title: L10n.t("shortcuts.builtin.rename", "Переименование"), shortcut: "⇧F6"),
                    BuiltInShortcutItem(id: "f7", title: L10n.t("shortcuts.builtin.mkdir", "Создать папку"), shortcut: "F7"),
                    BuiltInShortcutItem(id: "f8", title: L10n.t("shortcuts.builtin.trash", "Переместить в корзину"), shortcut: "F8 / ⌘⌫"),
                    BuiltInShortcutItem(id: "shift_f8", title: L10n.t("shortcuts.builtin.delete_perm", "Удалить безвозвратно"), shortcut: "⇧F8"),
                    BuiltInShortcutItem(id: "f9", title: L10n.t("shortcuts.builtin.terminal", "Встроенный терминал"), shortcut: "F9"),
                    BuiltInShortcutItem(id: "shift_f2", title: L10n.t("shortcuts.builtin.compare_dirs", "Сравнить каталоги"), shortcut: "⇧F2")
                ]
            ),
            BuiltInShortcutGroup(
                id: "panels_tabs",
                title: L10n.t("shortcuts.builtin.cat.panels_tabs", "Панели, вкладки и навигация"),
                items: [
                    BuiltInShortcutItem(id: "tab", title: L10n.t("shortcuts.builtin.switch_panel", "Переключить панель"), shortcut: "Tab"),
                    BuiltInShortcutItem(id: "ctrl_tab", title: L10n.t("shortcuts.builtin.next_tab", "Следующая вкладка"), shortcut: "⌃Tab"),
                    BuiltInShortcutItem(id: "ctrl_shift_tab", title: L10n.t("shortcuts.builtin.prev_tab", "Предыдущая вкладка"), shortcut: "⌃⇧Tab"),
                    BuiltInShortcutItem(id: "return", title: L10n.t("shortcuts.builtin.open_entry", "Открыть папку или файл"), shortcut: "Return"),
                    BuiltInShortcutItem(id: "backspace", title: L10n.t("shortcuts.builtin.go_up", "Перейти на уровень выше"), shortcut: "Backspace"),
                    BuiltInShortcutItem(id: "escape", title: L10n.t("shortcuts.builtin.escape", "Сбросить фильтр / отмена"), shortcut: "Esc")
                ]
            ),
            BuiltInShortcutGroup(
                id: "selection",
                title: L10n.t("shortcuts.builtin.cat.selection", "Выделение"),
                items: [
                    BuiltInShortcutItem(id: "cmd_a", title: L10n.t("shortcuts.builtin.select_all", "Выделить все"), shortcut: "⌘A"),
                    BuiltInShortcutItem(id: "space_insert", title: L10n.t("shortcuts.builtin.toggle_select", "Выделить или снять выделение"), shortcut: "Space / Insert"),
                    BuiltInShortcutItem(id: "shift_space", title: L10n.t("shortcuts.builtin.quick_look_space", "QuickLook"), shortcut: "⇧Space"),
                    BuiltInShortcutItem(id: "num_plus", title: L10n.t("shortcuts.builtin.select_mask", "Выделить по маске"), shortcut: "Num +"),
                    BuiltInShortcutItem(id: "num_minus", title: L10n.t("shortcuts.builtin.deselect_mask", "Снять выделение по маске"), shortcut: "Num -"),
                    BuiltInShortcutItem(id: "num_mul", title: L10n.t("shortcuts.builtin.invert_selection", "Инвертировать выделение"), shortcut: "Num *")
                ]
            ),
            BuiltInShortcutGroup(
                id: "terminal",
                title: L10n.t("shortcuts.builtin.cat.terminal", "Встроенный терминал"),
                items: [
                    BuiltInShortcutItem(id: "term_tab", title: L10n.t("shortcuts.builtin.term_completion", "Автодополнение"), shortcut: "Tab / ⇧Tab"),
                    BuiltInShortcutItem(id: "term_ctrl_c", title: L10n.t("shortcuts.builtin.term_interrupt", "Прервать команду"), shortcut: "⌃C"),
                    BuiltInShortcutItem(id: "term_ctrl_l", title: L10n.t("shortcuts.builtin.term_clear", "Очистить экран"), shortcut: "⌃L"),
                    BuiltInShortcutItem(id: "term_ctrl_u", title: L10n.t("shortcuts.builtin.term_clear_line", "Очистить строку ввода"), shortcut: "⌃U"),
                    BuiltInShortcutItem(id: "term_ctrl_d", title: L10n.t("shortcuts.builtin.term_eof", "Завершить ввод (EOF)"), shortcut: "⌃D")
                ]
            )
        ]
    }
}
