import CoreModels
import SwiftUI

/// Нижняя панель функциональных клавиш F3–F9.
public struct WorkspaceFunctionKeyBar: View {
    public let scale: InterfaceScale
    public let onLister: () -> Void
    public let onEdit: () -> Void
    public let onCopy: () -> Void
    public let onMove: () -> Void
    public let onCreateDirectory: () -> Void
    public let onDelete: () -> Void
    public let onToggleTerminal: () -> Void

    @Environment(\.appTheme) private var appTheme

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
            ("F3", L10n.t("fkey.view", "Просмотр"), onLister),
            ("F4", L10n.t("fkey.edit", "Правка"), onEdit),
            ("F5", L10n.t("fkey.copy", "Копия"), onCopy),
            ("F6", L10n.t("fkey.move", "Перенос"), onMove),
            ("F7", L10n.t("fkey.mkdir", "Папка"), onCreateDirectory),
            ("F8", L10n.t("fkey.delete", "Удалить"), onDelete),
            ("F9", L10n.t("fkey.terminal", "Терминал"), onToggleTerminal)
        ]

        let pillFill = appTheme.isAdaptiveSystemDefault ? Color.primary.opacity(0.07) : appTheme.elevatedBackground.swiftUIColor
        let pillBorder = appTheme.isAdaptiveSystemDefault ? Color.primary.opacity(0.14) : appTheme.borderColor.swiftUIColor

        HStack(spacing: 6) {
            ForEach(keys, id: \.0) { shortcut, title, action in
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(shortcut)
                            .font(.system(size: max(10, scale.fontSize - 1), weight: .bold))
                            .foregroundStyle(appTheme.resolvedAccentColor)
                        Text(title)
                            .font(.system(size: max(10, scale.fontSize - 1)))
                            .foregroundStyle(appTheme.resolvedPrimaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(pillFill))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(pillBorder, lineWidth: 0.8))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .surfaceCard(isActive: false)
    }
}
