import CoreModels
import SwiftUI

/// Диалог выделения или снятия выделения файлов по маске.
public struct MaskSelectionSheetView: View {
    public let isSelecting: Bool
    @Binding public var pattern: String
    public let onCancel: () -> Void
    public let onApply: () -> Void

    @Environment(\.appTheme) private var appTheme

    public init(
        isSelecting: Bool,
        pattern: Binding<String>,
        onCancel: @escaping () -> Void,
        onApply: @escaping () -> Void
    ) {
        self.isSelecting = isSelecting
        self._pattern = pattern
        self.onCancel = onCancel
        self.onApply = onApply
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isSelecting ? L10n.t("sheet.mask.select_title", "Выделить по маске") : L10n.t("sheet.mask.deselect_title", "Снять выделение по маске"))
                .font(.headline)
                .foregroundStyle(appTheme.resolvedPrimaryText)
            TextField(L10n.t("sheet.mask.placeholder", "Например: *.txt; invoice_*"), text: $pattern)
                .themedSheetField(appTheme)
                .frame(width: 300)
                .onSubmit(onApply)
            HStack {
                Spacer()
                Button(L10n.t("common.cancel", "Отмена"), action: onCancel)
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("common.apply", "Применить"), action: onApply)
                    .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }
}
