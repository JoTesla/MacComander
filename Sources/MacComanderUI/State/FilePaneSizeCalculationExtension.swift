import CoreFileSystem
import CoreModels
import Foundation

/// Независимый фоновый подсчёт размеров папок и состояние прогресса для анимации строк.
extension FilePaneViewModel {
    /// Запускает отдельный независимый фоновый подсчёт размера выбранной папки.
    public func calculateSizeForItem(_ item: FileItem) {
        guard item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else {
            return
        }
        guard itemSizeTasks[item.id] == nil else { return }
        let itemID = item.id
        calculatingSizeIDs.insert(itemID)
        let provider = directorySizeProvider
        let task = Task { [weak self] in
            let bytes = try? await provider(url)
            guard let self else { return }
            self.finishSizeCalculation(forID: itemID, bytes: bytes, wasCancelled: Task.isCancelled)
        }
        itemSizeTasks[itemID] = task
    }

    /// Последовательно пересчитывает размеры всех директорий текущей панели (`Alt+Shift+Enter`).
    public func calculateSizesForAllDirectories() {
        let targets: [(FileItem.ID, URL)] = items.compactMap { item in
            guard item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else {
                return nil
            }
            return (item.id, url)
        }
        guard !targets.isEmpty else { return }
        let idByURL = Dictionary(targets.map { ($0.1.standardizedFileURL, $0.0) }, uniquingKeysWith: { first, _ in first })
        sizeTask?.cancel()
        calculatingSizeIDs = Set(itemSizeTasks.keys)
        for (id, _) in targets {
            calculatingSizeIDs.insert(id)
        }
        let calculator = sizeCalculator
        sizeTask = Task { [weak self] in
            defer {
                if let self {
                    for (id, _) in targets where self.itemSizeTasks[id] == nil {
                        self.calculatingSizeIDs.remove(id)
                    }
                }
            }
            do {
                for try await (url, bytes) in calculator.calculateAllSizes(in: targets.map(\.1)) {
                    guard !Task.isCancelled, let self else { return }
                    if let id = idByURL[url.standardizedFileURL] {
                        if self.itemSizeTasks[id] == nil {
                            self.calculatingSizeIDs.remove(id)
                        }
                        self.updateSize(bytes, forID: id)
                    }
                }
            } catch {
                return
            }
        }
    }

    /// Отменяет все текущие задачи подсчёта размеров при смене каталога.
    public func cancelAllSizeCalculations() {
        sizeTask?.cancel()
        sizeTask = nil
        for task in itemSizeTasks.values {
            task.cancel()
        }
        itemSizeTasks.removeAll()
        calculatingSizeIDs.removeAll()
    }

    func finishSizeCalculation(forID id: FileItem.ID, bytes: Int64?, wasCancelled: Bool) {
        itemSizeTasks.removeValue(forKey: id)
        calculatingSizeIDs.remove(id)
        if !wasCancelled, let bytes {
            updateSize(bytes, forID: id)
        }
    }

    private func updateSize(_ bytes: Int64, forID id: FileItem.ID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let old = items[idx]
        items[idx] = FileItem(
            id: old.id, name: old.name, stem: old.stem, fileExtension: old.fileExtension,
            isDirectory: old.isDirectory, isSymlink: old.isSymlink, isHidden: old.isHidden,
            isParentEntry: old.isParentEntry, size: bytes, modificationDate: old.modificationDate,
            permissions: old.permissions, location: old.location, symlinkTarget: old.symlinkTarget
        )
    }
}
