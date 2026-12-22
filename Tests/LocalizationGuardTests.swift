import CoreModels
import Foundation
import Testing

@Suite("Localization Hardcode & Key Coverage Guard")
struct LocalizationGuardTests {

    private static let excludedFiles: Set<String> = [
        "LocalizationEngine.swift",
        "LangFileParser.swift"
    ]

    private static var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources", isDirectory: true)
    }

    private static func swiftFilesUnderSources() throws -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sourcesRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var result: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            if url.pathExtension == "swift" {
                result.append(url)
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    private static func containsCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0400...0x04FF).contains(scalar.value)
        }
    }

    /// Проверяет, что в строке нет кириллических литералов вне вызовов `L10n.t(...)` / `L10n.f(...)` и комментариев.
    private static func findViolatingCyrillicLiterals(in line: String) -> [String] {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") {
            return []
        }
        if trimmed.contains("Logger(") || trimmed.range(of: #"\w*[Ll]ogger\.\w+\("#, options: .regularExpression) != nil || trimmed.hasPrefix("print(") {
            return []
        }

        var violations: [String] = []
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            if i + 1 < chars.count && chars[i] == "/" && chars[i + 1] == "/" {
                break
            }
            if chars[i] == "\"" {
                let start = i + 1
                var j = start
                var buf = ""
                while j < chars.count {
                    if chars[j] == "\\" && j + 1 < chars.count {
                        if chars[j + 1] == "(" {
                            // Пропускаем вложенную интерполяцию, не теряя внешнюю строку.
                            buf.append(chars[j])
                            buf.append(chars[j + 1])
                            j += 2
                            continue
                        }
                        buf.append(chars[j])
                        buf.append(chars[j + 1])
                        j += 2
                        continue
                    }
                    if chars[j] == "\"" {
                        break
                    }
                    buf.append(chars[j])
                    j += 1
                }
                if containsCyrillic(buf) {
                    violations.append(buf)
                }
                i = j + 1
                continue
            }
            i += 1
        }
        return violations
    }

    private static func maskL10nFallbackLiteralsPreservingLines(in content: String) -> String {
        guard content.contains("L10n.t(") || content.contains("L10n.f(") else { return content }
        let pattern = #"L10n\.[tf]\(\s*"[^"\\]*"\s*,\s*"(?:\\.|[^"\\])*""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return content }
        let mutable = NSMutableString(string: content)
        let matches = regex.matches(in: content, range: NSRange(location: 0, length: mutable.length))
        for match in matches.reversed() {
            let original = mutable.substring(with: match.range)
            let masked = original.map { $0 == "\n" ? Character("\n") : Character(" ") }
            mutable.replaceCharacters(in: match.range, with: String(masked))
        }
        return mutable as String
    }

    @Test("В Sources/ нет захардкоженных кириллических строк вне L10n.t / L10n.f")
    func noHardcodedCyrillicStringsInSources() throws {
        let files = try Self.swiftFilesUnderSources()
        let rootPath = Self.sourcesRoot.path + "/"
        var findings: [String] = []

        for file in files {
            let fileName = file.lastPathComponent
            if Self.excludedFiles.contains(fileName) { continue }
            let relative = file.path.replacingOccurrences(of: rootPath, with: "")
            let rawContent = try String(contentsOf: file, encoding: .utf8)
            // Маскируем L10n.t/f по всему тексту файла, включая многострочные вызовы (сохраняя номера строк).
            let content = Self.maskL10nFallbackLiteralsPreservingLines(in: rawContent)
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            var inSettingsTab = false
            var inBlockComment = false

            for (idx, rawLine) in lines.enumerated() {
                let line = String(rawLine)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if inBlockComment {
                    if trimmed.contains("*/") { inBlockComment = false }
                    continue
                }
                if trimmed.hasPrefix("/*") && !trimmed.contains("*/") {
                    inBlockComment = true
                    continue
                }
                if fileName == "AboutSettingsSectionView.swift" {
                    if trimmed.hasPrefix("enum SettingsTab") { inSettingsTab = true }
                    if inSettingsTab && trimmed == "}" { inSettingsTab = false }
                    if inSettingsTab && trimmed.hasPrefix("case ") { continue }
                }
                let bad = Self.findViolatingCyrillicLiterals(in: line)
                if !bad.isEmpty {
                    findings.append("\(relative):\(idx + 1): \(bad.joined(separator: " | "))")
                }
            }
        }

        #expect(
            findings.isEmpty,
            "Найдены захардкоженные кириллические строки (\(findings.count)):\n\(findings.joined(separator: "\n"))"
        )
    }

    @Test("Все ключи из L10n.t / L10n.f в Sources/ присутствуют в ru.lang и en.lang")
    func allReferencedL10nKeysExistInRuAndEn() throws {
        let manager = LocalizationManager.shared
        let ruKeys = manager.allKeys(for: "ru")
        let enKeys = manager.allKeys(for: "en")
        let files = try Self.swiftFilesUnderSources()
        let rootPath = Self.sourcesRoot.path + "/"
        let regex = try NSRegularExpression(pattern: #"L10n\.[tf]\(\s*"([^"\\]+)""#)

        var firstLocationByKey: [String: String] = [:]
        var fallbacksByKey: [String: String] = [:]
        let fallbackRegex = try NSRegularExpression(pattern: #"L10n\.[tf]\(\s*"([^"\\]+)"\s*,\s*"((?:\\.|[^"\\])*)""#)

        for file in files {
            let relative = file.path.replacingOccurrences(of: rootPath, with: "")
            let content = try String(contentsOf: file, encoding: .utf8)
            let ns = content as NSString
            let fullRange = NSRange(location: 0, length: ns.length)

            for match in regex.matches(in: content, range: fullRange) {
                let key = ns.substring(with: match.range(at: 1))
                if firstLocationByKey[key] == nil {
                    let prefix = ns.substring(to: match.range.location)
                    let lineNum = prefix.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
                    firstLocationByKey[key] = "\(relative):\(lineNum)"
                }
            }
            for match in fallbackRegex.matches(in: content, range: fullRange) {
                let key = ns.substring(with: match.range(at: 1))
                let fb = ns.substring(with: match.range(at: 2))
                if fallbacksByKey[key] == nil {
                    fallbacksByKey[key] = fb
                }
            }
        }

        let missingRu = firstLocationByKey.keys.filter { !ruKeys.contains($0) }.sorted()
        let missingEn = firstLocationByKey.keys.filter { !enKeys.contains($0) }.sorted()
        let allMissing = Array(Set(missingRu).union(missingEn)).sorted()

        let report = allMissing.map { key in
            let fb = fallbacksByKey[key] ?? ""
            let loc = firstLocationByKey[key] ?? "?"
            let whereMissing = [
                ruKeys.contains(key) ? nil : "ru",
                enKeys.contains(key) ? nil : "en"
            ].compactMap { $0 }.joined(separator: "+")
            return "[\(whereMissing)] \(key) = \(fb)  (\(loc))"
        }

        #expect(
            allMissing.isEmpty,
            "Отсутствующие ключи в .lang (\(allMissing.count)):\n\(report.joined(separator: "\n"))"
        )
    }
}
