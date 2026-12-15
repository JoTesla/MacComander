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
        let title = isMove ? "Переместить (F6)" : "Копировать (F5)"
        let actionTitle = isMove ? "Переместить" : "Копировать"
        return Group {
            Text(title)
                .font(.headline)
            Text("Объектов: \(coordinator.targetItems.count)")
                .font(.subheadline)
                .foregroundStyle(appTheme.resolvedSecondaryText)

            VStack(alignment: .leading, spacing: 6) {
                Text("Путь назначения:")
                    .font(.caption)
                TextField("/путь/назначения", text: $coordinator.destinationPath)
                    .themedSheetField(appTheme)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Маска фильтра (например *.jpg; *.png):")
                    .font(.caption)
                TextField("*.*", text: $coordinator.maskPattern)
                    .themedSheetField(appTheme)
            }

            HStack {
                Spacer()
                Button("Отмена") {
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
            Text("Создать каталог (F7)")
                .font(.headline)
            Text("Можно указать вложенный путь, например: 2026/12/Project_A")
                .font(.caption)
                .foregroundStyle(appTheme.resolvedSecondaryText)
            TextField("Имя каталога", text: $coordinator.directoryName)
                .themedSheetField(appTheme)
                .onSubmit {
                    coordinator.confirmCreateDirectory()
                }
            HStack {
                Spacer()
                Button("Отмена") {
                    coordinator.dismissDialog()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Button("Создать") {
                    coordinator.confirmCreateDirectory()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func deleteContent(permanent: Bool) -> some View {
        let title = coordinator.deleteTrashUnsupported
            ? "Удалить безвозвратно?"
            : (permanent ? "Удалить безвозвратно (Shift+F8)?" : "Переместить в Корзину (F8)?")
        let buttonTitle = permanent ? "Удалить навсегда" : "В Корзину"
        return Group {
            Text(title)
                .font(.headline)
                .foregroundStyle(permanent ? Color.red : appTheme.resolvedPrimaryText)
            if coordinator.deleteTrashUnsupported {
                Text("Сетевой или внешний том не поддерживает Корзину. Файлы будут удалены немедленно без возможности восстановления.")
                    .font(.caption)
                    .foregroundStyle(Color.orange)
            }
            Text("Будет затронуто объектов: \(coordinator.targetItems.count)")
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
                Button("Отмена") {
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
            Text("Файл уже существует")
                .font(.headline)
            Text(conflict.destinationURL.lastPathComponent)
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 16) {
                metaBlock(title: "Источник", size: conflict.sourceSize, date: conflict.sourceDate)
                ThemedSheetDivider(theme: appTheme).frame(height: 44)
                metaBlock(title: "Назначение", size: conflict.destinationSize, date: conflict.destinationDate)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Переименовать копируемый файл:")
                    .font(.caption)
                HStack {
                    TextField("Новое имя", text: $coordinator.renameConflictInput)
                        .themedSheetField(appTheme)
                    Button("Переименовать") {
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
                Button("Заменить") { coordinator.resolveConflict(.replace) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                Button("Заменить все") { coordinator.resolveConflict(.replaceAll) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                Button("Пропустить") { coordinator.resolveConflict(.skip) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Button("Пропустить все") { coordinator.resolveConflict(.skipAll) }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            }

            HStack {
                Button("Перезаписать только старые") {
                    coordinator.resolveConflict(.overwriteOlder)
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Spacer()
                Button("Отмена") {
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
            Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                .font(.caption.monospacedDigit())
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(appTheme.resolvedSecondaryText)
        }
    }
}
