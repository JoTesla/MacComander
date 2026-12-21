import Foundation

/// Поведение правой кнопки мыши в файловых панелях.
public enum RightClickMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case contextMenu
    case selectFiles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .contextMenu:
            return L10n.t("right_click.context_menu", "Контекстное меню")
        case .selectFiles:
            return L10n.t("right_click.select_files", "Выделение файлов (удержание — меню)")
        }
    }
}
