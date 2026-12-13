import Foundation

/// Статус элемента при синхронизации каталогов.
public enum SyncStatus: String, Codable, Sendable {
    case copyToRight
    case copyToLeft
    case identical
    case different
    case conflict

    public var symbol: String {
        switch self {
        case .copyToRight: return "->"
        case .copyToLeft: return "<-"
        case .identical: return "="
        case .different: return "!="
        case .conflict: return "!"
        }
    }
}

/// Запись сравнения файла в двух каталогах.
public struct SyncEntry: Identifiable, Hashable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let leftURL: URL
    public let rightURL: URL
    public let leftSize: Int64?
    public let rightSize: Int64?
    public let leftDate: Date?
    public let rightDate: Date?
    public let status: SyncStatus
    public var selectedAction: SyncStatus

    public init(
        relativePath: String,
        leftURL: URL,
        rightURL: URL,
        leftSize: Int64?,
        rightSize: Int64?,
        leftDate: Date?,
        rightDate: Date?,
        status: SyncStatus,
        selectedAction: SyncStatus? = nil
    ) {
        self.relativePath = relativePath
        self.leftURL = leftURL.standardizedFileURL
        self.rightURL = rightURL.standardizedFileURL
        self.leftSize = leftSize
        self.rightSize = rightSize
        self.leftDate = leftDate
        self.rightDate = rightDate
        self.status = status
        self.selectedAction = selectedAction ?? status
    }
}

/// Итог выполнения синхронизации с фиксацией пропущенных конфликтов и ошибок.
public struct SyncExecutionResult: Sendable {
    public let copiedCount: Int
    public let skippedConflicts: [String]
    public let errors: [String]

    public init(copiedCount: Int, skippedConflicts: [String], errors: [String]) {
        self.copiedCount = copiedCount
        self.skippedConflicts = skippedConflicts
        self.errors = errors
    }
}
