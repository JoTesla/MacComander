import Darwin
import Foundation

struct CachedChildEntry: Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let sizeBytes: Int64
    let logicalSizeBytes: Int64
    let itemCount: Int
    let modificationDate: Date

    init(
        url: URL, name: String, isDirectory: Bool, sizeBytes: Int64,
        logicalSizeBytes: Int64? = nil, itemCount: Int, modificationDate: Date
    ) {
        self.url = url; self.name = name; self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes; self.logicalSizeBytes = logicalSizeBytes ?? sizeBytes
        self.itemCount = itemCount; self.modificationDate = modificationDate
    }
}

struct CachedFolderRecord: Sendable {
    let url: URL
    let totalBytes: Int64
    let itemCount: Int
    let dirMTime: TimeInterval
    let modificationDate: Date
    let directChildren: [CachedChildEntry]
}

struct FolderTreeScanResult: Sendable {
    let records: [String: CachedFolderRecord]
    let scannedFiles: Int
    let scannedBytes: Int64
}

/// Сводка прямых элементов корневого каталога для мгновенного показа при старте сканирования.
struct DirectRootPlan {
    let url: URL
    let dirMTime: TimeInterval
    let dirModDate: Date
    let directFiles: [CachedChildEntry]
    let directSubdirs: [(url: URL, path: String, name: String, modDate: Date)]
    let directFileBytes: Int64
    let directFileCount: Int
}

/// Накопитель живого прогрессивного снимка дерева размеров во время фонового DFS-обхода.
struct LiveScanAccumulator {
    let rootURL: URL
    let rootModDate: Date
    private let directFileNodes: [FolderSizeNode]
    private let subdirOrder: [(url: URL, path: String, name: String, modDate: Date)]
    private var pendingPaths: Set<String>
    private var completedChildren: [String: FolderSizeNode] = [:]
    private var activeSubdirPath: String?
    private var activeSubdirBytes: Int64 = 0
    private var activeSubdirItems: Int = 0

    init(plan: DirectRootPlan) {
        self.rootURL = plan.url
        self.rootModDate = plan.dirModDate
        self.directFileNodes = plan.directFiles.map {
            FolderSizeNode(
                url: $0.url, name: $0.name, isDirectory: false,
                sizeBytes: $0.sizeBytes, logicalSizeBytes: $0.logicalSizeBytes,
                itemCount: $0.itemCount, modificationDate: $0.modificationDate
            )
        }
        self.subdirOrder = plan.directSubdirs
        self.pendingPaths = Set(plan.directSubdirs.map(\.path))
    }

    mutating func beginSubdir(_ path: String) {
        activeSubdirPath = path
        activeSubdirBytes = 0
        activeSubdirItems = 0
    }

    mutating func updateActiveSubdir(bytes: Int64, items: Int) {
        activeSubdirBytes = bytes
        activeSubdirItems = items
    }

    mutating func completeSubdir(
        path: String,
        url: URL,
        name: String,
        sizeBytes: Int64,
        itemCount: Int,
        modDate: Date,
        collected: [String: CachedFolderRecord]
    ) {
        pendingPaths.remove(path)
        if activeSubdirPath == path { activeSubdirPath = nil }
        let key = FolderSizeTreeScanner.cacheKey(for: url)
        let children: [FolderSizeNode]
        if let rec = collected[key] {
            children = Self.assembleChildren(from: rec, collected: collected, depth: 1, maxDepth: 3)
        } else {
            children = []
        }
        completedChildren[path] = FolderSizeNode(
            url: url, name: name, isDirectory: true,
            sizeBytes: sizeBytes, itemCount: itemCount,
            modificationDate: modDate, children: children
        )
    }

    func makeSnapshot(from collected: [String: CachedFolderRecord]) -> (node: FolderSizeNode, scanningPaths: Set<String>) {
        var children = directFileNodes
        for sub in subdirOrder {
            if let done = completedChildren[sub.path] {
                children.append(done)
            } else if sub.path == activeSubdirPath {
                let partialChildren: [FolderSizeNode]
                if let rec = collected[sub.path] {
                    partialChildren = Self.assembleChildren(from: rec, collected: collected, depth: 1, maxDepth: 3)
                } else {
                    partialChildren = []
                }
                children.append(FolderSizeNode(
                    url: sub.url, name: sub.name, isDirectory: true,
                    sizeBytes: activeSubdirBytes, itemCount: activeSubdirItems,
                    modificationDate: sub.modDate, children: partialChildren
                ))
            } else {
                children.append(FolderSizeNode(
                    url: sub.url, name: sub.name, isDirectory: true,
                    sizeBytes: 0, itemCount: 0, modificationDate: sub.modDate
                ))
            }
        }
        children.sort { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes > rhs.sizeBytes }
            let lhsPending = lhs.isDirectory && pendingPaths.contains(lhs.url.standardizedFileURL.path)
            let rhsPending = rhs.isDirectory && pendingPaths.contains(rhs.url.standardizedFileURL.path)
            if lhsPending != rhsPending { return !lhsPending }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        let totalBytes = children.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let totalItems = children.reduce(0) { $0 + $1.itemCount }
        let name = rootURL.lastPathComponent.isEmpty ? rootURL.path : rootURL.lastPathComponent
        let rootNode = FolderSizeNode(
            url: rootURL, name: name, isDirectory: true,
            sizeBytes: totalBytes, itemCount: totalItems,
            modificationDate: rootModDate, children: children
        )
        return (rootNode, pendingPaths)
    }

