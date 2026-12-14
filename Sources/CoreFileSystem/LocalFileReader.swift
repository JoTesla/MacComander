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

    /// Возвращает пару `(свободно байт, всего байт)` для указанного пути.
    public func diskSpace(at url: URL) -> (availableBytes: Int64, totalBytes: Int64) {
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else {
            return (0, 0)
        }
        let available = values.volumeAvailableCapacityForImportantUsage
            ?? values.volumeAvailableCapacity.map { Int64($0) }
            ?? 0
        let total = values.volumeTotalCapacity.map { Int64($0) } ?? 0
        return (available, total)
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
        appendVolume(url: homeURL, name: "Домой", kind: .home)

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

/// Асинхронный читатель локальной файловой системы на базе `FileManager` и POSIX `lstat`.
public struct LocalFileReader: Sendable {
    public init() {}

    /// Читает содержимое директории, синтезируя `..` для всех папок кроме `/`.
    public func readDirectory(at url: URL, includeHidden: Bool = false) async throws -> [FileItem] {
        try Task.checkCancellation()
        let directoryURL = url.standardizedFileURL

        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: directoryURL.path, isDirectory: &isDir) else {
                throw VFSError.notFound(directoryURL.path)
            }
            guard isDir.boolValue else {
                throw VFSError.invalidLocation("Путь не является директорией: \(directoryURL.path)")
            }

            let names: [String]
            do {
                names = try fm.contentsOfDirectory(atPath: directoryURL.path)
            } catch {
                throw Self.mapError(error, path: directoryURL.path)
            }

            var items: [FileItem] = []
            items.reserveCapacity(names.count + 1)

            if directoryURL.path != "/" {
                let parentURL = directoryURL.deletingLastPathComponent()
                items.append(FileItem.parentEntry(at: .local(parentURL)))
            }

            for name in names {
                try Task.checkCancellation()
                let childURL = directoryURL.appendingPathComponent(name)
                guard case .success(let item) = Self.buildFileItemResult(at: childURL, name: name) else {
                    continue
                }
                if !includeHidden && item.isHidden {
                    continue
                }
                items.append(item)
            }

            return items
        }

        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Возвращает метаданные конкретного файла или папки через `Darwin.lstat`.
    public func readItem(at url: URL) throws -> FileItem {
        let standardized = url.standardizedFileURL
        return try Self.buildFileItemResult(at: standardized, name: standardized.lastPathComponent).get()
    }

    /// Создает `FileItem` из POSIX `lstat` и `readlink`, фиксируя `errno` сразу после `lstat`.
    static func buildFileItemResult(at url: URL, name: String) -> Result<FileItem, VFSError> {
        var st = Darwin.stat()
        guard Darwin.lstat(url.path, &st) == 0 else {
            return .failure(errnoToVFSError(errno, path: url.path))
        }

        let rawMode = st.st_mode
        let fileType = rawMode & mode_t(S_IFMT)
        let isSymlink = fileType == mode_t(S_IFLNK)
        var isDirectory = fileType == mode_t(S_IFDIR)
        var symlinkTarget: String?

        if isSymlink {
            symlinkTarget = readSymlinkTarget(at: url.path)
            var targetStat = Darwin.stat()
            if Darwin.fstatat(AT_FDCWD, url.path, &targetStat, 0) == 0 {
                isDirectory = (targetStat.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
            }
        }

        let permissions = FilePermissions(mode: UInt16(rawMode & 0o177777))
        let isHiddenFlag = (st.st_flags & UInt32(UF_HIDDEN)) != 0
        let isHidden = isHiddenFlag || name.hasPrefix(".") || name == ".DS_Store"
        let modTime = TimeInterval(st.st_mtimespec.tv_sec)
            + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        let size: Int64? = isDirectory ? nil : Int64(st.st_size)

        return .success(FileItem(
            name: name,
            isDirectory: isDirectory,
            isSymlink: isSymlink,
            isHidden: isHidden,
            isParentEntry: false,
            size: size,
            modificationDate: Date(timeIntervalSince1970: modTime),
            permissions: permissions,
            location: .local(url),
            symlinkTarget: symlinkTarget
        ))
    }

    private static func readSymlinkTarget(at path: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = Darwin.readlink(path, &buffer, buffer.count - 1)
        guard length > 0 else {
            return nil
        }
        let bytes = buffer.prefix(length).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func mapError(_ error: Error, path: String) -> VFSError {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileReadNoPermissionError:
                return .permissionDenied(path)
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return .notFound(path)
            default:
                break
            }
        }
        return .ioError("\(path): \(error.localizedDescription)")
    }

    private static func errnoToVFSError(_ code: Int32, path: String) -> VFSError {
        switch code {
        case ENOENT:
            return .notFound(path)
        case EACCES, EPERM:
            return .permissionDenied(path)
        default:
            return .ioError("\(path): \(String(cString: Darwin.strerror(code)))")
        }
    }
}
