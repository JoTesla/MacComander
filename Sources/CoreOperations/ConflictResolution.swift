import Foundation

/// Действие пользователя при конфликте имён во время копирования или перемещения.
public enum ConflictAction: Hashable, Sendable {
    case replace
    case replaceAll
    case skip
    case skipAll
    case rename(String)
    case overwriteOlder
}

/// Описание конфликта между исходным и целевым объектами.
public struct FileConflict: Identifiable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let destinationURL: URL
    public let sourceSize: Int64
    public let destinationSize: Int64
    public let sourceDate: Date
    public let destinationDate: Date
    public let isDirectory: Bool

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        destinationURL: URL,
        sourceSize: Int64,
        destinationSize: Int64,
        sourceDate: Date,
        destinationDate: Date,
        isDirectory: Bool
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.sourceSize = sourceSize
        self.destinationSize = destinationSize
        self.sourceDate = sourceDate
        self.destinationDate = destinationDate
        self.isDirectory = isDirectory
    }
}

/// Асинхронный обработчик конфликтов имён.
public typealias ConflictResolver = @Sendable (FileConflict) async throws -> ConflictAction

/// Состояние политики разрешения конфликтов в рамках одной операции.
public actor ConflictPolicySession {
    private enum StickyPolicy: Sendable {
        case replaceAll
        case skipAll
        case overwriteOlder
    }

    private var stickyPolicy: StickyPolicy?
    private let resolver: ConflictResolver

    public init(resolver: @escaping ConflictResolver) {
        self.resolver = resolver
    }

    /// Возвращает конкретное решение для конфликта с учётом ранее выбранной политики.
    public func resolve(_ conflict: FileConflict) async throws -> ConflictAction {
        if let stickyPolicy {
            switch stickyPolicy {
            case .replaceAll:
                return .replace
            case .skipAll:
                return .skip
            case .overwriteOlder:
                return conflict.sourceDate > conflict.destinationDate ? .replace : .skip
            }
        }

        let decision = try await resolver(conflict)
        switch decision {
        case .replaceAll:
            stickyPolicy = .replaceAll
            return .replace
        case .skipAll:
            stickyPolicy = .skipAll
            return .skip
        case .overwriteOlder:
            stickyPolicy = .overwriteOlder
            return conflict.sourceDate > conflict.destinationDate ? .replace : .skip
        case .replace, .skip, .rename:
            return decision
        }
    }
}