    private static func assembleChildren(
        from record: CachedFolderRecord,
        collected: [String: CachedFolderRecord],
        depth: Int,
        maxDepth: Int
    ) -> [FolderSizeNode] {
        guard depth < maxDepth else { return [] }
        return record.directChildren.map { entry in
            let subChildren: [FolderSizeNode]
            if entry.isDirectory, let subRec = collected[FolderSizeTreeScanner.cacheKey(for: entry.url)] {
                subChildren = assembleChildren(from: subRec, collected: collected, depth: depth + 1, maxDepth: maxDepth)
            } else {
                subChildren = []
            }
            return FolderSizeNode(
                url: entry.url, name: entry.name, isDirectory: entry.isDirectory,
                sizeBytes: entry.sizeBytes, logicalSizeBytes: entry.logicalSizeBytes,
                itemCount: entry.itemCount, modificationDate: entry.modificationDate,
                children: subChildren
            )
        }
    }

    static func scanDirectRootEntries(
        rootURL: URL,
        dirStat: stat,
        scanningRootIsSlash: Bool,
        skippedAbsolutePaths: Set<String>,
        excludedPaths: Set<String>,
        shouldSkipMount: (String, dev_t) -> Bool
    ) -> DirectRootPlan? {
        let path = rootURL.path
        guard let dirPtr = Darwin.opendir(path) else { return nil }
        defer { Darwin.closedir(dirPtr) }

        let dirMTime = Double(dirStat.st_mtimespec.tv_sec) + Double(dirStat.st_mtimespec.tv_nsec) / 1_000_000_000.0
        let dirModDate = Date(timeIntervalSince1970: dirMTime)
        let prefix = path == "/" ? "/" : path + "/"
        var files: [CachedChildEntry] = []
        var subdirs: [(url: URL, path: String, name: String, modDate: Date)] = []
        var fileBytes: Int64 = 0
        var fileCount = 0

        while let entryPtr = Darwin.readdir(dirPtr) {
            let name = withUnsafePointer(to: &entryPtr.pointee.d_name) { ptr -> String in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            let childPath = prefix + name
            if excludedPaths.contains(childPath) { continue }
            if scanningRootIsSlash && skippedAbsolutePaths.contains(childPath) { continue }
            var st = stat()
            guard Darwin.lstat(childPath, &st) == 0 else { continue }
            if shouldSkipMount(childPath, st.st_dev) { continue }
            let type = st.st_mode & S_IFMT
            let childURL = URL(fileURLWithPath: childPath, isDirectory: type == S_IFDIR)
            let modDate = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0)
            if type == S_IFDIR {
                subdirs.append((url: childURL, path: childURL.standardizedFileURL.path, name: name, modDate: modDate))
            } else if type == S_IFREG {
                let logicalSize = max(0, Int64(st.st_size))
                let allocated = max(0, Int64(st.st_blocks) * 512)
                let physical = (logicalSize >= 4096 && allocated < logicalSize) ? allocated : logicalSize
                fileBytes += physical
                fileCount += 1
                files.append(CachedChildEntry(url: childURL, name: name, isDirectory: false, sizeBytes: physical, logicalSizeBytes: logicalSize, itemCount: 1, modificationDate: modDate))
            }
        }
        return DirectRootPlan(url: rootURL, dirMTime: dirMTime, dirModDate: dirModDate, directFiles: files, directSubdirs: subdirs, directFileBytes: fileBytes, directFileCount: fileCount)
    }

    static func runLiveRootScan(
        plan: DirectRootPlan,
        currentCounters: () -> (Int, Int64),
        makeSnapshot: (LiveScanAccumulator) -> (FolderSizeNode, Set<String>),
        emit: (Int, Int64, FolderSizeNode, Set<String>) -> Void,
        beginSubdir: (LiveScanAccumulator, Int, Int64) -> Void,
        scanSubdir: (URL) throws -> (bytes: Int64, items: Int, mtime: TimeInterval, modDate: Date),
        completeSubdir: (inout LiveScanAccumulator, (url: URL, path: String, name: String, modDate: Date), Int64, Int, Date) -> Void,
        afterSubdir: (LiveScanAccumulator) -> Void
    ) throws -> CachedFolderRecord {
        var acc = LiveScanAccumulator(plan: plan)
        let initCounts = currentCounters()
        let initial = makeSnapshot(acc)
        emit(initCounts.0, initCounts.1, initial.0, initial.1)
        var rootChildren = plan.directFiles
        var totalBytes = plan.directFileBytes
        var totalItems = plan.directFileCount
        for sub in plan.directSubdirs {
            let start = currentCounters()
            acc.beginSubdir(sub.path)
            beginSubdir(acc, start.0, start.1)
            let res = try scanSubdir(sub.url)
            totalBytes += res.bytes
            totalItems += res.items
            rootChildren.append(CachedChildEntry(
                url: sub.url, name: sub.name, isDirectory: true,
                sizeBytes: res.bytes, itemCount: res.items, modificationDate: res.modDate
            ))
            completeSubdir(&acc, sub, res.bytes, res.items, res.modDate)
            afterSubdir(acc)
            let nowCounts = currentCounters()
            let snap = makeSnapshot(acc)
            emit(nowCounts.0, nowCounts.1, snap.0, snap.1)
        }
        rootChildren.sort { $0.sizeBytes > $1.sizeBytes }
        return CachedFolderRecord(
            url: plan.url, totalBytes: totalBytes, itemCount: totalItems,
            dirMTime: plan.dirMTime, modificationDate: plan.dirModDate, directChildren: rootChildren
        )
    }
}
