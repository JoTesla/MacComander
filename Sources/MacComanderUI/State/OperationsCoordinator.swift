import CoreModels
import CoreOperations
import Foundation

/// Координатор UI-диалогов, очереди фоновых операций, конфликтов и перетаскивания.
@MainActor
public final class OperationsCoordinator: ObservableObject {
    public let progressStore: OperationProgressStore
    public let queueManager: OperationQueueManager

    @Published public var activeDialog: OperationDialogKind?
    @Published public var destinationPath: String = ""
    @Published public var maskPattern: String = "*.*"
    @Published public var directoryName: String = ""
    @Published public var targetItems: [FileItem] = []
    @Published public var activeConflict: FileConflict?
    @Published public var renameConflictInput: String = ""
    @Published public var renameValidationError: String?
    @Published public var errorMessage: String?
    @Published public var deleteTrashUnsupported: Bool = false

    private weak var workspace: WorkspaceViewModel?
    private var conflictContinuation: CheckedContinuation<ConflictAction, Error>?
    var activeOperationCount: Int = 0

    public init(
        workspace: WorkspaceViewModel? = nil,
        progressStore: OperationProgressStore = OperationProgressStore()
    ) {
        self.workspace = workspace
        self.progressStore = progressStore
        self.queueManager = OperationQueueManager(store: progressStore)
    }

    public func attach(workspace: WorkspaceViewModel) {
        self.workspace = workspace
    }

    // MARK: - Открытие диалогов F5..F8

    public func requestCopy() {
        guard let workspace else { return }
        if tryHandleVFSCopy(workspace: workspace) { return }
        let items = selectedOrCursorItems(in: workspace.activePane)
        guard !items.isEmpty else { return }
        targetItems = items
        destinationPath = workspace.inactivePane.currentURL.path
        maskPattern = "*.*"
        errorMessage = nil
        activeDialog = .copy
    }

    public func requestMove() {
        guard let workspace else { return }
        let items = selectedOrCursorItems(in: workspace.activePane)
        guard !items.isEmpty else { return }
        targetItems = items
        destinationPath = workspace.inactivePane.currentURL.path
        maskPattern = "*.*"
        errorMessage = nil
        activeDialog = .move
    }

    public func requestCreateDirectory() {
        directoryName = ""
        errorMessage = nil
        activeDialog = .createDirectory
    }

    public func requestDelete(permanent: Bool) {
        guard let workspace else { return }
        let items = selectedOrCursorItems(in: workspace.activePane)
        guard !items.isEmpty else { return }
        let urls = localURLs(from: items)
        let needsPermanentFallback = !permanent && urls.contains { Self.isOnNetworkVolume($0, volumes: workspace.volumes) }
        targetItems = items
        errorMessage = nil
        deleteTrashUnsupported = needsPermanentFallback
        activeDialog = .delete(permanent: permanent || needsPermanentFallback)
    }

    public func dismissDialog() {
        activeDialog = nil
        targetItems = []
        deleteTrashUnsupported = false
    }

    // MARK: - Выполнение операций в фоне через очередь

    public func confirmCopyOrMove(isMove: Bool) {
        guard let workspace else { return }
        let sources = localURLs(from: targetItems)
        guard !sources.isEmpty else { return }
        let expanded = (destinationPath as NSString).expandingTildeInPath
        let destinationURL = URL(fileURLWithPath: expanded).standardizedFileURL
        let mask = (maskPattern == "*.*" || maskPattern == "*") ? nil : maskPattern
        let title = isMove ? L10n.f("op.move_title", "Перемещение (%d)", sources.count) : L10n.f("op.copy_title", "Копирование (%d)", sources.count)

        let request = FileOperationRequest(
            kind: isMove ? .move : .copy,
            title: title,
            sources: sources,
            destinationDirectory: destinationURL,
            mask: mask
        )
        dismissDialog()
        enqueueAndRefresh(request, workspace: workspace)
    }

