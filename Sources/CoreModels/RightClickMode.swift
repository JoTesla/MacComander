import Foundation

/// Поведение правой кнопки мыши в файловых панелях.
public enum RightClickMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case contextMenu
    case selectFiles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .contextMenu:
            return "Контекстное меню"
        case .selectFiles:
            return "Выделение файлов (удержание — меню)"
        }
    }
}
