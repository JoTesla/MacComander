import CoreModels
import CoreOperations
import SwiftUI

/// Модальные диалоги операций `F5`, `F6`, `F7`, `F8` и окна конфликта имён.
public struct OperationDialogsView: View {
    @ObservedObject var coordinator: OperationsCoordinator
    let dialog: OperationDialogKind
    @Environment(\.appTheme) private var appTheme

    public init(coordinator: OperationsCoordinator, dialog: OperationDialogKind) {
        self.coordinator = coordinator
        self.dialog = dialog
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch dialog {
            case .copy:
                copyOrMoveContent(isMove: false)
            case .move:
                copyOrMoveContent(isMove: true)
            case .createDirectory:
                createDirectoryContent
            case .delete(let permanent):
                deleteContent(permanent: permanent)
            }

            if let error = coordinator.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func copyOrMoveContent(isMove: Bool) -> some View {
        let title = isMove ? L10n.t("sheet.op.move_title", "Переместить (F6)") : L10n.t("sheet.op.copy_title", "Копировать (F5)")
        let actionTitle = isMove ? L10n.t("sheet.op.move", "Переместить") : L10n.t("sheet.op.copy", "Копировать")
        return Group {
            Text(title)
                .font(.headline)
            Text(L10n.f("sheet.op.items_count", "Объектов: %d", coordinator.targetItems.count))
                .font(.subheadline)
                .foregroundStyle(appTheme.resolvedSecondaryText)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("sheet.op.dest_path", "Путь назначения:"))
                    .font(.caption)
                TextField(L10n.t("sheet.op.dest_placeholder", "/путь/назначения"), text: $coordinator.destinationPath)
                    .themedSheetField(appTheme)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("sheet.op.mask_label", "Маска фильтра (например *.jpg; *.png):"))
                    .font(.caption)
                TextField("*.*", text: $coordinator.maskPattern)
                    .themedSheetField(appTheme)
            }

            HStack {
                Spacer()
                Button(L10n.t("common.cancel", "Отмена")) {
                    coordinator.dismissDialog()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Button(actionTitle) {
                    coordinator.confirmCopyOrMove(isMove: isMove)
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var createDirectoryContent: some View {
        Group {
            Text(L10n.t("sheet.op.mkdir_title", "Создать каталог (F7)"))
                .font(.headline)
            Text(L10n.t("sheet.op.mkdir_hint", "Можно указать вложенный путь, например: 2026/12/Project_A"))
                .font(.caption)
                .foregroundStyle(appTheme.resolvedSecondaryText)
            TextField(L10n.t("sheet.op.mkdir_placeholder", "Имя каталога"), text: $coordinator.directoryName)
                .themedSheetField(appTheme)
                .onSubmit {
                    coordinator.confirmCreateDirectory()
                }
            HStack {
                Spacer()
                Button(L10n.t("common.cancel", "Отмена")) {
                    coordinator.dismissDialog()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Button(L10n.t("sheet.op.create", "Создать")) {
                    coordinator.confirmCreateDirectory()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func deleteContent(permanent: Bool) -> some View {
        let title = coordinator.deleteTrashUnsupported
            ? L10n.t("sheet.op.delete_perm_short", "Удалить безвозвратно?")
            : (permanent ? L10n.t("sheet.op.delete_perm_title", "Удалить безвозвратно (Shift+F8)?") : L10n.t("sheet.op.delete_trash_title", "Переместить в Корзину (F8)?"))
        let buttonTitle = permanent ? L10n.t("analyzer.delete_permanently", "Удалить навсегда") : L10n.t("sheet.op.to_trash", "В Корзину")
        return Group {
            Text(title)
                .font(.headline)
                .foregroundStyle(permanent ? Color.red : appTheme.resolvedPrimaryText)
            if coordinator.deleteTrashUnsupported {
                Text(L10n.t("sheet.op.trash_unsupported_hint", "Сетевой или внешний том не поддерживает Корзину. Файлы будут удалены немедленно без возможности восстановления."))
                    .font(.caption)
                    .foregroundStyle(Color.orange)
            }
            Text(L10n.f("sheet.op.affected_count", "Будет затронуто объектов: %d", coordinator.targetItems.count))
                .font(.subheadline)
            if coordinator.targetItems.count <= 5 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(coordinator.targetItems) { item in
                        Text("• \(item.name)")
                            .font(.caption)
                            .foregroundStyle(appTheme.resolvedSecondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            HStack {
                Spacer()
                Button(L10n.t("common.cancel", "Отмена")) {
                    coordinator.dismissDialog()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Button(buttonTitle, role: .destructive) {
                    coordinator.confirmDelete(permanent: permanent)
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .destructive, theme: appTheme))
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Диалог разрешения конфликта имён с валидацией нового имени.
public struct ConflictResolutionSheet: View {
    @ObservedObject var coordinator: OperationsCoordinator
    let conflict: FileConflict
    @Environment(\.appTheme) private var appTheme

    public init(coordinator: OperationsCoordinator, conflict: FileConflict) {
        self.coordinator = coordinator
        self.conflict = conflict
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("sheet.conflict.title", "Файл уже существует"))
                .font(.headline)
            Text(conflict.destinationURL.lastPathComponent)
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 16) {
                metaBlock(title: L10n.t("sheet.conflict.source", "Источник"), size: conflict.sourceSize, date: conflict.sourceDate)
                ThemedSheetDivider(theme: appTheme).frame(height: 44)
                metaBlock(title: L10n.t("sheet.conflict.destination", "Назначение"), size: conflict.destinationSize, date: conflict.destinationDate)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("sheet.conflict.rename_prompt", "Переименовать копируемый файл:"))
                    .font(.caption)
                HStack {
                    TextField(L10n.t("sheet.conflict.new_name", "Новое имя"), text: $coordinator.renameConflictInput)
                        .themedSheetField(appTheme)
                    Button(L10n.t("sheet.rename.apply", "Переименовать")) {
                        coordinator.resolveConflict(.rename(coordinator.renameConflictInput))
                    }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                }
                if let err = coordinator.renameValidationError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            }

            HStack(spacing: 8) {
                Button(L10n.t("common.replace", "Заменить")) { coordinator.resolveConflict(.replace) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                Button(L10n.t("sheet.conflict.replace_all", "Заменить все")) { coordinator.resolveConflict(.replaceAll) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                Button(L10n.t("sheet.conflict.skip", "Пропустить")) { coordinator.resolveConflict(.skip) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Button(L10n.t("sheet.conflict.skip_all", "Пропустить все")) { coordinator.resolveConflict(.skipAll) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            }

            HStack {
                Button(L10n.t("sheet.conflict.overwrite_older", "Перезаписать только старые")) {
                    coordinator.resolveConflict(.overwriteOlder)
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Spacer()
                Button(L10n.t("common.cancel", "Отмена")) {
                    coordinator.cancelConflict()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func metaBlock(title: String, size: Int64, date: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold))
            Text(L10n.formatBytes(size))
                .font(.caption.monospacedDigit())
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(appTheme.resolvedSecondaryText)
        }
    }
}
