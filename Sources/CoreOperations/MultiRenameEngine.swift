import CoreModels
import Foundation

/// Движок группового переименования с поддержкой шаблонов TC, RegEx, коллизий и двухфазного `Undo`.
public struct MultiRenameEngine: Sendable {
    public init() {}

    /// Строит предпросмотр новых имён с проверкой синтаксиса RegEx, допустимости имён и коллизий APFS.
    public func buildPreview(for items: [FileItem], rule: MultiRenameRule) -> [MultiRenamePreviewItem] {
        let localItems = items.filter { !$0.isParentEntry }
        let regexResult: Result<NSRegularExpression?, Error> = {
            guard rule.useRegex, !rule.searchPattern.isEmpty else { return .success(nil) }
            let options: NSRegularExpression.Options = rule.caseSensitiveSearch ? [] : [.caseInsensitive]
            return Result { try NSRegularExpression(pattern: rule.searchPattern, options: options) }
        }()

        let compiledRegex: NSRegularExpression?
        let regexError: String?
        switch regexResult {
        case .success(let regex):
            compiledRegex = regex
            regexError = nil
        case .failure(let error):
            compiledRegex = nil
            regexError = L10n.f("rename.err.invalid_regex", "Невалидный RegEx: %@", error.localizedDescription)
        }

        var drafts: [(url: URL, oldName: String, newName: String, error: String?)] = []
        drafts.reserveCapacity(localItems.count)

        for (index, item) in localItems.enumerated() {
            guard case .local(let url) = item.location else { continue }
            if let regexError {
                drafts.append((url, item.name, item.name, regexError))
                continue
            }
            let counter = rule.counterStart + index * rule.counterStep
            let date = rule.dateTimeSource ?? item.modificationDate

            let renderedName = applyTemplate(rule.nameTemplate, stem: item.stem, ext: item.fileExtension, counter: counter, digits: rule.counterDigits, date: date)
            let renderedExt = applyTemplate(rule.extensionTemplate, stem: item.stem, ext: item.fileExtension, counter: counter, digits: rule.counterDigits, date: date)

            var fullNewName = renderedExt.isEmpty ? renderedName : "\(renderedName).\(renderedExt)"

            if !rule.searchPattern.isEmpty {
                if let compiledRegex {
                    let nsRange = NSRange(location: 0, length: (fullNewName as NSString).length)
                    fullNewName = compiledRegex.stringByReplacingMatches(in: fullNewName, options: [], range: nsRange, withTemplate: rule.replacePattern)
                } else {
                    let options: String.CompareOptions = rule.caseSensitiveSearch ? [] : [.caseInsensitive]
                    fullNewName = fullNewName.replacingOccurrences(of: rule.searchPattern, with: rule.replacePattern, options: options)
                }
            }

            fullNewName = rule.caseMode.apply(to: fullNewName)
            drafts.append((url.standardizedFileURL, item.name, fullNewName, validateFileName(fullNewName)))
        }

        return annotateCollisions(drafts)
    }

    /// Выполняет двухфазное транзакционное переименование с защитой `RENAME_EXCL`.
    public func execute(preview: [MultiRenamePreviewItem]) async throws -> MultiRenameTransaction {
        try Task.checkCancellation()
        let active = preview.filter { $0.isChanged }
        if let invalid = active.first(where: { $0.hasCollision || $0.errorMessage != nil }) {
            let reason = invalid.errorMessage ?? L10n.f("rename.err.name_collision", "Обнаружена коллизия имени: %@", invalid.newName)
            throw VFSError.alreadyExists(reason)
        }
        guard !active.isEmpty else {
            return MultiRenameTransaction(entries: [])
        }

        let pairs = active.map { entry -> RenameTransactionEntry in
            let dst = entry.sourceURL.deletingLastPathComponent().appendingPathComponent(entry.newName)
            return RenameTransactionEntry(originalURL: entry.sourceURL, renamedURL: dst)
        }

        let work = Task.detached(priority: .userInitiated) {
            try MultiRenameExecutor.performTwoPhaseRename(entries: pairs)
            return MultiRenameTransaction(entries: pairs)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Двухфазно откатывает ранее выполненную транзакцию переименования (`Undo`).
    public func undo(_ transaction: MultiRenameTransaction) async throws {
        try Task.checkCancellation()
        guard !transaction.entries.isEmpty else { return }
        let reversed = transaction.entries.map {
            RenameTransactionEntry(originalURL: $0.renamedURL, renamedURL: $0.originalURL)
        }
        let work = Task.detached(priority: .userInitiated) {
            try MultiRenameExecutor.performTwoPhaseRename(entries: reversed)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    // MARK: - Парсер плейсхолдеров

    private func applyTemplate(
        _ template: String,
        stem: String,
        ext: String,
        counter: Int,
        digits: Int,
        date: Date
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]"#) else { return template }
        let nsTemplate = template as NSString
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: nsTemplate.length))
        guard !matches.isEmpty else { return template }

        var output = template
        for match in matches.reversed() {
            let token = nsTemplate.substring(with: match.range(at: 1))
            let replacement = evaluateToken(token, stem: stem, ext: ext, counter: counter, digits: digits, date: date)
            guard let swiftRange = Range(match.range, in: output) else { continue }
            output.replaceSubrange(swiftRange, with: replacement)
        }
        return output
    }

    private func evaluateToken(
        _ token: String,
        stem: String,
        ext: String,
        counter: Int,
        digits: Int,
        date: Date
    ) -> String {
        switch token {
        case "N": return stem
        case "E": return ext
        case "C": return String(format: "%0\(digits)d", counter)
        case "YMD":
            let f = Self.posixFormatter("yyyyMMdd")
            return f.string(from: date)
        case "hms":
            let f = Self.posixFormatter("HHmmss")
            return f.string(from: date)
        default:
            if token.hasPrefix("N") {
                return sliceString(stem, spec: String(token.dropFirst()))
            }
            if token.hasPrefix("E") {
                return sliceString(ext, spec: String(token.dropFirst()))
            }
            return "[\(token)]"
        }
    }

    private static func posixFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter
    }

