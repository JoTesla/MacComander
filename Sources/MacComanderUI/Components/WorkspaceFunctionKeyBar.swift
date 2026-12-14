import CoreModels
import SwiftUI

/// Нижняя панель функциональных клавиш F3–F9 в стиле Total Commander.
public struct WorkspaceFunctionKeyBar: View {
    public let scale: InterfaceScale
    public let onLister: () -> Void
    public let onEdit: () -> Void
    public let onCopy: () -> Void
    public let onMove: () -> Void
    public let onCreateDirectory: () -> Void
    public let onDelete: () -> Void
    public let onToggleTerminal: () -> Void

    public init(
        scale: InterfaceScale,
        onLister: @escaping () -> Void,
        onEdit: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onMove: @escaping () -> Void,
        onCreateDirectory: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onToggleTerminal: @escaping () -> Void
    ) {
        self.scale = scale
        self.onLister = onLister
        self.onEdit = onEdit
        self.onCopy = onCopy
        self.onMove = onMove
        self.onCreateDirectory = onCreateDirectory
        self.onDelete = onDelete
        self.onToggleTerminal = onToggleTerminal
    }

    public var body: some View {
        let keys: [(String, String, () -> Void)] = [
            ("F3", "Просмотр", onLister),
            ("F4", "Правка", onEdit),
            ("F5", "Копия", onCopy),
            ("F6", "Перенос", onMove),
            ("F7", "Папка", onCreateDirectory),
            ("F8", "Удалить", onDelete),
            ("F9", "Терминал", onToggleTerminal)
        ]

        HStack(spacing: 6) {
            ForEach(keys, id: \.0) { shortcut, title, action in
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(shortcut)
                            .font(.system(size: max(10, scale.fontSize - 1), weight: .bold))
                            .foregroundStyle(Color.accentColor)
                        Text(title)
                            .font(.system(size: max(10, scale.fontSize - 1)))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .pearCard(isActive: false)
    }
}
