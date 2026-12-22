import Foundation

/// Протокол удаленного подключения.
public enum RemoteProtocol: String, CaseIterable, Codable, Hashable, Sendable {
    case sftp
    case ftp
    case smb

    /// Порт по умолчанию для выбранного протокола.
    public var defaultPort: Int {
        switch self {
        case .sftp: return 22
        case .ftp: return 21
        case .smb: return 445
        }
    }

    /// Человекочитаемое имя протокола.
    public var displayName: String {
        rawValue.uppercased()
    }
}

/// Профиль удаленного подключения без хранения пароля в открытом виде.
public struct RemoteConnectionProfile: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var protocolType: RemoteProtocol
    public var host: String
    public var port: Int
    public var username: String
    public var initialPath: String
    public var useAnonymous: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        protocolType: RemoteProtocol,
        host: String,
        port: Int? = nil,
        username: String = "",
        initialPath: String = "/",
        useAnonymous: Bool = false
    ) {
        self.id = id
        self.name = name
        self.protocolType = protocolType
        self.host = host
        self.port = port ?? protocolType.defaultPort
        self.username = username
        self.initialPath = initialPath
        self.useAnonymous = useAnonymous
    }
}

/// Ошибки виртуальной файловой системы.
public enum VFSError: Error, LocalizedError, Sendable {
    case notFound(String)
    case permissionDenied(String)
    case alreadyExists(String)
    case unsupportedOperation(String)
    case invalidLocation(String)
    case authenticationFailed(String)
    case connectionFailed(String)
    case archiveCorrupted(String)
    case cancelled
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let path):
            return L10n.f("vfs.err.not_found", "Объект не найден: %@", path)
        case .permissionDenied(let path):
            return L10n.f("vfs.err.permission_denied", "Недостаточно прав доступа: %@", path)
        case .alreadyExists(let path):
            return L10n.f("vfs.err.already_exists", "Объект уже существует: %@", path)
        case .unsupportedOperation(let reason):
            return L10n.f("vfs.err.unsupported", "Операция не поддерживается: %@", reason)
        case .invalidLocation(let details):
            return L10n.f("vfs.err.invalid_location", "Некорректный путь: %@", details)
        case .authenticationFailed(let host):
            return L10n.f("vfs.err.auth_failed", "Ошибка аутентификации на сервере: %@", host)
        case .connectionFailed(let details):
            return L10n.f("vfs.err.connection_failed", "Ошибка подключения: %@", details)
        case .archiveCorrupted(let path):
            return L10n.f("vfs.err.archive_corrupted", "Архив поврежден или имеет неподдерживаемый формат: %@", path)
        case .cancelled:
            return L10n.t("vfs.err.cancelled", "Операция отменена пользователем")
        case .ioError(let message):
            return L10n.f("vfs.err.io", "Ошибка ввода-вывода: %@", message)
        }
    }
}

/// Единый асинхронный контракт провайдера виртуальной файловой системы.
public protocol VFSProvider: Sendable {
    /// Чтение содержимого директории по указанному расположению.
    func listDirectory(at location: VFSLocation, includeHidden: Bool) async throws -> [FileItem]

    /// Получение метаданных конкретного объекта.
    func metadata(for location: VFSLocation) async throws -> FileItem

    /// Создание новой директории.
    func createDirectory(named name: String, in parent: VFSLocation) async throws -> VFSLocation

    /// Удаление элемента.
    func deleteItem(at location: VFSLocation) async throws

    /// Переименование элемента внутри текущей директории.
    func renameItem(at location: VFSLocation, to newName: String) async throws -> VFSLocation

    /// Проверка существования объекта.
    func exists(at location: VFSLocation) async -> Bool
}
