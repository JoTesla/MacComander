import Foundation

/// POSIX-права доступа и тип файла из поля `st_mode`.
public struct FilePermissions: Hashable, Codable, Sendable {
    public let mode: UInt16

    public init(mode: UInt16) {
        self.mode = mode
    }

    /// Признак наличия хотя бы одного бита исполнения (`u+x`, `g+x`, `o+x`).
    public var isExecutable: Bool {
        (mode & 0o111) != 0
    }

    /// Строковое представление в формате `drwxr-xr-x`.
    public var symbolicString: String {
        var result = ""
        result.reserveCapacity(10)

        let fileType = mode & 0o170000
        switch fileType {
        case 0o040000:
            result.append("d")
        case 0o120000:
            result.append("l")
        case 0o020000:
            result.append("c")
        case 0o060000:
            result.append("b")
        case 0o010000:
            result.append("p")
        case 0o140000:
            result.append("s")
        default:
            result.append("-")
        }

        let bits: [(UInt16, Character)] = [
            (0o400, "r"), (0o200, "w"), (0o100, "x"),
            (0o040, "r"), (0o020, "w"), (0o010, "x"),
            (0o004, "r"), (0o002, "w"), (0o001, "x")
        ]

        for (mask, char) in bits {
            result.append((mode & mask) != 0 ? char : "-")
        }

        return result
    }
}

/// Абстрактное расположение элемента в виртуальной файловой системе.
public enum VFSLocation: Hashable, Codable, Sendable {
    case local(URL)
    case archive(archiveURL: URL, innerPath: String)
    case remote(profileID: UUID, path: String)
    case searchResults(id: UUID, title: String)

    /// Строковое представление пути для отображения и формирования идентификатора.
    public var displayPath: String {
        switch self {
        case .local(let url):
            return url.path
        case .archive(let archiveURL, let innerPath):
            let normalized = innerPath.hasPrefix("/") ? String(innerPath.dropFirst()) : innerPath
            return "\(archiveURL.path)::\(normalized)"
        case .remote(let profileID, let path):
            return "remote://\(profileID.uuidString)\(path.hasPrefix("/") ? path : "/\(path)")"
        case .searchResults(let id, let title):
            return "search://\(id.uuidString)/\(title)"
        }
    }
}

/// Элемент списка файлов в панели MacComander.
public struct FileItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let stem: String
    public let fileExtension: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let isHidden: Bool
    public let isParentEntry: Bool
    public let size: Int64?
    public let modificationDate: Date
    public let permissions: FilePermissions
    public let location: VFSLocation
    public let symlinkTarget: String?

    public init(
        id: String? = nil,
        name: String,
        stem: String? = nil,
        fileExtension: String? = nil,
        isDirectory: Bool,
        isSymlink: Bool = false,
        isHidden: Bool? = nil,
        isParentEntry: Bool = false,
        size: Int64? = nil,
        modificationDate: Date = Date(timeIntervalSince1970: 0),
        permissions: FilePermissions = FilePermissions(mode: 0o100644),
        location: VFSLocation,
        symlinkTarget: String? = nil
    ) {
        let resolvedParts = Self.splitFileName(name, isDirectory: isDirectory, isParentEntry: isParentEntry)
        self.id = id ?? "\(location.displayPath)#\(name)"
        self.name = name
        self.stem = stem ?? resolvedParts.stem
        self.fileExtension = (fileExtension ?? resolvedParts.fileExtension).lowercased()
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.isHidden = isHidden ?? (!isParentEntry && name.hasPrefix("."))
        self.isParentEntry = isParentEntry
        self.size = size
        self.modificationDate = modificationDate
        self.permissions = permissions
        self.location = location
        self.symlinkTarget = symlinkTarget
    }

    /// Человекочитаемый размер для колонки панели.
    public var formattedSize: String {
        if isParentEntry {
            return ""
        }
        if isDirectory, size == nil {
            return "<DIR>"
        }
        guard let size else {
            return ""
        }
        return L10n.formatBytes(size)
    }

    /// Разделение имени на основу и расширение с учетом скрытых файлов (dotfiles).
    public static func splitFileName(
        _ name: String,
        isDirectory: Bool,
        isParentEntry: Bool
    ) -> (stem: String, fileExtension: String) {
        if isParentEntry || isDirectory {
            if isDirectory && name.hasSuffix(".app") {
                let nsName = name as NSString
                return (nsName.deletingPathExtension, nsName.pathExtension)
            }
            return (name, "")
        }

        if name.hasPrefix(".") {
            let withoutLeadingDot = name.dropFirst()
            if !withoutLeadingDot.contains(".") {
                return (name, "")
            }
        }

        let nsName = name as NSString
        return (nsName.deletingPathExtension, nsName.pathExtension)
    }

    public var isAppBundle: Bool {
        isDirectory && name.lowercased().hasSuffix(".app")
    }

    public var isFolderForSorting: Bool {
        isDirectory && !isAppBundle
    }

    /// Фабрика служебной записи перехода в родительскую директорию (`..`).
    public static func parentEntry(at location: VFSLocation) -> FileItem {
        FileItem(
            id: "\(location.displayPath)#..",
            name: "..",
            stem: "..",
            fileExtension: "",
            isDirectory: true,
            isSymlink: false,
            isHidden: false,
            isParentEntry: true,
            size: nil,
            modificationDate: Date(timeIntervalSince1970: 0),
            permissions: FilePermissions(mode: 0o040755),
            location: location
        )
    }
}
