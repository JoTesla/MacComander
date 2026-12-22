import CoreArchives
import CoreModels
import CoreNetwork
import Foundation

/// Расширение `OperationsCoordinator` для копирования `F5` между `.local`, `.archive` и `.remote`.
extension OperationsCoordinator {
    /// Возвращает `true`, если операция между панелями затрагивает `.archive` или `.remote` и обработана VFS-путём.
    func tryHandleVFSCopy(workspace: WorkspaceViewModel) -> Bool {
        let sourcePane = workspace.activePane
        let destPane = workspace.inactivePane
        let srcLoc = sourcePane.currentLocation
        let dstLoc = destPane.currentLocation

        let involvesVFS = Self.isNonLocal(srcLoc) || Self.isNonLocal(dstLoc)
        guard involvesVFS else { return false }

        let items = selectedOrCursorItems(in: sourcePane)
        guard !items.isEmpty else { return true }

        Task { [weak self] in
            guard let self else { return }
            await self.performVFSCopy(items: items, from: sourcePane, to: destPane, workspace: workspace)
        }
        return true
    }

    /// Выполняет фоновое копирование `copyOut` (`.archive`/`.remote` -> `.local`) или `copyIn` (`.local` -> `.archive`/`.remote`).
    public func performVFSCopy(
        items: [FileItem],
        from sourcePane: FilePaneViewModel,
        to destinationPane: FilePaneViewModel,
        workspace: WorkspaceViewModel
    ) async {
        let srcLoc = sourcePane.currentLocation
        let dstLoc = destinationPane.currentLocation
        let archiver = sourcePane.archiveProvider
        let netProvider = sourcePane.networkProvider ?? destinationPane.networkProvider

        let work = Task.detached(priority: .userInitiated) {
            for item in items where !item.isParentEntry {
                try Task.checkCancellation()
                switch (srcLoc, dstLoc) {
                case (.archive, .local(let destDir)):
                    try await archiver.copyOut(item: item, to: destDir, overwrite: false)
                case (.local, .archive(let archiveURL, let innerPath)):
                    guard case .local(let localURL) = item.location else { continue }
                    try await archiver.copyIn(
                        localSourceURL: localURL,
                        to: .archive(archiveURL: archiveURL, innerPath: innerPath)
                    )
                case (.remote, .local(let destDir)):
                    guard let netProvider else {
                        throw VFSError.connectionFailed(L10n.t("vfs.err_net_provider_uninit", "Сетевой провайдер не инициализирован"))
                    }
                    let targetFile = destDir.appendingPathComponent(item.name)
                    try await netProvider.copyOut(item: item, to: targetFile, overwrite: false)
                case (.local, .remote(let profileID, let remoteDir)):
                    guard let netProvider, case .local(let localURL) = item.location else { continue }
                    let base = remoteDir.hasSuffix("/") ? String(remoteDir.dropLast()) : remoteDir
                    let targetPath = "\(base)/\(item.name)"
                    try await netProvider.copyIn(
                        localURL: localURL,
                        to: .remote(profileID: profileID, path: targetPath),
                        overwrite: false
                    )
                default:
                    throw VFSError.unsupportedOperation(L10n.f("vfs.err_copy_unsupported", "Копирование между %@ и %@ не поддерживается", srcLoc.displayPath, dstLoc.displayPath))
                }
            }
        }

        do {
            try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            errorMessage = nil
            workspace.postNotification(L10n.f("vfs.copied_count", "Скопировано объектов (VFS): %d", items.filter { !$0.isParentEntry }.count))
            destinationPane.reload(preservingSelection: true)
        } catch is CancellationError {
            workspace.postNotification(L10n.t("vfs.op_cancelled", "Операция VFS отменена"))
        } catch {
            errorMessage = error.localizedDescription
            workspace.postNotification(L10n.f("vfs.error", "Ошибка VFS: %@", error.localizedDescription))
        }
    }

    private static func isNonLocal(_ location: VFSLocation) -> Bool {
        switch location {
        case .archive, .remote: return true
        case .local, .searchResults: return false
        }
    }
}
