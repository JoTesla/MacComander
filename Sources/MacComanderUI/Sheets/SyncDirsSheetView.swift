import CoreModels
import CoreOperations
import SwiftUI

/// Окно двусторонней синхронизации каталогов.
public struct SyncDirsSheetView: View {
    @StateObject private var vm: SyncDirsViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var appTheme

    public init(leftRoot: URL, rightRoot: URL, onReloadBoth: @escaping () -> Void) {
        self._vm = StateObject(
            wrappedValue: SyncDirsViewModel(
                leftRoot: leftRoot,
                rightRoot: rightRoot,
                onReloadBoth: onReloadBoth
            )
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("sheet.sync.title", "Синхронизация каталогов"))
                    .font(.headline)
                Spacer()
                if vm.isBusy {
                    ProgressView().scaleEffect(0.7)
                }
                Text(vm.statusMessage)
                    .font(.caption)
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }

            HStack {
                Text(L10n.f("sheet.sync.left_path", "Слева: %@", vm.leftRoot.path)).font(.caption).lineLimit(1)
                Spacer()
                Text(L10n.f("sheet.sync.right_path", "Справа: %@", vm.rightRoot.path)).font(.caption).lineLimit(1)
            }
            .foregroundStyle(appTheme.resolvedSecondaryText)

            HStack(spacing: 8) {
                Toggle("->", isOn: $vm.showCopyToRight).toggleStyle(.button)
                Toggle("=", isOn: $vm.showEqual).toggleStyle(.button)
                Toggle("!=", isOn: $vm.showDifferent).toggleStyle(.button)
                Toggle("<-", isOn: $vm.showCopyToLeft).toggleStyle(.button)
                Spacer()
                Toggle(L10n.t("sheet.sync.by_content", "По содержимому"), isOn: $vm.compareByContent)
                Toggle(L10n.t("sheet.sync.include_hidden", "Скрытые"), isOn: $vm.includeHidden)
            }

            Table(vm.visibleEntries) {
                TableColumn(L10n.t("sheet.sync.col_file", "Файл")) { entry in
                    Text(entry.relativePath).lineLimit(1)
                }
                TableColumn(L10n.t("sheet.sync.col_size_left", "Размер (Л)")) { entry in
                    Text(entry.leftSize.map { "\($0)" } ?? "—").monospacedDigit()
                }
                TableColumn(L10n.t("sheet.sync.col_action", "Действие")) { entry in
                    Button(entry.selectedAction.symbol) {
                        vm.toggleAction(for: entry.id)
                    }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .foregroundStyle(actionColor(entry.selectedAction))
                }
                TableColumn(L10n.t("sheet.sync.col_size_right", "Размер (П)")) { entry in
                    Text(entry.rightSize.map { "\($0)" } ?? "—").monospacedDigit()
                }
            }
            .frame(minHeight: 260)
            .themedSheetSurface(appTheme)

            if let error = vm.errorMessage {
                Text(error).font(.caption).foregroundStyle(Color.red)
            }

            HStack {
                Button(L10n.t("sheet.sync.scan", "Сканировать")) {
                    Task { await vm.scan() }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(vm.isBusy)

                Button(L10n.t("sheet.sync.apply", "Синхронизировать")) {
                    Task { await vm.applySync() }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                .disabled(vm.isBusy || vm.visibleEntries.isEmpty)
                .keyboardShortcut(.defaultAction)

                Spacer()
                Button(L10n.t("common.close", "Закрыть")) { dismiss() }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 760, height: 500)
        .task {
            await vm.scan()
        }
    }

    private func actionColor(_ action: SyncStatus) -> Color {
        switch action {
        case .copyToRight: return .blue
        case .copyToLeft: return .green
        case .identical: return appTheme.resolvedSecondaryText
        case .different: return .orange
        case .conflict: return .red
        }
    }
}
