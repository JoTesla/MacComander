import CoreModels
import CoreOperations
import Foundation

/// Модель состояния окна сравнения двух файлов (`FileCompareEngine`).
@MainActor
public final class CompareFilesViewModel: ObservableObject {
    public let leftURL: URL
    public let rightURL: URL

    @Published public private(set) var result: FileCompareResult?
    @Published public var currentDiffCursor: Int = 0
    @Published public private(set) var isLoading: Bool = false
    @Published public var errorMessage: String?

    private let engine = FileCompareEngine()

    public init(leftURL: URL, rightURL: URL) {
        self.leftURL = leftURL.standardizedFileURL
        self.rightURL = rightURL.standardizedFileURL
    }

    public var currentDiffRowID: Int? {
        guard let result, result.diffIndices.indices.contains(currentDiffCursor) else { return nil }
        return result.diffIndices[currentDiffCursor]
    }

    public func runCompare() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let compared = try await engine.compare(leftURL: leftURL, rightURL: rightURL)
            result = compared
            currentDiffCursor = 0
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func nextDifference() {
        guard let count = result?.diffIndices.count, count > 0 else { return }
        currentDiffCursor = (currentDiffCursor + 1) % count
    }

    public func previousDifference() {
        guard let count = result?.diffIndices.count, count > 0 else { return }
        currentDiffCursor = (currentDiffCursor - 1 + count) % count
    }
}

/// Модель состояния окна синхронизации двух каталогов (`DirectorySyncEngine`).
@MainActor
public final class SyncDirsViewModel: ObservableObject {
    public let leftRoot: URL
    public let rightRoot: URL

    @Published public var includeHidden: Bool = false
    @Published public var compareByContent: Bool = false
    @Published public var showCopyToRight: Bool = true
    @Published public var showCopyToLeft: Bool = true
    @Published public var showEqual: Bool = true
    @Published public var showDifferent: Bool = true
    @Published public private(set) var entries: [SyncEntry] = []
    @Published public private(set) var isBusy: Bool = false
    @Published public var statusMessage: String = ""
    @Published public var errorMessage: String?

    private let engine = DirectorySyncEngine()
    private let onReloadBoth: (() -> Void)?

    public var visibleEntries: [SyncEntry] {
        entries.filter { entry in
            switch entry.status {
            case .copyToRight: return showCopyToRight
            case .copyToLeft: return showCopyToLeft
            case .identical: return showEqual
            case .different, .conflict: return showDifferent
            }
        }
    }

    public init(leftRoot: URL, rightRoot: URL, onReloadBoth: (() -> Void)? = nil) {
        self.leftRoot = leftRoot.standardizedFileURL
        self.rightRoot = rightRoot.standardizedFileURL
        self.onReloadBoth = onReloadBoth
    }

    public func scan() async {
        isBusy = true
        errorMessage = nil
        statusMessage = L10n.t("sync.scanning", "Сканирование...")
        defer { isBusy = false }
        do {
            let scanned = try await engine.scan(
                leftRoot: leftRoot,
                rightRoot: rightRoot,
                includeHidden: includeHidden,
                compareByContent: compareByContent
            )
            entries = scanned
            statusMessage = L10n.f("sync.found_files", "Найдено файлов: %d", scanned.count)
        } catch is CancellationError {
            statusMessage = L10n.t("common.cancelled", "Отменено")
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = ""
        }
    }

    /// Переключает направление только среди вариантов, у которых существует исходный файл.
    public func toggleAction(for id: SyncEntry.ID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries[idx]
        var allowed: [SyncStatus] = []
        if entry.leftSize != nil { allowed.append(.copyToRight) }
        if entry.rightSize != nil { allowed.append(.copyToLeft) }
        allowed.append(.different) // пропустить

        if let pos = allowed.firstIndex(of: entry.selectedAction) {
            entries[idx].selectedAction = allowed[(pos + 1) % allowed.count]
        } else {
            entries[idx].selectedAction = allowed.first ?? entry.status
        }
    }

    @discardableResult
    public func applySync() async -> SyncExecutionResult? {
        isBusy = true
        errorMessage = nil
        do {
            let result = try await engine.synchronize(
                entries: visibleEntries,
                leftRoot: leftRoot,
                rightRoot: rightRoot
            )
            var summary = L10n.f("sync.copied_count", "Скопировано: %d", result.copiedCount)
            if !result.skippedConflicts.isEmpty {
                summary += L10n.f("sync.skipped_conflicts", ", пропущено (конфликт): %d", result.skippedConflicts.count)
            }
            if !result.errors.isEmpty {
                errorMessage = result.errors.joined(separator: "; ")
            }
            onReloadBoth?()
            isBusy = false
            await scan()
            statusMessage = summary
            return result
        } catch is CancellationError {
            statusMessage = L10n.t("common.cancelled", "Отменено")
            isBusy = false
            return nil
        } catch {
            errorMessage = error.localizedDescription
            isBusy = false
            return nil
        }
    }
}
