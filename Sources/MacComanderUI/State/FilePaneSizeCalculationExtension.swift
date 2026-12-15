import CoreFileSystem
import CoreModels
import Foundation

/// Независимый фоновый подсчёт размеров папок, кэш для текущей директории и состояние анимации строк.
extension FilePaneViewModel {
    /// Запускает подсчёт размера только при отсутствии готового значения в кэше текущей директории.
    public func calculateSizeIfNeeded(for item: FileItem) {
        guard item.isDirectory, !item.isParentEntry, case .local = item.location else {
            return
        }
        if cachedDirectorySizesLocation == currentLocation,
           let cached = cachedDirectorySizes[item.id] {
            if item.size != cached {
                updateSize(cached, forID: item.id)
            }
            return
        }
        calculateSizeForItem(item)
    }

    /// Запускает отдельный независимый фоновый подсчёт размера выбранной папки.
    public func calculateSizeForItem(_ item: FileItem) {
        guard item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else {
            return
        }
        if cachedDirectorySizesLocation != currentLocation {
            cachedDirectorySizes.removeAll()
            cachedDirectorySizesLocation = currentLocation
        }
        if let cached = cachedDirectorySizes[item.id] {
            if item.size != cached {
                updateSize(cached, forID: item.id)
            }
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

    /// Отменяет все текущие задачи подсчёта и сбрасывает кэш размеров при смене директории/вкладки.
    public func cancelAllSizeCalculations() {
        sizeTask?.cancel()
        sizeTask = nil
        for task in itemSizeTasks.values {
            task.cancel()
        }
        itemSizeTasks.removeAll()
        calculatingSizeIDs.removeAll()
        cachedDirectorySizes.removeAll()
        cachedDirectorySizesLocation = nil
    }

    func applyCachedDirectorySizes(to loaded: [FileItem], location: VFSLocation) -> [FileItem] {
        if cachedDirectorySizesLocation != location {
            cachedDirectorySizes.removeAll()
            cachedDirectorySizesLocation = location
            return loaded
        }
        guard !cachedDirectorySizes.isEmpty else { return loaded }
        return loaded.map { item in
            guard item.isDirectory, !item.isParentEntry, item.size == nil,
                  let cached = cachedDirectorySizes[item.id] else {
                return item
            }
            return Self.replacingSize(cached, in: item)
        }
    }

    func finishSizeCalculation(forID id: FileItem.ID, bytes: Int64?, wasCancelled: Bool) {
        itemSizeTasks.removeValue(forKey: id)
        calculatingSizeIDs.remove(id)
        if !wasCancelled, let bytes {
            updateSize(bytes, forID: id)
        }
    }

    private func updateSize(_ bytes: Int64, forID id: FileItem.ID) {
        cachedDirectorySizesLocation = currentLocation
        cachedDirectorySizes[id] = bytes
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx] = Self.replacingSize(bytes, in: items[idx])
    }

    private static func replacingSize(_ bytes: Int64, in old: FileItem) -> FileItem {
        FileItem(
            id: old.id, name: old.name, stem: old.stem, fileExtension: old.fileExtension,
            isDirectory: old.isDirectory, isSymlink: old.isSymlink, isHidden: old.isHidden,
            isParentEntry: old.isParentEntry, size: bytes, modificationDate: old.modificationDate,
            permissions: old.permissions, location: old.location, symlinkTarget: old.symlinkTarget
        )
    }
}
