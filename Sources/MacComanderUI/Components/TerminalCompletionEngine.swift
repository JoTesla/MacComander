import CoreModels
import Foundation

/// Тип элемента автодополнения в строке ввода встроенного терминала.
public enum TerminalCompletionKind: Sendable, Equatable {
    case directory, file, command, subcommand, history
}

/// Один вариант автодополнения или подсказки команды.
public struct TerminalCompletionItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayText: String
    public let insertionText: String
    public let kind: TerminalCompletionKind
    public let replacesFullInput: Bool
    public let detail: String?

    public init(id: String, displayText: String, insertionText: String, kind: TerminalCompletionKind, replacesFullInput: Bool = false, detail: String? = nil) {
        self.id = id; self.displayText = displayText; self.insertionText = insertionText
        self.kind = kind; self.replacesFullInput = replacesFullInput; self.detail = detail
    }
}

/// Результат вычисления автодополнения для текущей позиции курсора.
public struct TerminalCompletionResult: Sendable, Equatable {
    public let tokenRange: Range<String.Index>
    public let tokenText: String
    public let items: [TerminalCompletionItem]
    public let commonPrefix: String?

    public init(tokenRange: Range<String.Index>, tokenText: String, items: [TerminalCompletionItem], commonPrefix: String?) {
        self.tokenRange = tokenRange; self.tokenText = tokenText; self.items = items; self.commonPrefix = commonPrefix
    }
}

/// Потокобезопасный движок автодополнения команд, путей и истории для встроенного терминала.
public enum TerminalCompletionEngine {
    private static let builtinCommands: [String] = [
        "cd", "pwd", "ls", "ll", "la", "cat", "less", "head", "tail", "grep", "find",
        "mkdir", "rm", "cp", "mv", "touch", "chmod", "chown", "open", "clear", "exit",
        "export", "unset", "alias", "history", "which", "echo", "printf", "source",
        "git", "swift", "brew", "docker", "npm", "python3", "ssh", "scp", "tar", "zip", "unzip"
    ]

    private static let subcommandsMap: [String: [String]] = [
        "git": ["status", "add", "commit", "push", "pull", "fetch", "checkout", "switch", "branch", "merge", "rebase", "log", "diff", "stash", "tag", "reset", "clone"],
        "swift": ["build", "test", "run", "package", "repl", "format", "version"],
        "docker": ["ps", "images", "run", "exec", "logs", "build", "compose", "stop", "rm", "rmi", "pull", "network", "volume"],
        "npm": ["install", "run", "test", "start", "build", "init", "update", "outdated", "ci"],
        "brew": ["install", "uninstall", "upgrade", "update", "search", "info", "list", "doctor", "services"]
    ]

    /// Вычисляет список подсказок и общий префикс для текущего текста и смещения курсора (UTF-16).
    public static func complete(
        input: String, cursorUTF16Offset: Int? = nil, currentDirectory: URL,
        pathCommands: [String], history: [String], maxItems: Int = 24
    ) -> TerminalCompletionResult {
        let end = indexFromUTF16Offset(cursorUTF16Offset, in: input)
        let prefixSlice = String(input[..<end])
        let ctx = parseTokenContext(in: input, cursorIndex: end)
        let isPath = ctx.tokenText.hasPrefix("/") || ctx.tokenText.hasPrefix("./") || ctx.tokenText.hasPrefix("../")
            || ctx.tokenText.hasPrefix("~/") || ctx.tokenText == "~" || ctx.tokenText.contains("/")

        var tokenItems: [TerminalCompletionItem] = []
        if ctx.tokenIndex == 0 && !isPath {
            tokenItems = completeCommands(prefix: ctx.tokenText, pathCommands: pathCommands)
        } else {
            if ctx.tokenIndex == 1, let cmd = ctx.commandName, !isPath {
                tokenItems.append(contentsOf: completeSubcommands(command: cmd, prefix: ctx.tokenText))
            }
            let dirsOnly = (ctx.commandName == "cd" && ctx.tokenIndex == 1)
            tokenItems.append(contentsOf: completePaths(token: ctx.tokenText, currentDirectory: currentDirectory, directoriesOnly: dirsOnly))
        }

        let trimmed = prefixSlice.trimmingCharacters(in: .whitespaces)
        let historyItems = !trimmed.isEmpty
            ? matchingHistoryItems(prefix: trimmed, history: history, limit: 4)
            : (tokenItems.isEmpty ? recentHistoryItems(history: history, limit: 10) : [])

        var combined: [TerminalCompletionItem] = []
        for item in tokenItems where combined.count < maxItems { combined.append(item) }
        for item in historyItems where combined.count < maxItems {
            if !combined.contains(where: { $0.insertionText == item.insertionText }) { combined.append(item) }
        }

        let commonPrefix: String?
        if tokenItems.count > 1 {
            let lcp = longestCommonPrefix(tokenItems.map(\.insertionText))
            commonPrefix = lcp.count > ctx.tokenText.count ? lcp : nil
        } else if tokenItems.isEmpty && historyItems.count > 1 {
            let lcp = longestCommonPrefix(historyItems.map(\.insertionText))
            commonPrefix = lcp.count > trimmed.count ? lcp : nil
        } else {
            commonPrefix = nil
        }
        return TerminalCompletionResult(tokenRange: ctx.tokenRange, tokenText: ctx.tokenText, items: combined, commonPrefix: commonPrefix)
    }

