import Foundation

/// Оператор сравнения размера файла при поиске.
public enum SizeComparisonOperator: String, CaseIterable, Codable, Sendable {
    case greaterThan
    case lessThan
    case equal

    public func matches(fileSize: Int64, target: Int64) -> Bool {
        switch self {
        case .greaterThan: return fileSize > target
        case .lessThan: return fileSize < target
        case .equal: return fileSize == target
        }
    }
}

/// Кодировка текста для поиска по содержимому файлов.
public enum TextEncodingOption: String, CaseIterable, Codable, Sendable {
    case utf8
    case windows1251
    case auto
}

/// Фильтр по размеру файла.
public struct FileSizeFilter: Hashable, Codable, Sendable {
    public let op: SizeComparisonOperator
    public let bytes: Int64

    public init(op: SizeComparisonOperator, bytes: Int64) {
        self.op = op
        self.bytes = bytes
    }
}

/// Параметры потокового поиска файлов.
public struct FileSearchQuery: Sendable {
    public var rootURL: URL
    public var namePattern: String
    public var isRegexName: Bool
    public var contentQuery: String?
    public var contentEncoding: TextEncodingOption
    public var isCaseSensitiveContent: Bool
    public var sizeFilter: FileSizeFilter?
    public var dateFrom: Date?
    public var dateTo: Date?
    public var includeHidden: Bool
    public var includeDirectories: Bool
    public var onlyDirectories: Bool
    public var onlyExecutable: Bool

    public init(
        rootURL: URL,
        namePattern: String = "*",
        isRegexName: Bool = false,
        contentQuery: String? = nil,
        contentEncoding: TextEncodingOption = .auto,
        isCaseSensitiveContent: Bool = false,
        sizeFilter: FileSizeFilter? = nil,
        dateFrom: Date? = nil,
        dateTo: Date? = nil,
        includeHidden: Bool = false,
        includeDirectories: Bool = true,
        onlyDirectories: Bool = false,
        onlyExecutable: Bool = false
    ) {
        self.rootURL = rootURL.standardizedFileURL
        self.namePattern = namePattern
        self.isRegexName = isRegexName
        self.contentQuery = contentQuery
        self.contentEncoding = contentEncoding
        self.isCaseSensitiveContent = isCaseSensitiveContent
        self.sizeFilter = sizeFilter
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.includeHidden = includeHidden
        self.includeDirectories = includeDirectories
        self.onlyDirectories = onlyDirectories
        self.onlyExecutable = onlyExecutable
    }
}
