import CoreModels
import Darwin
import Foundation
import Synchronization

/// Удаление защищённых файлов и папок (Touch ID / пароль администратора или прямое sudo с FDA).
public enum PrivilegedFileDeleter: Sendable {
    public typealias PasswordPromptHandler = @Sendable (_ prompt: String) -> String?

    private static let passwordPromptStorage = Mutex<PasswordPromptHandler?>(nil)

    private static let protectedRoots: Set<String> = [
        "/", "/System", "/Library", "/Applications", "/Users", "/Volumes",
        "/bin", "/sbin", "/usr", "/etc", "/var", "/private",
        "/private/var", "/private/etc", "/dev", "/tmp", "/private/tmp"
    ]

    /// Регистрирует UI-диалог запроса пароля администратора для прямого `sudo` с сохранением Full Disk Access.
    public static func configurePasswordPrompt(_ handler: PasswordPromptHandler?) {
        passwordPromptStorage.withLock { $0 = handler }
    }

    /// Проверяет, лежат ли пути внутри TCC-защищённых папок пользователя, где `osascript` не наследует FDA.
    public static func requiresDirectSudoForFDA(paths: [String]) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let prefixes = ["/.Trash/", "/Desktop/", "/Documents/", "/Downloads/", "/Library/"].map { home + $0 }
        return paths.contains { path in prefixes.contains(where: { path.hasPrefix($0) }) }
    }

    /// Проверяет, связана ли ошибка (напрямую или через `NSUnderlyingErrorKey`) с нехваткой прав доступа.
    public static func isPermissionDeniedError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && (
            nsError.code == NSFileWriteNoPermissionError || nsError.code == NSFileReadNoPermissionError
        ) {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (
            nsError.code == Int(EACCES) || nsError.code == Int(EPERM)
        ) {
            return true
        }
        if nsError.domain == NSOSStatusErrorDomain && (
            nsError.code == -60005 || nsError.code == -54 || nsError.code == -5000
        ) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionDeniedError(underlying)
        }
        return false
    }

    /// Проверяет безопасность путей перед передачей привилегированной команде (без разыменования симлинков).
    public static func validatePathsForPrivilegedDeletion(_ urls: [URL]) throws -> [String] {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let trashPath = homePath + "/.Trash"
        var validated: [String] = []
        for url in urls {
            guard url.isFileURL else {
                throw VFSError.permissionDenied(url.absoluteString)
            }
            let path = url.standardizedFileURL.path
            guard !path.isEmpty,
                  path.hasPrefix("/"),
                  !protectedRoots.contains(path),
                  path != homePath,
                  path != trashPath else {
                throw VFSError.permissionDenied(path.isEmpty ? url.absoluteString : path)
            }
            validated.append(path)
        }
        return validated
    }

    /// Безопасное экранирование аргумента для `/bin/sh`.
    public static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    /// Безопасное экранирование строкового литерала AppleScript с сохранением переносов строк.
    public static func appleScriptLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    /// Собирает `/bin/sh`-скрипт для безвозвратного удаления списка путей (без `>/dev/null`).
    public static func buildPermanentDeleteScript(paths: [String]) -> String {
        let quotedPaths = paths.map(shellQuote).joined(separator: " ")
        return """
        set -e
        for p in \(quotedPaths); do
          if [ -e "$p" ] || [ -L "$p" ]; then
            if [ -d "$p" ] && [ ! -L "$p" ]; then
              chflags -R nouchg "$p" || true
              chmod -RN "$p" || true
            else
              chflags -h nouchg "$p" || true
            fi
            rm -rf -- "$p"
          fi
        done
        """
    }

    /// Собирает `/bin/sh`-скрипт для переноса защищённых путей в целевую Корзину с разрешением коллизий имён.
    public static func buildMoveToTrashScript(paths: [String], trashDirectoryPath: String) -> String {
        let quotedPaths = paths.map(shellQuote).joined(separator: " ")
        let quotedTrash = shellQuote(trashDirectoryPath)
        return """
        set -e
        trash_dir=\(quotedTrash)
        mkdir -p -- "$trash_dir"
        for p in \(quotedPaths); do
          if [ -e "$p" ] || [ -L "$p" ]; then
            base=$(basename -- "$p")
            dest="$trash_dir/$base"
            if [ -e "$dest" ] || [ -L "$dest" ]; then
              stem="${base%.*}"
              ext=""
              if [ "$stem" != "$base" ] && [ -n "$stem" ]; then
                ext=".${base##*.}"
              else
                stem="$base"
              fi
              n=2
              while [ -e "$trash_dir/$stem $n$ext" ] || [ -L "$trash_dir/$stem $n$ext" ]; do
                n=$((n + 1))
              done
              dest="$trash_dir/$stem $n$ext"
            fi
            mv -- "$p" "$dest"
          fi
        done
        """
    }

    /// Формирует команду AppleScript со стандартным окном Touch ID / пароля администратора macOS.
    public static func buildAppleScript(shellCommand: String, prompt: String) -> String {
        "do shell script \(appleScriptLiteral(shellCommand)) with prompt \(appleScriptLiteral(prompt)) with administrator privileges"
    }

    /// Распознаёт отмену пользователем в системном окне аутентификации (`-128` / User canceled).
    public static func isUserCanceledError(stderr: String, exitCode: Int32) -> Bool {
        guard exitCode != 0 else { return false }
        if stderr.contains("(-128)") { return true }
        let lower = stderr.lowercased()
        let canceledToken = L10n.t("privileged.delete.canceled_token", "отменено пользователем").lowercased()
        return lower.contains("user canceled") || lower.contains(canceledToken)
    }

    /// Определяет директорию Корзины на том же томе, где расположен `url`.
    public static func resolveTrashDirectory(for url: URL) -> String {
        let fm = FileManager.default
        let homeURL = fm.homeDirectoryForCurrentUser.standardizedFileURL
        let defaultTrash = homeURL.appendingPathComponent(".Trash", isDirectory: true).path
        let targetURL = url.standardizedFileURL
        let homeVolID = try? homeURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let targetValues = try? targetURL.resourceValues(forKeys: [.volumeIdentifierKey, .volumeURLKey])
        let targetVolID = targetValues?.volumeIdentifier as? NSObject
        if let homeVolID, let targetVolID, homeVolID == targetVolID {
            return defaultTrash
        }
        if let volumeURL = targetValues?.volume?.standardizedFileURL,
           volumeURL.path != "/" {
            return volumeURL.appendingPathComponent(".Trashes/\(getuid())", isDirectory: true).path
        }
        return defaultTrash
    }

    /// Удаляет защищённые элементы с запросом Touch ID / пароля администратора (один запрос на пачку/том).
    public static func deleteItems(_ urls: [URL], moveToTrash: Bool) throws {
        guard !urls.isEmpty else { return }
        let validatedPaths = try validatePathsForPrivilegedDeletion(urls)
        if !moveToTrash {
            let prompt = L10n.t(
                "privileged.delete.prompt_permanent",
                "MacComander запрашивает права администратора для безвозвратного удаления защищённых файлов."
            )
            let shell = buildPermanentDeleteScript(paths: validatedPaths)
            try executePrivilegedShell(shell, paths: validatedPaths, prompt: prompt)
            return
        }

        let prompt = L10n.t(
            "privileged.delete.prompt_trash",
            "MacComander запрашивает права администратора для перемещения защищённых файлов в Корзину."
        )
        var order: [String] = []
        var grouped: [String: [String]] = [:]
        for (url, path) in zip(urls, validatedPaths) {
            let trashDir = resolveTrashDirectory(for: url)
            if grouped[trashDir] == nil {
                order.append(trashDir)
                grouped[trashDir] = []
            }
            grouped[trashDir]?.append(path)
        }
        for trashDir in order {
            guard let groupPaths = grouped[trashDir], !groupPaths.isEmpty else { continue }
            let shell = buildMoveToTrashScript(paths: groupPaths, trashDirectoryPath: trashDir)
            try executePrivilegedShell(shell, paths: groupPaths, prompt: prompt)
        }
    }

    private static func executePrivilegedShell(_ shellCommand: String, paths: [String], prompt: String) throws {
        let passwordProvider = passwordPromptStorage.withLock { $0 }
        if requiresDirectSudoForFDA(paths: paths), let passwordProvider {
            try runWithDirectSudo(shellCommand: shellCommand, prompt: prompt, passwordProvider: passwordProvider)
            return
        }
        do {
            try runAppleScript(buildAppleScript(shellCommand: shellCommand, prompt: prompt))
        } catch VFSError.ioError(let message) where message.lowercased().contains("operation not permitted") {
            if let passwordProvider {
                try runWithDirectSudo(shellCommand: shellCommand, prompt: prompt, passwordProvider: passwordProvider)
                return
            }
            throw VFSError.ioError(message)
        }
    }

    internal static func runWithDirectSudo(
        shellCommand: String,
        prompt: String,
        passwordProvider: PasswordPromptHandler
    ) throws {
        guard let password = passwordProvider(prompt) else { throw CancellationError() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-k", "-S", "-p", "", "/bin/sh", "-c", shellCommand]
        let stdinPipe = Pipe(), stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardError = stderrPipe
        try process.run()
        if let data = (password + "\n").data(using: .utf8) { stdinPipe.fileHandleForWriting.write(data) }
        try? stdinPipe.fileHandleForWriting.close()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let exitCode = process.terminationStatus
        guard exitCode != 0 else { return }
        let stderr = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lower = stderr.lowercased()
        if lower.contains("incorrect password") || lower.contains("sorry, try again") || lower.contains("no password was provided") {
            throw VFSError.permissionDenied(L10n.t("privileged.delete.wrong_password", "Неверный пароль администратора."))
        }
        throw VFSError.ioError(stderr.isEmpty ? "sudo exited with status \(exitCode)" : stderr)
    }

    private static func runAppleScript(_ script: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let stdinPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardError = stderrPipe
        try process.run()
        if let data = script.data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(data)
        }
        try? stdinPipe.fileHandleForWriting.close()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let exitCode = process.terminationStatus
        guard exitCode != 0 else { return }
        let stderr = String(data: stderrData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if isUserCanceledError(stderr: stderr, exitCode: exitCode) {
            throw CancellationError()
        }
        throw VFSError.ioError(stderr.isEmpty ? "osascript exited with status \(exitCode)" : stderr)
    }
}
