import Foundation

/// Разобранное содержимое языкового файла формата `.lang` (`key = value`, UTF-8).
public struct ParsedLangFile: Sendable, Equatable {
    public let code: String
    public let displayName: String
    public let englishName: String
    public let strings: [String: String]

    public init(code: String, displayName: String, englishName: String, strings: [String: String]) {
        self.code = code
        self.displayName = displayName
        self.englishName = englishName
        self.strings = strings
    }
}

/// Парсер и сериализатор внешних языковых файлов `.lang` (`key = value`).
public enum LangFileParser {
    public static func parse(_ content: String, fallbackCode: String) -> ParsedLangFile {
        var sanitized = content
        if sanitized.hasPrefix("\u{FEFF}") {
            sanitized.removeFirst()
        }
        sanitized = sanitized.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var meta: [String: String] = [:]
        var strings: [String: String] = [:]

        for rawLine in sanitized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") || line.hasPrefix("//") {
                continue
            }
            guard let eqIndex = line.firstIndex(of: "=") else { continue }
            let key = line[..<eqIndex].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            let rawValue = line[line.index(after: eqIndex)...].trimmingCharacters(in: .whitespaces)
            let value = unescape(stripOuterQuotes(rawValue))
            if key.hasPrefix("_meta.") {
                meta[key] = value
            } else {
                strings[key] = value
            }
        }

        let code = normalizedCode(meta["_meta.code"] ?? fallbackCode)
        let displayName = meta["_meta.name"].flatMap { $0.isEmpty ? nil : $0 } ?? code.uppercased()
        let englishName = meta["_meta.english_name"].flatMap { $0.isEmpty ? nil : $0 } ?? displayName
        return ParsedLangFile(code: code, displayName: displayName, englishName: englishName, strings: strings)
    }

    public static func serialize(
        metaCode: String,
        displayName: String,
        englishName: String,
        strings: [String: String]
    ) -> String {
        var lines: [String] = [
            "# MacComander language file (UTF-8, key = value)",
            "# Copy to ~/Library/Application Support/MacComander/Languages/<code>.lang to customize.",
            "",
            "_meta.code = \(normalizedCode(metaCode))",
            "_meta.name = \(displayName)",
            "_meta.english_name = \(englishName)",
            ""
        ]
        for key in strings.keys.sorted() {
            let value = strings[key] ?? ""
            lines.append("\(key) = \(escape(value))")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    static func normalizedCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = trimmed.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return filtered.isEmpty ? "en" : filtered
    }

    private static func stripOuterQuotes(_ value: String) -> String {
        guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return value }
        return String(value.dropFirst().dropLast())
    }

    private static func unescape(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        var iterator = value.makeIterator()
        while let ch = iterator.next() {
            if ch == "\\", let next = iterator.next() {
                switch next {
                case "n": result.append("\n")
                case "t": result.append("\t")
                case "r": result.append("\r")
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                default:
                    result.append("\\")
                    result.append(next)
                }
            } else {
                result.append(ch)
            }
        }
        return result
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\r", with: "\\r")
    }
}
