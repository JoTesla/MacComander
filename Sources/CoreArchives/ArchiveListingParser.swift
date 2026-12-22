import CoreModels
import Darwin
import Foundation

/// Запись внутри архива (результат листинга).
struct ArchiveRawEntry: Sendable {
    let path: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: Int64
}

/// Парсеры вывода листинга `bsdtar -tvf` и `7z l -slt` и проверки безопасности путей.
enum ArchiveListingParser {
    /// Проверяет, что относительный путь внутри архива не содержит Zip-Slip (`..`, `/`, `\`).
    static func isSafeArchivePath(_ rawPath: String) -> Bool {
        if rawPath.isEmpty { return false }
        if rawPath.hasPrefix("/") || rawPath.contains("\\") || rawPath.contains("\0") { return false }
        return !rawPath.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    static func validateEntriesSafe(_ entries: [ArchiveRawEntry]) throws {
        for entry in entries {
            let cleaned = stripLeadingDotSlash(entry.path)
            if !cleaned.isEmpty && !isSafeArchivePath(cleaned) {
                throw VFSError.invalidLocation(L10n.f("archive.err.unsafe_path", "Обнаружен небезопасный путь в архиве (Zip-Slip): %@", entry.path))
            }
            if entry.isSymlink {
                throw VFSError.unsupportedOperation(L10n.f("archive.err.symlink_blocked", "Распаковка симлинков из архива заблокирована: %@", entry.path))
            }
        }
    }

    static func checkNoExistingTargets(entries: [ArchiveRawEntry], inner: String, destination: URL) throws {
        for entry in entries where !entry.isDirectory {
            let cleaned = stripLeadingDotSlash(entry.path)
            guard !cleaned.isEmpty else { continue }
            if !inner.isEmpty && cleaned != inner && !cleaned.hasPrefix("\(inner)/") { continue }
            let targetPath = destination.appendingPathComponent(cleaned).path
            var st = stat()
            if Darwin.lstat(targetPath, &st) == 0 {
                throw VFSError.alreadyExists(targetPath)
            }
        }
    }

    static func parseBsdtarListing(_ output: String) -> [ArchiveRawEntry] {
        output.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let tokens = rawLine.split(whereSeparator: \.isWhitespace)
            guard tokens.count >= 9, let modeChar = tokens[0].first else { return nil }
            let size = Int64(tokens[4]) ?? 0
            let name = tokens.dropFirst(8).joined(separator: " ")
            let entryPath = modeChar == "l" ? name.components(separatedBy: " -> ")[0] : name
            return ArchiveRawEntry(
                path: entryPath,
                isDirectory: modeChar == "d" || entryPath.hasSuffix("/"),
                isSymlink: modeChar == "l",
                size: size
            )
        }
    }

    /// Парсит `7z l -slt`, пропуская шапку до первой строки-разделителя `----------`.
    static func parseSevenZipListing(_ output: String) -> [ArchiveRawEntry] {
        var entries: [ArchiveRawEntry] = []
        var seenSeparator = false
        var path = "", isDir = false, size: Int64 = 0, isSymlink = false

        func flush() {
            if !path.isEmpty {
                entries.append(ArchiveRawEntry(path: path, isDirectory: isDir, isSymlink: isSymlink, size: size))
            }
            path = ""; isDir = false; size = 0; isSymlink = false
        }

        for rawLine in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if !seenSeparator {
                if line == "----------" { seenSeparator = true }
                continue
            }
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("Path = ") {
                path = String(line.dropFirst(7))
            } else if line.hasPrefix("Size = ") {
                size = Int64(line.dropFirst(7)) ?? 0
            } else if line.hasPrefix("Attributes = ") {
                isDir = line.contains("D")
            } else if line.hasPrefix("Symbolic Link = ") {
                isSymlink = !line.dropFirst(16).isEmpty
            }
        }
        flush()
        return entries
    }

    static func normalizeInnerPath(_ raw: String) -> String {
        stripLeadingDotSlash(raw).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static func stripLeadingDotSlash(_ raw: String) -> String {
        var s = raw
        while s.hasPrefix("./") { s = String(s.dropFirst(2)) }
        return s
    }
}
