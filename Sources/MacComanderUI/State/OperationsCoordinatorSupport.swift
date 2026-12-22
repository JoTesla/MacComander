import CoreFileSystem
import CoreModels
import Foundation

/// Тип открытого диалога файловой операции.
public enum OperationDialogKind: Equatable, Sendable {
    case copy
    case move
    case createDirectory
    case delete(permanent: Bool)
}

extension OperationsCoordinator {
    /// Проверяет корректность нового имени файла (запрещает пустое имя, `/`, `\`, `.`, `..` и дубль).
    public static func validateRenameName(_ raw: String, originalName: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return L10n.t("op.err_empty_name", "Имя не может быть пустым")
        }
        if trimmed == "." || trimmed == ".." {
            return L10n.f("op.err_invalid_name", "Недопустимое имя: %@", trimmed)
        }
        if trimmed.contains("/") || trimmed.contains("\\") {
            return L10n.t("op.err_name_separators", "Имя не должно содержать разделители пути")
        }
        if trimmed == originalName {
            return L10n.t("op.err_same_name", "Новое имя совпадает с исходным")
        }
        return nil
    }

    /// Выбирает строку для возврата курсора после удаления `F8`/`Shift+F8`.
    public static func nextCursorIDAfterDeleting(
        items: [FileItem],
        deletedIDs: Set<FileItem.ID>
    ) -> FileItem.ID? {
        let remaining = items.filter { !deletedIDs.contains($0.id) }
        guard !remaining.isEmpty else { return nil }
        guard let firstDeletedIndex = items.firstIndex(where: { deletedIDs.contains($0.id) }) else {
            return remaining.first(where: { !$0.isParentEntry })?.id ?? remaining.first?.id
        }
        let nextCandidates = items.dropFirst(firstDeletedIndex).filter {
            !deletedIDs.contains($0.id) && !$0.isParentEntry
        }
        if let after = nextCandidates.first {
            return after.id
        }
        let prevCandidates = items.prefix(firstDeletedIndex).filter {
            !deletedIDs.contains($0.id) && !$0.isParentEntry
        }
        if let before = prevCandidates.last {
            return before.id
        }
        return remaining.first?.id
    }

    /// Проверяет, находится ли путь на примонтированном сетевом томе.
    public static func isOnNetworkVolume(_ url: URL, volumes: [VolumeEntry]) -> Bool {
        let targetPath = url.standardizedFileURL.path
        for volume in volumes where volume.kind == .network {
            let rootPath = volume.url.standardizedFileURL.path
            if targetPath == rootPath || targetPath.hasPrefix(rootPath == "/" ? "/" : rootPath + "/") {
                return true
            }
        }
        return false
    }

    func beginWatcherThrottling(workspace: WorkspaceViewModel) {
        activeOperationCount += 1
        if activeOperationCount == 1 {
            workspace.leftPane.setWatcherDebounceInterval(0.85)
            workspace.rightPane.setWatcherDebounceInterval(0.85)
        }
    }

    func endWatcherThrottling(workspace: WorkspaceViewModel) {
        activeOperationCount = max(0, activeOperationCount - 1)
        if activeOperationCount == 0 {
            workspace.leftPane.setWatcherDebounceInterval(0.12)
            workspace.rightPane.setWatcherDebounceInterval(0.12)
        }
    }
}
