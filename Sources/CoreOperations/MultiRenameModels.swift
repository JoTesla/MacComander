import CoreModels
import Foundation

/// Режим преобразования регистра итогового имени файла.
public enum CaseTransformMode: String, CaseIterable, Codable, Sendable {
    case unchanged
    case lowercase
    case uppercase
    case firstUpper
    case titleCase

    public var displayName: String {
        switch self {
        case .unchanged: return L10n.t("rename.case.unchanged", "Без изменений")
        case .lowercase: return L10n.t("rename.case.lowercase", "нижний регистр")
        case .uppercase: return L10n.t("rename.case.uppercase", "ВЕРХНИЙ РЕГИСТР")
        case .firstUpper: return L10n.t("rename.case.first_upper", "Первая заглавная")
        case .titleCase: return L10n.t("rename.case.title_case", "Каждое Слово С Заглавной")
        }
    }

    public func apply(to text: String) -> String {
        switch self {
        case .unchanged:
            return text
        case .lowercase:
            return text.lowercased()
        case .uppercase:
            return text.uppercased()
        case .firstUpper:
            let lowered = text.lowercased()
            guard let first = lowered.first else { return lowered }
            return String(first).uppercased() + lowered.dropFirst()
        case .titleCase:
            return text.lowercased().capitalized
        }
    }
}

/// Правило группового переименования файлов по шаблонам.
public struct MultiRenameRule: Codable, Hashable, Sendable {
    public var nameTemplate: String
    public var extensionTemplate: String
    public var searchPattern: String
    public var replacePattern: String
    public var useRegex: Bool
    public var caseSensitiveSearch: Bool
    public var caseMode: CaseTransformMode
    public var counterStart: Int
    public var counterStep: Int
    public var counterDigits: Int
    public var dateTimeSource: Date?

    public init(
        nameTemplate: String = "[N]",
        extensionTemplate: String = "[E]",
        searchPattern: String = "",
        replacePattern: String = "",
        useRegex: Bool = false,
        caseSensitiveSearch: Bool = false,
        caseMode: CaseTransformMode = .unchanged,
        counterStart: Int = 1,
        counterStep: Int = 1,
        counterDigits: Int = 3,
        dateTimeSource: Date? = nil
    ) {
        self.nameTemplate = nameTemplate
        self.extensionTemplate = extensionTemplate
        self.searchPattern = searchPattern
        self.replacePattern = replacePattern
        self.useRegex = useRegex
        self.caseSensitiveSearch = caseSensitiveSearch
        self.caseMode = caseMode
        self.counterStart = counterStart
        self.counterStep = counterStep
        self.counterDigits = max(1, counterDigits)
        self.dateTimeSource = dateTimeSource
    }
}

/// Элемент предпросмотра группового переименования.
public struct MultiRenamePreviewItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let oldName: String
    public let newName: String
    public let hasCollision: Bool
    public let errorMessage: String?

    public var isChanged: Bool {
        oldName != newName
    }

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        oldName: String,
        newName: String,
        hasCollision: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL.standardizedFileURL
        self.oldName = oldName
        self.newName = newName
        self.hasCollision = hasCollision
        self.errorMessage = errorMessage
    }
}

/// Одна пара исходного и нового пути в транзакции `Undo`.
public struct RenameTransactionEntry: Codable, Hashable, Sendable {
    public let originalURL: URL
    public let renamedURL: URL

    public init(originalURL: URL, renamedURL: URL) {
        self.originalURL = originalURL.standardizedFileURL
        self.renamedURL = renamedURL.standardizedFileURL
    }
}

/// Завершённая транзакция группового переименования с поддержкой отката `Undo`.
public struct MultiRenameTransaction: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let entries: [RenameTransactionEntry]

    public init(id: UUID = UUID(), createdAt: Date = Date(), entries: [RenameTransactionEntry]) {
        self.id = id
        self.createdAt = createdAt
        self.entries = entries
    }
}