    public func confirmCreateDirectory() {
        guard let workspace else { return }
        let name = directoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = L10n.t("op.enter_dir_name", "Введите имя каталога")
            return
        }
        let parentURL = workspace.activePane.currentURL
        let worker = FileOperationsWorker()
        do {
            _ = try worker.createDirectory(named: name, in: parentURL)
            dismissDialog()
            workspace.activePane.reload(preservingSelection: true)
            workspace.postNotification(L10n.f("op.dir_created", "Создан каталог: %@", name))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Ставит удаление в фоновую очередь и гарантированно перечитывает панель по завершении.
    public func confirmDelete(permanent: Bool) {
        guard let workspace else { return }
        let pane = workspace.activePane
        let itemsToDelete = targetItems
        let urls = localURLs(from: itemsToDelete)
        guard !urls.isEmpty else { return }
        let deletedIDs = Set(itemsToDelete.map(\.id))
        let nextCursor = Self.nextCursorIDAfterDeleting(items: pane.items, deletedIDs: deletedIDs)

        let request = FileOperationRequest(
            kind: permanent ? .delete : .trash,
            title: permanent ? L10n.f("op.delete_title", "Удаление (%d)", urls.count) : L10n.f("op.trash_title", "В Корзину (%d)", urls.count),
            sources: urls
        )
        dismissDialog()

        Task { [weak self] in
            guard let self else { return }
            self.beginWatcherThrottling(workspace: workspace)
            defer { self.endWatcherThrottling(workspace: workspace) }
            let opID = await self.queueManager.enqueue(request)
            let status = await self.queueManager.waitForOperation(id: opID)
            switch status {
            case .completed:
                pane.cursorID = nextCursor
                pane.selectedIDs.subtract(deletedIDs)
                pane.reload(preservingSelection: true)
                workspace.postNotification(
                    permanent ? L10n.f("op.deleted_perm", "Удалено безвозвратно: %d", urls.count) : L10n.f("op.trashed_count", "Перемещено в Корзину: %d", urls.count)
                )
            case .failed(let message):
                pane.reload(preservingSelection: true)
                if !permanent && message.contains(FileOperationsWorker.trashUnsupportedErrorPrefix) {
                    self.targetItems = itemsToDelete
                    self.deleteTrashUnsupported = true
                    self.errorMessage = nil
                    self.activeDialog = .delete(permanent: true)
                    workspace.postNotification(L10n.t("op.trash_unsupported_confirm", "Том не поддерживает Корзину — подтвердите безвозвратное удаление"))
                } else {
                    self.errorMessage = message
                    workspace.postNotification(L10n.f("op.delete_error", "Ошибка удаления: %@", message))
                }
            case .cancelled:
                pane.reload(preservingSelection: true)
                workspace.postNotification(L10n.t("op.delete_cancelled", "Удаление отменено"))
            case .queued, .running:
                break
            }
        }
    }

    @discardableResult
    public func commitRename(item: FileItem, newName: String) -> Bool {
        guard case .local(let url) = item.location, !item.isParentEntry else { return false }
        if let validationError = Self.validateRenameName(newName, originalName: item.name) {
            errorMessage = validationError
            return false
        }
        let worker = FileOperationsWorker()
        do {
            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            let renamedURL = try worker.renameItem(at: url, toNewName: trimmed)
            errorMessage = nil
            workspace?.activePane.cursorID = "\(VFSLocation.local(renamedURL).displayPath)#\(renamedURL.lastPathComponent)"
            workspace?.activePane.reload(preservingSelection: false)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func handleDrop(urls: [URL], to destinationURL: URL, isCopy: Bool) {
        guard let workspace, !urls.isEmpty else { return }
        let request = FileOperationRequest(
            kind: isCopy ? .copy : .move,
            title: isCopy ? L10n.f("op.copy_title", "Копирование (%d)", urls.count) : L10n.f("op.move_title", "Перемещение (%d)", urls.count),
            sources: urls,
            destinationDirectory: destinationURL.standardizedFileURL
        )
        enqueueAndRefresh(request, workspace: workspace)
    }

    public func cancelOperation(id: UUID) {
        Task {
            await queueManager.cancel(operationID: id)
        }
    }

    // MARK: - Разрешение конфликтов с поддержкой отмены

    public func resolveConflict(_ action: ConflictAction) {
        if case .rename(let newName) = action, let conflict = activeConflict {
            if let error = Self.validateRenameName(newName, originalName: conflict.sourceURL.lastPathComponent) {
                renameValidationError = error
                return
            }
        }
        renameValidationError = nil
        let continuation = conflictContinuation
        conflictContinuation = nil
        activeConflict = nil
        continuation?.resume(returning: action)
    }

    public func cancelConflict() {
        renameValidationError = nil
        let continuation = conflictContinuation
        conflictContinuation = nil
        activeConflict = nil
        continuation?.resume(throwing: CancellationError())
    }

    func presentConflictPrompt(_ conflict: FileConflict) async throws -> ConflictAction {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.activeConflict = conflict
                self.renameConflictInput = conflict.sourceURL.lastPathComponent
                self.renameValidationError = nil
                self.conflictContinuation = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelConflict()
            }
        }
    }

    private func enqueueAndRefresh(_ request: FileOperationRequest, workspace: WorkspaceViewModel) {
        Task { [weak self] in
            guard let self else { return }
            self.beginWatcherThrottling(workspace: workspace)
            defer { self.endWatcherThrottling(workspace: workspace) }
            let opID = await self.queueManager.enqueue(request) { conflict in
                try await self.presentConflictPrompt(conflict)
            }
            _ = await self.queueManager.waitForOperation(id: opID)
            workspace.leftPane.reload(preservingSelection: true)
            workspace.rightPane.reload(preservingSelection: true)
        }
    }

    func selectedOrCursorItems(in pane: FilePaneViewModel) -> [FileItem] {
        let visible = pane.visibleItems
        let selected = visible.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
        if !selected.isEmpty {
            return selected
        }
        if let cursorID = pane.cursorID,
           let item = visible.first(where: { $0.id == cursorID && !$0.isParentEntry }) {
            return [item]
        }
        return []
    }

    private func localURLs(from items: [FileItem]) -> [URL] {
        items.compactMap { item in
            if case .local(let url) = item.location { return url }
            return nil
        }
    }
}
