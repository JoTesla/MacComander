import CoreModels
import Foundation

/// Валидация и экранирование конфигурации `curl --config -` (защита от config-injection и утечки в `ps`).
public enum CurlConfigSanitizer {
    public static func validateField(_ value: String, fieldName: String) throws {
        let hasForbidden = value.unicodeScalars.contains { scalar in
            scalar.value == 0x0D || scalar.value == 0x0A || scalar.value == 0x00
        }
        if hasForbidden {
            throw VFSError.invalidLocation(L10n.f("remote.err.control_char", "Недопустимый управляющий символ в поле %@", fieldName))
        }
    }

    public static func escapeQuoted(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    public static func buildConfig(urlString: String, username: String, password: String?) throws -> Data {
        try validateField(urlString, fieldName: "url")
        try validateField(username, fieldName: "username")
        if let password { try validateField(password, fieldName: "password") }
        var lines = ["url = \"\(escapeQuoted(urlString))\""]
        if !username.isEmpty || password != nil {
            lines.append("user = \"\(escapeQuoted("\(username):\(password ?? "")"))\"")
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}

/// Запись удалённой директории (SFTP/FTP).
public struct RemoteEntry: Sendable, Hashable {
    public let name: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64?
    public let modificationDate: Date

    public init(
        name: String,
        isDirectory: Bool,
        isSymlink: Bool = false,
        size: Int64? = nil,
        modificationDate: Date = Date()
    ) {
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modificationDate = modificationDate
    }
}

/// Парсер UNIX `ls -l` вывода `curl` (SFTP/FTP без `--list-only`) с fallback на построчные имена.
public enum RemoteListingParser {
    public static func parseUnixListing(_ output: String) -> [RemoteEntry] {
        var entries: [RemoteEntry] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("total ") { continue }

            if let parsed = parseUnixLongLine(line) {
                if parsed.name == "." || parsed.name == ".." { continue }
                entries.append(parsed)
            } else if line != "." && line != ".." {
                entries.append(RemoteEntry(name: line, isDirectory: false, isSymlink: false, size: nil))
            }
        }
        return entries
    }

    private static func parseUnixLongLine(_ line: String) -> RemoteEntry? {
        guard let first = line.first, "dl-cbps".contains(first) else { return nil }
        // Ищем 8 пробельных разделителей: perms links user group size month day timeOrYear <name...>
        var idx = line.startIndex
        var tokenCount = 0
        var sizeRange: Range<String.Index>?
        var inToken = false
        var tokenStart = idx

        while idx < line.endIndex && tokenCount < 8 {
            let isSpace = line[idx].isWhitespace
            if !isSpace && !inToken {
                inToken = true
                tokenStart = idx
            } else if isSpace && inToken {
                inToken = false
                tokenCount += 1
                if tokenCount == 5 {
                    sizeRange = tokenStart..<idx
                }
            }
            idx = line.index(after: idx)
        }
        guard tokenCount == 8 else { return nil }
        while idx < line.endIndex && line[idx].isWhitespace {
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex else { return nil }

        let rawName = String(line[idx...])
        let isDirectory = first == "d"
        let isSymlink = first == "l"
        let name = isSymlink ? rawName.components(separatedBy: " -> ")[0] : rawName
        let size = sizeRange.flatMap { Int64(line[$0]) }
        return RemoteEntry(
            name: name,
            isDirectory: isDirectory,
            isSymlink: isSymlink,
            size: isDirectory ? nil : size
        )
    }
}