    /// Применяет выбранную подсказку к строке ввода и возвращает новый текст со смещением курсора (UTF-16).
    public static func applyCompletion(_ item: TerminalCompletionItem, to input: String, result: TerminalCompletionResult) -> (text: String, cursorUTF16Offset: Int) {
        if item.replacesFullInput { return (item.insertionText, item.insertionText.utf16.count) }
        var updated = input
        updated.replaceSubrange(result.tokenRange, with: item.insertionText)
        let prefixDistance = updated.distance(from: updated.startIndex, to: result.tokenRange.lowerBound)
        let insertEndIndex = updated.index(updated.startIndex, offsetBy: prefixDistance + item.insertionText.count)
        return (updated, updated[..<insertEndIndex].utf16.count)
    }

    /// Возвращает наибольший общий префикс массива строк.
    public static func longestCommonPrefix(_ strings: [String]) -> String {
        guard var prefix = strings.first else { return "" }
        for item in strings.dropFirst() {
            while !item.hasPrefix(prefix) { prefix.removeLast(); if prefix.isEmpty { return "" } }
        }
        return prefix
    }

    /// Собирает уникальные исполняемые команды из `$PATH`.
    public static func loadPathCommands() -> [String] {
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let fm = FileManager.default
        var commands = Set<String>()
        for dir in pathEnv.split(separator: ":").map(String.init) {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where !name.hasPrefix(".") && fm.isExecutableFile(atPath: (dir as NSString).appendingPathComponent(name)) {
                commands.insert(name)
            }
        }
        return commands.sorted()
    }

