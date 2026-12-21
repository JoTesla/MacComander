import Darwin
import Foundation

/// Узел дерева размеров файлов и директорий для анализатора диска и кэша.
public struct FolderSizeNode: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let sizeBytes: Int64
    public let logicalSizeBytes: Int64
    public let itemCount: Int
    public let modificationDate: Date
    public let children: [FolderSizeNode]

    public var id: String { url.standardizedFileURL.path }
    public var isSparse: Bool { !isDirectory && logicalSizeBytes > sizeBytes }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        sizeBytes: Int64,
        logicalSizeBytes: Int64? = nil,
        itemCount: Int,
        modificationDate: Date,
        children: [FolderSizeNode] = []
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.logicalSizeBytes = logicalSizeBytes ?? sizeBytes
        self.itemCount = itemCount
        self.modificationDate = modificationDate
        self.children = children
    }
}

/// Описание примонтированного внешнего или сетевого тома для фильтрации сканирования.
public struct MountedExternalVolume: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isNetwork: Bool

    public init(url: URL, name: String, isNetwork: Bool) {
        let normalized = url.standardizedFileURL
        self.id = normalized.path
        self.url = normalized
        self.name = name
        self.isNetwork = isNetwork
    }
}

/// Прогресс фонового рекурсивного сканирования дерева размеров папок.
public struct FolderScanProgress: Sendable {
    public let scannedFiles: Int
    public let scannedBytes: Int64
    public let isComplete: Bool
    public let rootSnapshot: FolderSizeNode?

    public init(scannedFiles: Int, scannedBytes: Int64, isComplete: Bool, rootSnapshot: FolderSizeNode?) {
        self.scannedFiles = scannedFiles
        self.scannedBytes = scannedBytes
        self.isComplete = isComplete
        self.rootSnapshot = rootSnapshot
    }
}