    /// Поддерживает 1-based Unicode срезы `[N1-5]`, `[N2-]`, `[N-4]` (последние 4 символа).
    private func sliceString(_ source: String, spec: String) -> String {
        let chars = Array(source)
        guard !chars.isEmpty else { return "" }

        if spec.hasPrefix("-"), let tailCount = Int(spec.dropFirst()), tailCount > 0 {
            return String(chars.suffix(tailCount))
        }
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 2 {
            guard let start1 = Int(parts[0]), start1 >= 1 else { return source }
            let startIdx = min(start1 - 1, chars.count)
            if parts[1].isEmpty {
                return String(chars[startIdx...])
            }
            guard let end1 = Int(parts[1]), end1 >= start1 else { return "" }
            let endIdx = min(end1, chars.count)
            return startIdx < endIdx ? String(chars[startIdx..<endIdx]) : ""
        }
        return source
    }

    private func validateFileName(_ name: String) -> String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.t("rename.err.empty_name", "Пустое имя файла")
        }
        if name == "." || name == ".." {
            return L10n.f("rename.err.invalid_name", "Недопустимое имя: %@", name)
        }
        if name.contains("/") || name.contains("\\") {
            return L10n.t("rename.err.path_separator", "Имя содержит разделитель пути")
        }
        return nil
    }

    private func annotateCollisions(
        _ drafts: [(url: URL, oldName: String, newName: String, error: String?)]
    ) -> [MultiRenamePreviewItem] {
        var countsByDirAndLowerName: [String: Int] = [:]
        var participatingPaths = Set<String>()
        var uniqueDirs = Set<String>()

        for d in drafts {
            let dir = d.url.deletingLastPathComponent().path
            uniqueDirs.insert(dir)
            participatingPaths.insert(d.url.path.lowercased())
            countsByDirAndLowerName["\(dir)/\(d.newName.lowercased())", default: 0] += 1
        }

        // Читаем каждую уникальную директорию один раз: O(1) проверка коллизий вместо O(N*M).
        let fm = FileManager.default
        var existingByDir: [String: Set<String>] = [:]
        existingByDir.reserveCapacity(uniqueDirs.count)
        for dir in uniqueDirs {
            let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            existingByDir[dir] = Set(names.map { $0.lowercased() })
        }

        return drafts.map { d in
            let dirURL = d.url.deletingLastPathComponent()
            let dirPath = dirURL.path
            let lowerNew = d.newName.lowercased()
            let key = "\(dirPath)/\(lowerNew)"
            let duplicateInBatch = (countsByDirAndLowerName[key] ?? 0) > 1

            var externalCollision = false
            if d.oldName.lowercased() != lowerNew {
                let targetPathLower = dirURL.appendingPathComponent(d.newName).path.lowercased()
                if !participatingPaths.contains(targetPathLower),
                   existingByDir[dirPath]?.contains(lowerNew) == true {
                    externalCollision = true
                }
            }

            let hasCollision = duplicateInBatch || externalCollision
            let message = d.error ?? (duplicateInBatch ? L10n.t("rename.err.duplicate_in_list", "Дубликат в списке") : (externalCollision ? L10n.t("rename.err.file_exists", "Файл уже существует") : nil))
            return MultiRenamePreviewItem(
                sourceURL: d.url,
                oldName: d.oldName,
                newName: d.newName,
                hasCollision: hasCollision,
                errorMessage: message
            )
        }
    }
}
