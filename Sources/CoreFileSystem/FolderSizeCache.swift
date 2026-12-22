import Foundation

/// Потокобезопасный кэш дерева размеров папок и подпапок с отменой и инкрементальным обновлением.
public actor FolderSizeCache {
    public static let shared = FolderSizeCache()

    private var records: [String: CachedFolderRecord] = [:]

    public init() {}

    public func cachedSize(for url: URL) -> Int64? {
        records[FolderSizeTreeScanner.cacheKey(for: url)]?.totalBytes
    }

    public func cachedSizes(for urls: [URL]) -> [URL: Int64] {
        var result: [URL: Int64] = [:]
        for url in urls {
            if let bytes = records[FolderSizeTreeScanner.cacheKey(for: url)]?.totalBytes {
                result[url] = bytes
            }
        }
        return result
    }

    public func buildTree(at rootURL: URL, maxDepth: Int = 4) -> FolderSizeNode? {
        let rootKey = FolderSizeTreeScanner.cacheKey(for: rootURL)
        guard let record = records[rootKey] else { return nil }
        return assembleNode(from: record, depth: 0, maxDepth: max(1, maxDepth))
    }

    public func invalidate(url: URL) {
        let targetKey = FolderSizeTreeScanner.cacheKey(for: url)
        removeSubtree(at: targetKey)
        var ancestor = url.standardizedFileURL.deletingLastPathComponent()
        while ancestor.path != targetKey {
            let ancestorKey = FolderSizeTreeScanner.cacheKey(for: ancestor)
            records.removeValue(forKey: ancestorKey)
            if ancestorKey == "/" { break }
            let next = ancestor.deletingLastPathComponent()
            if next.path == ancestor.path { break }
            ancestor = next
        }
    }

    public func invalidateAll() { records.removeAll() }

    /// Удаляет запись удалённого элемента из кэша и пересчитывает размеры родителя и предков до `scanRootURL` без пересканирования диска.
    @discardableResult
    public func removeDeletedEntry(at deletedURL: URL, under scanRootURL: URL) -> Bool {
        let targetKey = FolderSizeTreeScanner.cacheKey(for: deletedURL)
        removeSubtree(at: targetKey)
        let parentURL = deletedURL.standardizedFileURL.deletingLastPathComponent().standardizedFileURL
        let parentKey = FolderSizeTreeScanner.cacheKey(for: parentURL)
        guard let parentRec = records[parentKey] else { return false }
        let kept = parentRec.directChildren.filter { FolderSizeTreeScanner.cacheKey(for: $0.url) != targetKey }
        let totalBytes = kept.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let totalItems = kept.reduce(0) { $0 + $1.itemCount }
        records[parentKey] = CachedFolderRecord(
            url: parentRec.url, totalBytes: totalBytes, itemCount: totalItems,
            dirMTime: FolderSizeTreeScanner.directoryMTime(at: parentURL),
            modificationDate: parentRec.modificationDate, directChildren: kept
        )
        recomputeAncestors(from: parentURL, upTo: scanRootURL)
        return true
    }

    /// Рекурсивно сканирует дерево директорий в фоне, кэшируя размеры всех встреченных подпапок.
    public func scanDirectoryTree(
        at rootURL: URL,
        forceRefresh: Bool = false,
        excludedPaths: Set<String> = [],
        includedMountPaths: Set<String> = []
    ) -> AsyncThrowingStream<FolderScanProgress, Error> {
        let normalizedRoot = rootURL.standardizedFileURL
        let rootKey = FolderSizeTreeScanner.cacheKey(for: normalizedRoot)
        let cachedRoot = forceRefresh ? nil : buildTree(at: normalizedRoot, maxDepth: 4)
        let cachedRecord = forceRefresh ? nil : records[rootKey]
        if let cachedRoot, let cachedRecord {
            return AsyncThrowingStream { cont in
                cont.yield(FolderScanProgress(scannedFiles: cachedRecord.itemCount, scannedBytes: cachedRecord.totalBytes, isComplete: true, rootSnapshot: cachedRoot))
                cont.finish()
            }
        }
        return runScanStream(
            target: normalizedRoot, forceRefresh: forceRefresh,
            branchParentRoot: nil, excludedPaths: excludedPaths, includedMountPaths: includedMountPaths
        )
    }

    /// Пересканирует только указанную ветку `branchURL` и пересчитывает размеры предков до `scanRootURL`.
    public func rescanBranch(
        at branchURL: URL,
        under scanRootURL: URL,
        excludedPaths: Set<String> = [],
        includedMountPaths: Set<String> = []
    ) -> AsyncThrowingStream<FolderScanProgress, Error> {
        let normalizedBranch = branchURL.standardizedFileURL
        let normalizedRoot = scanRootURL.standardizedFileURL
        if FolderSizeTreeScanner.cacheKey(for: normalizedBranch) == FolderSizeTreeScanner.cacheKey(for: normalizedRoot) {
            return scanDirectoryTree(at: normalizedRoot, forceRefresh: true, excludedPaths: excludedPaths, includedMountPaths: includedMountPaths)
        }
        return runScanStream(
            target: normalizedBranch, forceRefresh: true,
            branchParentRoot: normalizedRoot, excludedPaths: excludedPaths, includedMountPaths: includedMountPaths
        )
    }

    private func runScanStream(
        target: URL,
        forceRefresh: Bool,
        branchParentRoot: URL?,
        excludedPaths: Set<String>,
        includedMountPaths: Set<String>
    ) -> AsyncThrowingStream<FolderScanProgress, Error> {
        let targetKey = FolderSizeTreeScanner.cacheKey(for: target)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let result = try await FolderSizeTreeScanner.performTreeScan(
                        at: target,
                        excludedPaths: excludedPaths,
                        includedMountPaths: includedMountPaths,
                        onProgress: { files, bytes in
                            continuation.yield(FolderScanProgress(scannedFiles: files, scannedBytes: bytes, isComplete: false, rootSnapshot: nil))
                        },
                        onLiveSnapshot: { files, bytes, snapshot, pending in
                            continuation.yield(FolderScanProgress(scannedFiles: files, scannedBytes: bytes, isComplete: false, rootSnapshot: snapshot, scanningPaths: pending))
                        }
                    )
                    try Task.checkCancellation()
                    if forceRefresh { self.removeSubtree(at: targetKey) }
                    self.mergeRecords(result.records)
                    if let parentRoot = branchParentRoot {
                        self.recomputeAncestors(from: target, upTo: parentRoot)
                    }
                    let snapshot = self.buildTree(at: target, maxDepth: 4)
                    continuation.yield(FolderScanProgress(scannedFiles: result.scannedFiles, scannedBytes: result.scannedBytes, isComplete: true, rootSnapshot: snapshot))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    /// Проверяет mtime у корня и кэшированных прямых подпапок, пересчитывая только изменившиеся ветки.
    public func refreshChangedBranches(under rootURL: URL) async throws -> [URL: Int64] {
        try Task.checkCancellation()
        let normalizedRoot = rootURL.standardizedFileURL
        let rootKey = FolderSizeTreeScanner.cacheKey(for: normalizedRoot)
        guard let existingRoot = records[rootKey] else {
            let scanned = try await FolderSizeTreeScanner.performTreeScan(at: normalizedRoot, onProgress: nil)
            mergeRecords(scanned.records)
            return directDirectorySizes(from: scanned.records[rootKey], rootURL: normalizedRoot)
        }

        let currentRootMTime = FolderSizeTreeScanner.directoryMTime(at: normalizedRoot)
        var changedSubdirs: [URL] = []
        for child in existingRoot.directChildren where child.isDirectory {
            try Task.checkCancellation()
            let childKey = FolderSizeTreeScanner.cacheKey(for: child.url)
            let recordedMTime = records[childKey]?.dirMTime ?? -1
            let liveMTime = FolderSizeTreeScanner.directoryMTime(at: child.url)
            if abs(liveMTime - recordedMTime) > 0.001 || records[childKey] == nil {
                changedSubdirs.append(child.url)
            }
        }

        let rootChanged = abs(currentRootMTime - existingRoot.dirMTime) > 0.001
        guard rootChanged || !changedSubdirs.isEmpty else { return [:] }

        if rootChanged {
            let rescanned = try await FolderSizeTreeScanner.performTreeScan(at: normalizedRoot, onProgress: nil)
            mergeRecords(rescanned.records)
            return directDirectorySizes(from: rescanned.records[rootKey], rootURL: normalizedRoot)
        }

        var updatedSizes: [URL: Int64] = [:]
        for subdir in changedSubdirs {
            try Task.checkCancellation()
            let subKey = FolderSizeTreeScanner.cacheKey(for: subdir)
            let rescanned = try await FolderSizeTreeScanner.performTreeScan(at: subdir, onProgress: nil)
            mergeRecords(rescanned.records)
            if let rec = rescanned.records[subKey] {
                updatedSizes[subdir] = rec.totalBytes
            }
        }
        recomputeParent(at: normalizedRoot, mtime: currentRootMTime)
        if let updatedRoot = records[rootKey] {
            updatedSizes[normalizedRoot] = updatedRoot.totalBytes
        }
        return updatedSizes
    }

    private func directDirectorySizes(from rootRec: CachedFolderRecord?, rootURL: URL) -> [URL: Int64] {
        guard let rootRec else { return [:] }
        var out: [URL: Int64] = [rootURL: rootRec.totalBytes]
        for child in rootRec.directChildren where child.isDirectory {
            out[child.url] = child.sizeBytes
        }
        return out
    }

    private func mergeRecords(_ incoming: [String: CachedFolderRecord]) {
        for (key, record) in incoming {
            records[key] = record
        }
    }

    private func removeSubtree(at targetKey: String) {
        let prefix = targetKey == "/" ? "/" : targetKey + "/"
        for key in records.keys.filter({ $0 == targetKey || $0.hasPrefix(prefix) }) {
            records.removeValue(forKey: key)
        }
    }

    private func recomputeAncestors(from branchURL: URL, upTo scanRootURL: URL) {
        let rootKey = FolderSizeTreeScanner.cacheKey(for: scanRootURL)
        var cursor = branchURL.deletingLastPathComponent().standardizedFileURL
        while true {
            let cursorKey = FolderSizeTreeScanner.cacheKey(for: cursor)
            if records[cursorKey] != nil {
                recomputeParent(at: cursor, mtime: FolderSizeTreeScanner.directoryMTime(at: cursor))
            }
            if cursorKey == rootKey || cursorKey == "/" { break }
            let next = cursor.deletingLastPathComponent().standardizedFileURL
            if next.path == cursor.path { break }
            cursor = next
        }
    }

    private func recomputeParent(at rootURL: URL, mtime: TimeInterval) {
        let rootKey = FolderSizeTreeScanner.cacheKey(for: rootURL)
        guard let current = records[rootKey] else { return }
        var totalBytes: Int64 = 0
        var totalItems = 0
        var newChildren: [CachedChildEntry] = []
        for child in current.directChildren {
            if child.isDirectory {
                if let sub = records[FolderSizeTreeScanner.cacheKey(for: child.url)] {
                    totalBytes += sub.totalBytes
                    totalItems += sub.itemCount
                    newChildren.append(
                        CachedChildEntry(
                            url: child.url, name: child.name, isDirectory: true,
                            sizeBytes: sub.totalBytes, itemCount: sub.itemCount, modificationDate: sub.modificationDate
                        )
                    )
                } else if FileManager.default.fileExists(atPath: child.url.path) {
                    totalBytes += child.sizeBytes
                    totalItems += child.itemCount
                    newChildren.append(child)
                }
            } else {
                totalBytes += child.sizeBytes
                totalItems += child.itemCount
                newChildren.append(child)
            }
        }
        newChildren.sort { $0.sizeBytes > $1.sizeBytes }
        records[rootKey] = CachedFolderRecord(
            url: current.url, totalBytes: totalBytes, itemCount: totalItems,
            dirMTime: mtime, modificationDate: current.modificationDate, directChildren: newChildren
        )
    }

    private func assembleNode(from record: CachedFolderRecord, depth: Int, maxDepth: Int) -> FolderSizeNode {
        let children: [FolderSizeNode]
        if depth < maxDepth {
            children = record.directChildren.map { entry in
                if entry.isDirectory, let childRec = records[FolderSizeTreeScanner.cacheKey(for: entry.url)] {
                    return assembleNode(from: childRec, depth: depth + 1, maxDepth: maxDepth)
                }
                return FolderSizeNode(
                    url: entry.url, name: entry.name, isDirectory: entry.isDirectory,
                    sizeBytes: entry.sizeBytes, logicalSizeBytes: entry.logicalSizeBytes,
                    itemCount: entry.itemCount, modificationDate: entry.modificationDate, children: []
                )
            }
        } else {
            children = []
        }
        return FolderSizeNode(
            url: record.url,
            name: record.url.lastPathComponent.isEmpty ? record.url.path : record.url.lastPathComponent,
            isDirectory: true,
            sizeBytes: record.totalBytes,
            logicalSizeBytes: record.totalBytes,
            itemCount: record.itemCount,
            modificationDate: record.modificationDate,
            children: children
        )
    }
}
