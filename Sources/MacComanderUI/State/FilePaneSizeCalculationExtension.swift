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
        sizeRefreshTask?.cancel()
        sizeRefreshTask = nil
        for task in itemSizeTasks.values {
            task.cancel()
        }
        itemSizeTasks.removeAll()
        calculatingSizeIDs.removeAll()
        cachedDirectorySizes.removeAll()
        cachedDirectorySizesLocation = nil
    }

    /// Подставляет мгновенные размеры подпапок из глобального `FolderSizeCache` до сортировки списка.
    func applyTreeCacheSizes(to loaded: [FileItem]) async -> [FileItem] {
        let dirURLs: [URL] = loaded.compactMap { item in
            guard item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else { return nil }
            return url
        }
        guard !dirURLs.isEmpty else { return loaded }
        let cached = await folderSizeCache.cachedSizes(for: dirURLs)
        guard !cached.isEmpty else { return loaded }
        var byPath: [String: Int64] = [:]
        for (url, bytes) in cached {
            byPath[url.standardizedFileURL.path] = bytes
        }
        return loaded.map { item in
            guard item.isDirectory, !item.isParentEntry,
                  case .local(let url) = item.location,
                  let bytes = byPath[url.standardizedFileURL.path] else {
                return item
            }
            cachedDirectorySizes[item.id] = bytes
            return Self.replacingSize(bytes, in: item)
        }
    }

    /// Запускает рекурсивное фоновое сканирование дерева размеров и лёгкую 10-секундную проверку веток.
    public func startAutoFolderSizeScanning(for directoryURL: URL) {
        guard case .local = currentLocation else { return }
        let normalizedRoot = directoryURL.standardizedFileURL
        let targets: [(FileItem.ID, URL)] = items.compactMap { item in
            guard item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else { return nil }
            return (item.id, url)
        }
        sizeTask?.cancel()
        sizeRefreshTask?.cancel()

        let uncachedIDs = targets.filter { cachedDirectorySizes[$0.0] == nil }.map(\.0)
        calculatingSizeIDs = Set(itemSizeTasks.keys).union(uncachedIDs)
        let cache = folderSizeCache
        sizeTask = Task { [weak self] in
            do {
                let hydrated = await cache.cachedSizes(for: targets.map(\.1))
                guard !Task.isCancelled, let self else { return }
                if !hydrated.isEmpty {
                    self.applySizesMap(hydrated, for: normalizedRoot)
                }
                for try await progress in await cache.scanDirectoryTree(at: normalizedRoot, forceRefresh: false) {
                    guard !Task.isCancelled else { return }
                    if progress.isComplete {
                        let updated = await cache.cachedSizes(for: targets.map(\.1))
                        guard !Task.isCancelled else { return }
                        self.applySizesMap(updated, for: normalizedRoot)
                        self.finishAutoScanIndicators(for: targets.map(\.0))
                        self.startPeriodicBranchRefresh(for: normalizedRoot, targetIDs: targets.map(\.0))
                    }
                }
            } catch {
                self?.finishAutoScanIndicators(for: targets.map(\.0))
            }
        }
    }

    private func startPeriodicBranchRefresh(for rootURL: URL, targetIDs: [FileItem.ID]) {
        sizeRefreshTask?.cancel()
        let cache = folderSizeCache
        sizeRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self,
                      self.autoCalculateFolderSizes,
                      case .local(let current) = self.currentLocation,
                      current.standardizedFileURL == rootURL else {
                    return
                }
                if let updated = try? await cache.refreshChangedBranches(under: rootURL),
                   !updated.isEmpty,
                   !Task.isCancelled {
                    self.applySizesMap(updated, for: rootURL)
                }
            }
        }
    }

    private func finishAutoScanIndicators(for ids: [FileItem.ID]) {
        for id in ids where itemSizeTasks[id] == nil {
            calculatingSizeIDs.remove(id)
        }
    }

    private func applySizesMap(_ sizesByURL: [URL: Int64], for rootURL: URL) {
        guard !sizesByURL.isEmpty,
              case .local(let current) = currentLocation,
              current.standardizedFileURL == rootURL else { return }
        var byPath: [String: Int64] = [:]
        for (url, bytes) in sizesByURL {
            byPath[url.standardizedFileURL.path] = bytes
        }
        var didChange = false
        var updatedItems = items
        cachedDirectorySizesLocation = currentLocation
        for idx in updatedItems.indices {
            let item = updatedItems[idx]
            guard item.isDirectory, !item.isParentEntry,
                  case .local(let url) = item.location,
                  let bytes = byPath[url.standardizedFileURL.path] else { continue }
            cachedDirectorySizes[item.id] = bytes
            calculatingSizeIDs.remove(item.id)
            if item.size != bytes {
                updatedItems[idx] = Self.replacingSize(bytes, in: item)
                didChange = true
            }
        }
        guard didChange else { return }
        items = (autoCalculateFolderSizes && activeTab.sortDescriptor.column == .size)
            ? activeTab.sortDescriptor.sort(updatedItems)
            : updatedItems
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
        if autoCalculateFolderSizes && activeTab.sortDescriptor.column == .size {
            items = activeTab.sortDescriptor.sort(items)
        }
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