struct CachedChildEntry: Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let sizeBytes: Int64
    let logicalSizeBytes: Int64
    let itemCount: Int
    let modificationDate: Date

    init(
        url: URL,
        name: String,
        isDirectory: Bool,
        sizeBytes: Int64,
        logicalSizeBytes: Int64? = nil,
        itemCount: Int,
        modificationDate: Date
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.logicalSizeBytes = logicalSizeBytes ?? sizeBytes
        self.itemCount = itemCount
        self.modificationDate = modificationDate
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

private struct DeviceInode: Hashable, Sendable {
    let dev: dev_t
    let ino: ino_t
}

/// POSIX-сканер дерева директорий для `FolderSizeCache` (без следования по симлинкам и с защитой от циклов).
public enum FolderSizeTreeScanner {
    private static let skippedAbsolutePaths: Set<String> = ["/dev", "/System/Volumes/Data"]

    public static func mountedExternalVolumes() -> [MountedExternalVolume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else { return [] }
        return urls.compactMap { url -> MountedExternalVolume? in
            let std = url.standardizedFileURL
            if std.path == "/" { return nil }
            let vals = try? std.resourceValues(forKeys: Set(keys))
            if vals?.volumeIsRootFileSystem == true { return nil }
            let name = vals?.volumeName ?? (std.lastPathComponent.isEmpty ? std.path : std.lastPathComponent)
            let isNetwork = vals?.volumeIsLocal == false
            return MountedExternalVolume(url: std, name: name, isNetwork: isNetwork)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func cacheKey(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    static func directoryMTime(at url: URL) -> TimeInterval {
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0 else { return -1 }
        return Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
    }

    static func performTreeScan(
        at rootURL: URL,
        excludedPaths: Set<String> = [],
        includedMountPaths: Set<String> = [],
        onProgress: (@Sendable (Int, Int64) -> Void)? = nil
    ) async throws -> FolderTreeScanResult {
        try await BlockingIOExecutor.run(label: "com.maccomander.fs.treescan", qos: .utility) { isCancelled in
            let normalizedRoot = rootURL.standardizedFileURL
            let scanningRootIsSlash = normalizedRoot.path == "/"
            var rootStat = stat()
            let hasRootStat = Darwin.lstat(normalizedRoot.path, &rootStat) == 0
            let rootDev = hasRootStat ? rootStat.st_dev : 0
            let normalizedExcluded = Set(excludedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
            let normalizedIncluded = Set(includedMountPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })

            var collected: [String: CachedFolderRecord] = [:]
            var visitedDirs = Set<DeviceInode>()
            var scannedFiles = 0
            var scannedBytes: Int64 = 0
            var lastEmit = ContinuousClock.now
            let clock = ContinuousClock()

            func shouldSkipMount(path: String, dev: dev_t) -> Bool {
                guard scanningRootIsSlash, hasRootStat else { return false }
                return path.hasPrefix("/Volumes/") && dev != rootDev && !normalizedIncluded.contains(path)
            }

            func scanFolder(_ url: URL) throws -> (bytes: Int64, items: Int, mtime: TimeInterval, modDate: Date) {
                if isCancelled() || Task.isCancelled { throw CancellationError() }
                let stdURL = url.standardizedFileURL
                let path = stdURL.path
                if normalizedExcluded.contains(path) { return (0, 0, 0, .distantPast) }
                if scanningRootIsSlash && Self.skippedAbsolutePaths.contains(path) {
                    return (0, 0, 0, .distantPast)
                }

                var st = stat()
                guard Darwin.lstat(path, &st) == 0 else { return (0, 0, 0, .distantPast) }
                if shouldSkipMount(path: path, dev: st.st_dev) { return (0, 0, 0, .distantPast) }
                let fileType = st.st_mode & S_IFMT
                if fileType == S_IFLNK || fileType != S_IFDIR {
                    return (0, 0, 0, .distantPast)
                }
                guard visitedDirs.insert(DeviceInode(dev: st.st_dev, ino: st.st_ino)).inserted else {
                    return (0, 0, 0, .distantPast)
                }

                let dirMTime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
                let dirModDate = Date(timeIntervalSince1970: dirMTime)
                var totalBytes: Int64 = 0
                var totalItems = 0
                var directChildren: [CachedChildEntry] = []

                guard let dirPtr = Darwin.opendir(path) else {
                    return (0, 0, dirMTime, dirModDate)
                }
                defer { Darwin.closedir(dirPtr) }

                let childPrefix = path == "/" ? "/" : path + "/"
                while let entryPtr = Darwin.readdir(dirPtr) {
                    if isCancelled() || Task.isCancelled { throw CancellationError() }
                    let name = withUnsafePointer(to: &entryPtr.pointee.d_name) { ptr -> String in
                        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                            String(cString: $0)
                        }
                    }
                    if name == "." || name == ".." { continue }
                    let childPath = childPrefix + name
                    if normalizedExcluded.contains(childPath) { continue }
                    if scanningRootIsSlash && Self.skippedAbsolutePaths.contains(childPath) { continue }

                    var childStat = stat()
                    guard Darwin.lstat(childPath, &childStat) == 0 else { continue }
                    if shouldSkipMount(path: childPath, dev: childStat.st_dev) { continue }
                    let childType = childStat.st_mode & S_IFMT
                    let childURL = URL(fileURLWithPath: childPath, isDirectory: childType == S_IFDIR)
                    let childModDate = Date(
                        timeIntervalSince1970: Double(childStat.st_mtimespec.tv_sec)
                            + Double(childStat.st_mtimespec.tv_nsec) / 1_000_000_000.0
                    )

                    if childType == S_IFDIR {
                        let sub = try scanFolder(childURL)
                        totalBytes += sub.bytes
                        totalItems += sub.items
                        directChildren.append(
                            CachedChildEntry(
                                url: childURL, name: name, isDirectory: true,
                                sizeBytes: sub.bytes, itemCount: sub.items, modificationDate: sub.modDate
                            )
                        )
                    } else if childType == S_IFREG {
                        let logicalSize = max(0, Int64(childStat.st_size))
                        let allocatedBytes = max(0, Int64(childStat.st_blocks) * 512)
                        let physicalSize = (logicalSize >= 4096 && allocatedBytes < logicalSize) ? allocatedBytes : logicalSize
                        totalBytes += physicalSize
                        totalItems += 1
                        scannedFiles += 1
                        scannedBytes += physicalSize
                        directChildren.append(
                            CachedChildEntry(
                                url: childURL, name: name, isDirectory: false,
                                sizeBytes: physicalSize, logicalSizeBytes: logicalSize,
                                itemCount: 1, modificationDate: childModDate
                            )
                        )
                        if let onProgress, clock.now - lastEmit >= .milliseconds(120) {
                            lastEmit = clock.now
                            onProgress(scannedFiles, scannedBytes)
                        }
                    }
                }

                directChildren.sort { $0.sizeBytes > $1.sizeBytes }
                collected[path] = CachedFolderRecord(
                    url: stdURL, totalBytes: totalBytes, itemCount: totalItems,
                    dirMTime: dirMTime, modificationDate: dirModDate, directChildren: directChildren
                )
                return (totalBytes, totalItems, dirMTime, dirModDate)
            }

            _ = try scanFolder(normalizedRoot)
            return FolderTreeScanResult(records: collected, scannedFiles: scannedFiles, scannedBytes: scannedBytes)
        }
    }
}
