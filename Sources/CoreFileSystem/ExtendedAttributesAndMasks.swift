import CoreModels
import Darwin
import Foundation

/// Менеджер расширенных атрибутов macOS (`xattr`) с безопасной обработкой симлинков.
public struct ExtendedAttributesManager: Sendable {
    public init() {}

    /// Возвращает список имен всех расширенных атрибутов файла или симлинка.
    public func listAttributes(at url: URL) throws -> [String] {
        let path = url.path
        let length = Darwin.listxattr(path, nil, 0, XATTR_NOFOLLOW)
        if length == 0 {
            return []
        }
        guard length > 0 else {
            throw Self.makeError(errno, context: "listxattr(\(path))")
        }

        var buffer = [CChar](repeating: 0, count: length)
        let readLength = Darwin.listxattr(path, &buffer, length, XATTR_NOFOLLOW)
        guard readLength >= 0 else {
            throw Self.makeError(errno, context: "listxattr(\(path))")
        }

        let bytes = buffer.prefix(readLength).map { UInt8(bitPattern: $0) }
        return bytes.split(separator: 0).compactMap { slice in
            String(decoding: slice, as: UTF8.self)
        }
    }

    /// Читает бинарное значение расширенного атрибута.
    public func getAttribute(named name: String, at url: URL) throws -> Data {
        let path = url.path
        let length = Darwin.getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        if length == 0 {
            return Data()
        }
        guard length > 0 else {
            throw Self.makeError(errno, context: "getxattr(\(path), \(name))")
        }

        var buffer = [UInt8](repeating: 0, count: length)
        let readLength = Darwin.getxattr(path, name, &buffer, length, 0, XATTR_NOFOLLOW)
        guard readLength >= 0 else {
            throw Self.makeError(errno, context: "getxattr(\(path), \(name))")
        }
        return Data(buffer.prefix(readLength))
    }

    /// Записывает бинарное значение расширенного атрибута.
    public func setAttribute(named name: String, value: Data, at url: URL) throws {
        let path = url.path
        let status = value.withUnsafeBytes { rawBuffer -> Int32 in
            Darwin.setxattr(path, name, rawBuffer.baseAddress, rawBuffer.count, 0, XATTR_NOFOLLOW)
        }
        guard status == 0 else {
            throw Self.makeError(errno, context: "setxattr(\(path), \(name))")
        }
    }

    /// Копирует все расширенные атрибуты с исходного объекта на целевой.
    public func copyAttributes(from sourceURL: URL, to destinationURL: URL) throws {
        let names = try listAttributes(at: sourceURL)
        for name in names {
            let value = try getAttribute(named: name, at: sourceURL)
            try setAttribute(named: name, value: value, at: destinationURL)
        }
    }

    private static func makeError(_ code: Int32, context: String) -> VFSError {
        switch code {
        case ENOENT:
            return .notFound(context)
        case EACCES, EPERM:
            return .permissionDenied(context)
        default:
            return .ioError("\(context): \(String(cString: Darwin.strerror(code)))")
        }
    }
}

/// Сопоставление имен файлов с масками Total Commander (`*`, `?`, разделители `;` и пробелы).
public struct WildcardMaskMatcher: Sendable {
    public let rawPattern: String
    public let caseSensitive: Bool
    private let patterns: [String]

    public init(pattern: String, caseSensitive: Bool = false) {
        self.rawPattern = pattern
        self.caseSensitive = caseSensitive
        self.patterns = pattern
            .split(whereSeparator: { $0 == ";" || $0.isWhitespace })
            .map { caseSensitive ? String($0) : String($0).lowercased() }
    }

    /// Возвращает `true`, если имя файла соответствует хотя бы одной маске.
    public func matches(_ fileName: String) -> Bool {
        if patterns.isEmpty {
            return true
        }
        let candidate = caseSensitive ? fileName : fileName.lowercased()
        let candidateChars = Array(candidate)
        return patterns.contains { pattern in
            Self.globMatch(pattern: Array(pattern), text: candidateChars)
        }
    }

    /// Итеративное сопоставление glob-шаблона (`*`, `?`) без рекурсии и ReDoS.
    private static func globMatch(pattern: [Character], text: [Character]) -> Bool {
        var pIdx = 0
        var tIdx = 0
        var starIdx: Int?
        var matchIdx = 0

        while tIdx < text.count {
            if pIdx < pattern.count && (pattern[pIdx] == "?" || pattern[pIdx] == text[tIdx]) {
                pIdx += 1
                tIdx += 1
            } else if pIdx < pattern.count && pattern[pIdx] == "*" {
                starIdx = pIdx
                matchIdx = tIdx
                pIdx += 1
            } else if let savedStar = starIdx {
                pIdx = savedStar + 1
                matchIdx += 1
                tIdx = matchIdx
            } else {
                return false
            }
        }

        while pIdx < pattern.count && pattern[pIdx] == "*" {
            pIdx += 1
        }
        return pIdx == pattern.count
    }
}