    /// Загружает последние уникальные команды из `~/.zsh_history`.
    public static func loadZshHistory(limit: Int = 150) -> [String] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zsh_history")
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return [] }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
        var seen = Set<String>(); var result: [String] = []
        for rawLine in lines.reversed() {
            let line = String(rawLine)
            let cmd = (line.hasPrefix(":"), line.firstIndex(of: ";")).0 && line.firstIndex(of: ";") != nil
                ? String(line[line.index(after: line.firstIndex(of: ";")!)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                : line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cmd.isEmpty, seen.insert(cmd).inserted else { continue }
            result.append(cmd)
            if result.count >= limit { break }
        }
        return result.reversed()
    }

    /// Разбирает команду `cd ...` и возвращает новую директорию (fallback при отсутствии `proc_pidinfo`).
    public static func resolveDirectoryAfterCD(command: String, currentDirectory: URL) -> URL? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == "cd" || trimmed.hasPrefix("cd ") else { return nil }
        let rawArg = trimmed == "cd" ? "~" : String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        guard !rawArg.contains("&&"), !rawArg.contains(";"), !rawArg.contains("|") else { return nil }
        let targetRaw = stripQuotesAndUnescape(rawArg)
        let targetURL: URL = (targetRaw.isEmpty || targetRaw == "~") ? FileManager.default.homeDirectoryForCurrentUser
            : targetRaw.hasPrefix("~/") ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(String(targetRaw.dropFirst(2)))
            : targetRaw.hasPrefix("/") ? URL(fileURLWithPath: targetRaw)
            : currentDirectory.appendingPathComponent(targetRaw)
        let standardized = targetURL.standardizedFileURL
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir) && isDir.boolValue ? standardized : nil
    }

    private static func completeCommands(prefix: String, pathCommands: [String]) -> [TerminalCompletionItem] {
        let matches = Set(builtinCommands).union(pathCommands)
            .filter { prefix.isEmpty || $0.lowercased().hasPrefix(prefix.lowercased()) }
            .sorted { lhs, rhs in
                let lb = builtinCommands.contains(lhs), rb = builtinCommands.contains(rhs)
                return lb != rb ? lb : lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
        return matches.prefix(24).map { TerminalCompletionItem(id: "cmd:\($0)", displayText: $0, insertionText: "\($0) ", kind: .command) }
    }

    private static func completeSubcommands(command: String, prefix: String) -> [TerminalCompletionItem] {
        (subcommandsMap[command] ?? [])
            .filter { prefix.isEmpty || $0.lowercased().hasPrefix(prefix.lowercased()) }
            .map { TerminalCompletionItem(id: "sub:\(command):\($0)", displayText: $0, insertionText: "\($0) ", kind: .subcommand, detail: command) }
    }

    private static func completePaths(token: String, currentDirectory: URL, directoriesOnly: Bool) -> [TerminalCompletionItem] {
        let quoteChar: Character? = (token.first == "\"" || token.first == "'") ? token.first : nil
        let rawBody = quoteChar != nil ? String(token.dropFirst()) : unescapeShellSpaces(token)
        if rawBody == "~" { return [TerminalCompletionItem(id: "path:~/", displayText: "~/", insertionText: "~/", kind: .directory)] }

        let dirPrefixDisplay: String; let namePrefix: String; let searchDirURL: URL
        if let lastSlash = rawBody.lastIndex(of: "/") {
            dirPrefixDisplay = String(rawBody[...lastSlash])
            namePrefix = String(rawBody[rawBody.index(after: lastSlash)...])
            searchDirURL = resolveDirectoryURL(fromPrefix: dirPrefixDisplay, relativeTo: currentDirectory)
        } else {
            dirPrefixDisplay = ""; namePrefix = rawBody; searchDirURL = currentDirectory
        }

        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: searchDirURL, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: []) else { return [] }
        let showHidden = namePrefix.hasPrefix(".")
        var items: [TerminalCompletionItem] = []
        for url in urls {
            let name = url.lastPathComponent
            if name == ".DS_Store" || (!showHidden && name.hasPrefix(".")) { continue }
            if !namePrefix.isEmpty && !name.lowercased().hasPrefix(namePrefix.lowercased()) { continue }
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            var isDir = vals?.isDirectory ?? false
            if !isDir && (vals?.isSymbolicLink ?? false) {
                var pointedIsDir: ObjCBool = false
                if fm.fileExists(atPath: url.resolvingSymlinksInPath().path, isDirectory: &pointedIsDir) { isDir = pointedIsDir.boolValue }
            }
            if directoriesOnly && !isDir { continue }
            let combined = dirPrefixDisplay + name + (isDir ? "/" : "")
            items.append(TerminalCompletionItem(
                id: "path:\(combined)",
                displayText: isDir ? "\(name)/" : name,
                insertionText: formatPathInsertion(combined, quoteChar: quoteChar, isDirectory: isDir),
                kind: isDir ? .directory : .file
            ))
        }
        return items.sorted { ($0.kind == .directory) != ($1.kind == .directory) ? $0.kind == .directory : $0.displayText.localizedStandardCompare($1.displayText) == .orderedAscending }
    }

    private static func resolveDirectoryURL(fromPrefix dirPart: String, relativeTo base: URL) -> URL {
        if dirPart.hasPrefix("~/") { return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(String(dirPart.dropFirst(2))) }
        return dirPart.hasPrefix("/") ? URL(fileURLWithPath: dirPart) : base.appendingPathComponent(dirPart).standardizedFileURL
    }

    private static func formatPathInsertion(_ rawPath: String, quoteChar: Character?, isDirectory: Bool) -> String {
        if let q = quoteChar { return isDirectory ? "\(q)\(rawPath)" : "\(q)\(rawPath)\(q) " }
        let special = CharacterSet(charactersIn: " ()[]'\"\\&;$")
        var escaped = ""
        for scalar in rawPath.unicodeScalars {
            if special.contains(scalar) { escaped.append("\\") }
            escaped.unicodeScalars.append(scalar)
        }
        return isDirectory ? escaped : "\(escaped) "
    }

    private static func unescapeShellSpaces(_ token: String) -> String {
        var result = ""; var escaped = false
        for ch in token {
            if escaped { result.append(ch); escaped = false } else if ch == "\\" { escaped = true } else { result.append(ch) }
        }
        return escaped ? result + "\\" : result
    }

    private static func stripQuotesAndUnescape(_ text: String) -> String {
        if text.count >= 2, (text.hasPrefix("\"") && text.hasSuffix("\"")) || (text.hasPrefix("'") && text.hasSuffix("'")) {
            return String(text.dropFirst().dropLast())
        }
        return unescapeShellSpaces(text)
    }

    private static func matchingHistoryItems(prefix: String, history: [String], limit: Int) -> [TerminalCompletionItem] {
        var result: [TerminalCompletionItem] = []; var seen = Set<String>()
        for entry in history.reversed() where entry.lowercased().hasPrefix(prefix.lowercased()) && entry != prefix && seen.insert(entry).inserted {
            result.append(TerminalCompletionItem(id: "hist:\(entry)", displayText: entry, insertionText: entry, kind: .history, replacesFullInput: true, detail: L10n.t("terminal.history_detail", "история")))
            if result.count >= limit { break }
        }
        return result
    }

    private static func recentHistoryItems(history: [String], limit: Int) -> [TerminalCompletionItem] {
        history.reversed().prefix(limit).map { TerminalCompletionItem(id: "hist:\($0)", displayText: $0, insertionText: $0, kind: .history, replacesFullInput: true, detail: L10n.t("terminal.history_detail", "история")) }
    }

    private static func indexFromUTF16Offset(_ offset: Int?, in text: String) -> String.Index {
        guard let offset else { return text.endIndex }
        let clamped = max(0, min(offset, text.utf16.count))
        let utf16Index = text.utf16.index(text.utf16.startIndex, offsetBy: clamped)
        return String.Index(utf16Index, within: text) ?? text.endIndex
    }

    private static func parseTokenContext(in fullText: String, cursorIndex: String.Index) -> (tokenRange: Range<String.Index>, tokenText: String, commandName: String?, tokenIndex: Int) {
        var tokens: [String] = []; var currentStart: String.Index?; var quote: Character?; var escaped = false
        var idx = fullText.startIndex
        while idx < cursorIndex {
            let ch = fullText[idx]; let nextIdx = fullText.index(after: idx)
            if escaped { escaped = false }
            else if ch == "\\" && quote != "'" { if currentStart == nil { currentStart = idx }; escaped = true }
            else if let q = quote { if ch == q { quote = nil } }
            else if ch == "\"" || ch == "'" { if currentStart == nil { currentStart = idx }; quote = ch }
            else if ch == ";" || ch == "|" || ch == "&" {
                if let start = currentStart { tokens.append(String(fullText[start..<idx])); currentStart = nil }
                tokens.removeAll()
                if (ch == "|" || ch == "&"), nextIdx < cursorIndex, fullText[nextIdx] == ch { idx = fullText.index(after: nextIdx); continue }
            } else if ch.isWhitespace {
                if let start = currentStart { tokens.append(String(fullText[start..<idx])); currentStart = nil }
            } else if currentStart == nil { currentStart = idx }
            idx = nextIdx
        }
        let range = (currentStart ?? cursorIndex)..<cursorIndex
        return (range, String(fullText[range]), tokens.first, tokens.count)
    }
}
