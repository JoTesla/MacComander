import CoreModels
import CoreOperations
import Foundation

/// Модель состояния диалога группового переименования (`Cmd+M`) с фоновым live-предпросмотром.
@MainActor
public final class MultiRenameViewModel: ObservableObject {
    @Published public var rule: MultiRenameRule {
        didSet {
            if rule != oldValue {
                schedulePreviewRefresh(debounceMilliseconds: 120)
            }
        }
    }
    @Published public private(set) var items: [FileItem]
    @Published public private(set) var previewItems: [MultiRenamePreviewItem] = []
    @Published public var lastTransaction: MultiRenameTransaction?
    @Published public private(set) var isRefreshingPreview: Bool = false
    @Published public private(set) var isExecuting: Bool = false
    @Published public var errorMessage: String?
    @Published public var statusMessage: String?

    private let engine: MultiRenameEngine
    private let onTransactionSaved: ((MultiRenameTransaction?) -> Void)?
    private let onReload: (() -> Void)?
    private var previewTask: Task<Void, Never>?

    public var hasCollisionsOrErrors: Bool {
        previewItems.contains { $0.hasCollision || $0.errorMessage != nil }
    }

    public var changedCount: Int {
        previewItems.filter(\.isChanged).count
    }

    public var canExecute: Bool {
        !isExecuting && !isRefreshingPreview && changedCount > 0 && !hasCollisionsOrErrors
    }

    public var canUndo: Bool {
        !isExecuting && lastTransaction != nil
    }

    public init(
        items: [FileItem],
        initialRule: MultiRenameRule = MultiRenameRule(),
        lastTransaction: MultiRenameTransaction? = nil,
        engine: MultiRenameEngine = MultiRenameEngine(),
        onTransactionSaved: ((MultiRenameTransaction?) -> Void)? = nil,
        onReload: (() -> Void)? = nil
    ) {
        self.items = items.filter { !$0.isParentEntry }
        self.rule = initialRule
        self.lastTransaction = lastTransaction
        self.engine = engine
        self.onTransactionSaved = onTransactionSaved
        self.onReload = onReload
        schedulePreviewRefresh(debounceMilliseconds: 0)
    }

    public func schedulePreviewRefresh(debounceMilliseconds: Int = 120) {
        previewTask?.cancel()
        isRefreshingPreview = true
        let snapshotItems = items
        let snapshotRule = rule
        let localEngine = engine

        previewTask = Task { [weak self] in
            if debounceMilliseconds > 0 {
                do {
                    try await Task.sleep(for: .milliseconds(debounceMilliseconds))
                } catch {
                    return
                }
            }
            let work = Task.detached(priority: .userInitiated) {
                localEngine.buildPreview(for: snapshotItems, rule: snapshotRule)
            }
            let result = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.previewItems = result
            self.isRefreshingPreview = false
        }
    }

    /// Немедленный фоновый пересчёт предпросмотра с ожиданием результата.
    public func refreshPreviewNow() async {
        previewTask?.cancel()
        isRefreshingPreview = true
        let snapshotItems = items
        let snapshotRule = rule
        let localEngine = engine

        let work = Task.detached(priority: .userInitiated) {
            localEngine.buildPreview(for: snapshotItems, rule: snapshotRule)
        }
        let result = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled else { return }
        previewItems = result
        isRefreshingPreview = false
    }

    public func insertNameTag(_ tag: String) {
        rule.nameTemplate.append(tag)
    }

    public func insertExtensionTag(_ tag: String) {
        rule.extensionTemplate.append(tag)
    }

    @discardableResult
    public func executeRename() async -> Bool {
        guard canExecute else { return false }
        isExecuting = true
        errorMessage = nil
        statusMessage = nil

        do {
            let tx = try await engine.execute(preview: previewItems)
            lastTransaction = tx
            onTransactionSaved?(tx)
            applyRenamedItems(from: tx)
            statusMessage = L10n.f("rename.done_count", "Переименовано объектов: %d", tx.entries.count)
            onReload?()
            isExecuting = false
            await refreshPreviewNow()
            return true
        } catch {
            errorMessage = error.localizedDescription
            isExecuting = false
            return false
        }
    }

    @discardableResult
    public func undoLastRename() async -> Bool {
        guard let tx = lastTransaction, !isExecuting else { return false }
        isExecuting = true
        errorMessage = nil
        statusMessage = nil

        do {
            try await engine.undo(tx)
            lastTransaction = nil
            onTransactionSaved?(nil)
            statusMessage = L10n.f("rename.undo_done", "Откат выполнен: %d", tx.entries.count)
            onReload?()
            isExecuting = false
            return true
        } catch {
            errorMessage = error.localizedDescription
            isExecuting = false
            return false
        }
    }

    private func applyRenamedItems(from tx: MultiRenameTransaction) {
        let map = Dictionary(
            tx.entries.map { ($0.originalURL.standardizedFileURL, $0.renamedURL.standardizedFileURL) },
            uniquingKeysWith: { _, latest in latest }
        )
        items = items.map { item in
            guard case .local(let url) = item.location,
                  let newURL = map[url.standardizedFileURL] else {
                return item
            }
            return FileItem(
                name: newURL.lastPathComponent,
                isDirectory: item.isDirectory,
                isSymlink: item.isSymlink,
                isHidden: item.isHidden,
                isParentEntry: false,
                size: item.size,
                modificationDate: item.modificationDate,
                permissions: item.permissions,
                location: .local(newURL),
                symlinkTarget: item.symlinkTarget
            )
        }
    }
}
