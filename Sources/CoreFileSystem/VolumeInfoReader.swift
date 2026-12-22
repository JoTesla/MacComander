import CoreModels
import Darwin
import Foundation

/// Тип тома или точки быстрого доступа.
public enum VolumeKind: String, Codable, Hashable, Sendable {
    case root
    case home
    case external
    case network
    case icloud
    case volume
}

/// Информация о доступном томе или разделе.
public struct VolumeEntry: Identifiable, Hashable, Sendable {
    public let id: URL
    public let name: String
    public let url: URL
    public let kind: VolumeKind
    public let availableBytes: Int64
    public let totalBytes: Int64
    public let isEjectable: Bool

    public var displayName: String {
        kind == .home ? L10n.t("volume.home", "Домой") : name
    }

    public init(
        url: URL,
        name: String,
        kind: VolumeKind,
        availableBytes: Int64,
        totalBytes: Int64,
        isEjectable: Bool = false
    ) {
        self.id = url
        self.name = name
        self.url = url
        self.kind = kind
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
        self.isEjectable = isEjectable
    }
}

/// Чтение списка томов и свободного/общего места на диске.
public struct VolumeInfoReader: Sendable {
    public init() {}

    /// Мгновенно возвращает базовые локальные точки (`Домой` и `/`) без обращения к `/Volumes`.
    public func baseLocalVolumes() -> [VolumeEntry] {
        let homeURL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let rootURL = URL(fileURLWithPath: "/").standardizedFileURL
        return [
            VolumeEntry(url: homeURL, name: L10n.t("volume.home", "Домой"), kind: .home, availableBytes: 0, totalBytes: 0),
            VolumeEntry(url: rootURL, name: "Macintosh HD", kind: .root, availableBytes: 0, totalBytes: 0)
        ]
    }

    /// Возвращает пару `(свободно байт, всего байт)` для указанного пути с фолбэком на `statfs` для exFAT/FAT32.
    public func diskSpace(at url: URL) -> (availableBytes: Int64, totalBytes: Int64) {
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]
        let (importantUsage, standardAvailable, totalCapacity) = autoreleasepool {
            let values = try? url.resourceValues(forKeys: keys)
            return (
                values?.volumeAvailableCapacityForImportantUsage,
                values?.volumeAvailableCapacity,
                values?.volumeTotalCapacity
            )
        }
        let resolved = Self.resolveDiskSpace(
            importantUsage: importantUsage,
            standardAvailable: standardAvailable,
            totalCapacity: totalCapacity
        ) {
            var st = Darwin.statfs()
            let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC)
            if fd >= 0 {
                defer { _ = Darwin.close(fd) }
                if Darwin.fstatfs(fd, &st) == 0 {
                    let blockSize = Int64(st.f_bsize)
                    return (Int64(st.f_bavail) * blockSize, Int64(st.f_blocks) * blockSize)
                }
            }
            return autoreleasepool {
                guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: url.path) else {
                    return (0, 0)
                }
                let avail = (attrs[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
                let total = (attrs[.systemSize] as? NSNumber)?.int64Value ?? 0
                return (avail, total)
            }
        }
        return (resolved.available, resolved.total)
    }

    internal static func resolveDiskSpace(
        importantUsage: Int64?,
        standardAvailable: Int?,
        totalCapacity: Int?,
        statfsFallback: () -> (available: Int64, total: Int64)
    ) -> (available: Int64, total: Int64) {
        let totalFromURL = totalCapacity.map { Int64($0) } ?? 0
        if let important = importantUsage, important > 0 {
            let total = totalFromURL > 0 ? totalFromURL : statfsFallback().total
            return (important, max(0, total))
        }
        if let standard = standardAvailable, standard > 0 {
            let total = totalFromURL > 0 ? totalFromURL : statfsFallback().total
            return (Int64(standard), max(0, total))
        }
        let fallback = statfsFallback()
        let resolvedTotal = totalFromURL > 0 ? totalFromURL : fallback.total
        return (max(0, fallback.available), max(0, resolvedTotal))
    }

    /// Асинхронно вычисляет свободное место на выделенной очереди вне пула Swift Concurrency.
    public func diskSpaceAsync(at url: URL) async throws -> (availableBytes: Int64, totalBytes: Int64) {
        let target = url.standardizedFileURL
        return try await BlockingIOExecutor.run(label: "com.maccomander.fs.diskspace.\(UUID().uuidString)", qos: .utility) { _ in
            self.diskSpace(at: target)
        }
    }

    /// Асинхронно загружает список всех томов вне главного потока и пула Swift Concurrency.
    public func availableVolumesAsync() async throws -> [VolumeEntry] {
        try await BlockingIOExecutor.run(label: "com.maccomander.fs.volumes.\(UUID().uuidString)", qos: .utility) { _ in
            self.availableVolumes()
        }
    }

    /// Возвращает список доступных томов и точек быстрого доступа.
    public func availableVolumes() -> [VolumeEntry] {
        let fm = FileManager.default
        var entries: [VolumeEntry] = []
        var seenPaths = Set<String>()

        func appendVolume(url: URL, name: String, kind: VolumeKind, isEjectable: Bool = false) {
            let standardized = url.standardizedFileURL
            guard fm.fileExists(atPath: standardized.path), seenPaths.insert(standardized.path).inserted else {
                return
            }
            let space = diskSpace(at: standardized)
            entries.append(
                VolumeEntry(
                    url: standardized,
                    name: name,
                    kind: kind,
                    availableBytes: space.availableBytes,
                    totalBytes: space.totalBytes,
                    isEjectable: isEjectable
                )
            )
        }

        let homeURL = fm.homeDirectoryForCurrentUser
        appendVolume(url: homeURL, name: L10n.t("volume.home", "Домой"), kind: .home)

        let rootURL = URL(fileURLWithPath: "/")
        let rootName = (try? rootURL.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
        appendVolume(url: rootURL, name: rootName, kind: .root)

        let icloudURL = homeURL
            .appendingPathComponent("Library")
            .appendingPathComponent("Mobile Documents")
            .appendingPathComponent("com~apple~CloudDocs")
        if fm.fileExists(atPath: icloudURL.path) {
            appendVolume(url: icloudURL, name: "iCloud Drive", kind: .icloud)
        }

        let resourceKeys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeIsRemovableKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeIsEjectableKey
        ]
        let mounted = fm.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(resourceKeys),
            options: [.skipHiddenVolumes]
        ) ?? []

        for url in mounted {
            let values = try? url.resourceValues(forKeys: resourceKeys)
            let name = values?.volumeName ?? url.lastPathComponent
            let isNetwork = values?.volumeIsLocal == false
            let isExternal = (values?.volumeIsRemovable == true) || (values?.volumeIsInternal == false)
            let kind: VolumeKind = isNetwork ? .network : (isExternal ? .external : .volume)
            let ejectable = isNetwork || (values?.volumeIsEjectable == true) || (values?.volumeIsRemovable == true)
            appendVolume(url: url, name: name, kind: kind, isEjectable: ejectable)
        }

        return entries
    }
}
