import CoreOperations
import SwiftUI

/// Модальные диалоги операций `F5`, `F6`, `F7`, `F8` и окна конфликта имён.
public struct OperationDialogsView: View {
    @ObservedObject var coordinator: OperationsCoordinator
    let dialog: OperationDialogKind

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
                .foregroundStyle(Color.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Путь назначения:")
                    .font(.caption)
                TextField("/путь/назначения", text: $coordinator.destinationPath)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Маска фильтра (например *.jpg; *.png):")
                    .font(.caption)
                TextField("*.*", text: $coordinator.maskPattern)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Отмена") {
                    coordinator.dismissDialog()
                }
                Button(actionTitle) {
                    coordinator.confirmCopyOrMove(isMove: isMove)
                }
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
                .foregroundStyle(Color.secondary)
            TextField("Имя каталога", text: $coordinator.directoryName)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    coordinator.confirmCreateDirectory()
                }
            HStack {
                Spacer()
                Button("Отмена") {
                    coordinator.dismissDialog()
                }
                Button("Создать") {
                    coordinator.confirmCreateDirectory()
                }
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
                .foregroundStyle(permanent ? Color.red : Color.primary)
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
                            .foregroundStyle(Color.secondary)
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
                Button(buttonTitle, role: .destructive) {
                    coordinator.confirmDelete(permanent: permanent)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Диалог разрешения конфликта имён с валидацией нового имени.
public struct ConflictResolutionSheet: View {
    @ObservedObject var coordinator: OperationsCoordinator
    let conflict: FileConflict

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
                Divider().frame(height: 44)
                metaBlock(title: "Назначение", size: conflict.destinationSize, date: conflict.destinationDate)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Переименовать копируемый файл:")
                    .font(.caption)
                HStack {
                    TextField("Новое имя", text: $coordinator.renameConflictInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Переименовать") {
                        coordinator.resolveConflict(.rename(coordinator.renameConflictInput))
                    }
                }
                if let err = coordinator.renameValidationError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            }

            HStack(spacing: 8) {
                Button("Заменить") { coordinator.resolveConflict(.replace) }
                Button("Заменить все") { coordinator.resolveConflict(.replaceAll) }
                Button("Пропустить") { coordinator.resolveConflict(.skip) }
                Button("Пропустить все") { coordinator.resolveConflict(.skipAll) }
            }

            HStack {
                Button("Перезаписать только старые") {
                    coordinator.resolveConflict(.overwriteOlder)
                }
                Spacer()
                Button("Отмена") {
                    coordinator.cancelConflict()
                }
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
                .foregroundStyle(Color.secondary)
        }
    }
}
