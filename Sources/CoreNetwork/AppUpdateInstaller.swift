import CoreFileSystem
import CoreModels
import Foundation

/// Результат синхронного запуска системной утилиты обновления.
public struct ProcessCommandResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Абстракция запуска системных утилит (`hdiutil`, `codesign`, `ditto`, фоновый скрипт).
public protocol UpdateProcessRunner: Sendable {
    func run(executable: String, arguments: [String]) throws -> ProcessCommandResult
    func launchDetached(executable: String, arguments: [String], logFileURL: URL) throws
}

/// Системный исполнитель утилит обновления через `Foundation.Process`.
public struct SystemUpdateProcessRunner: UpdateProcessRunner {
    public init() {}

    public func run(executable: String, arguments: [String]) throws -> ProcessCommandResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return ProcessCommandResult(
            exitCode: proc.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    public func launchDetached(executable: String, arguments: [String], logFileURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logFileURL.path) {
            fm.createFile(atPath: logFileURL.path, contents: nil)
        }
        let logHandle = try FileHandle(forWritingTo: logFileURL)
        defer { try? logHandle.close() }
        try logHandle.seekToEnd()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        proc.arguments = [executable] + arguments
        let emptyInput = Pipe()
        try? emptyInput.fileHandleForWriting.close()
        proc.standardInput = emptyInput
        proc.standardOutput = logHandle
        proc.standardError = logHandle
        try proc.run()
    }
}

/// Установщик обновления: проверка пути, монтирование DMG, валидация `.app`, замена и перезапуск.
public struct AppUpdateInstaller: Sendable {
    public let expectedBundleIdentifier: String
    private let runner: any UpdateProcessRunner

    public init(
        expectedBundleIdentifier: String = "com.maccomander.app",
        runner: any UpdateProcessRunner = SystemUpdateProcessRunner()
    ) {
        self.expectedBundleIdentifier = expectedBundleIdentifier
        self.runner = runner
    }

    /// Проверяет, что обновление запускается для `.app`-бандла в доступной на запись папке.
    public func validateInstallTarget(_ targetAppURL: URL) throws {
        guard targetAppURL.pathExtension.lowercased() == "app" else {
            throw AppUpdateError.notRunningFromAppBundle
        }
        let parentDir = targetAppURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw AppUpdateError.readOnlyInstallLocation(parentDir.path)
        }
    }

    /// Монтирует DMG в фоне, проверяет `CFBundleIdentifier` и подпись `.app`, и копирует бандл в staging.
    public func extractVerifiedApp(from dmgURL: URL, stagingDir: URL) async throws -> URL {
        let mountDir = stagingDir.appendingPathComponent("mount-\(UUID().uuidString)")
        let stagingApp = stagingDir.appendingPathComponent("MacComander.app")
        let runner = self.runner
        let expectedID = self.expectedBundleIdentifier

        return try await BlockingIOExecutor.run(label: "com.maccomander.updater.extract") { _ in
            let fm = FileManager.default
            try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)
            let attachRes = try runner.run(
                executable: "/usr/bin/hdiutil",
                arguments: ["attach", "-nobrowse", "-readonly", "-noverify", "-mountpoint", mountDir.path, dmgURL.path]
            )
            guard attachRes.exitCode == 0 else {
                try? fm.removeItem(at: mountDir)
                throw AppUpdateError.mountFailed(attachRes.stderr.isEmpty ? attachRes.stdout : attachRes.stderr)
            }
            defer {
                _ = try? runner.run(executable: "/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-force"])
                try? fm.removeItem(at: mountDir)
            }

            let preferredApp = mountDir.appendingPathComponent("MacComander.app")
            let mountedApp: URL
            if fm.fileExists(atPath: preferredApp.path) {
                mountedApp = preferredApp
            } else if let firstApp = (try? fm.contentsOfDirectory(at: mountDir, includingPropertiesForKeys: nil))?
                .first(where: { $0.pathExtension.lowercased() == "app" }) {
                mountedApp = firstApp
            } else {
                throw AppUpdateError.appNotFoundInDMG
            }

            let infoURL = mountedApp.appendingPathComponent("Contents/Info.plist")
            guard let plist = NSDictionary(contentsOf: infoURL),
                  let bundleID = plist["CFBundleIdentifier"] as? String,
                  bundleID == expectedID else {
                throw AppUpdateError.invalidBundleSignature(L10n.t("update.err.bundle_id_mismatch", "Не совпадает CFBundleIdentifier"))
            }

            let signRes = try runner.run(
                executable: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", mountedApp.path]
            )
            guard signRes.exitCode == 0 else {
                throw AppUpdateError.invalidBundleSignature(signRes.stderr.isEmpty ? signRes.stdout : signRes.stderr)
            }

            if fm.fileExists(atPath: stagingApp.path) {
                try? fm.removeItem(at: stagingApp)
            }
            let copyRes = try runner.run(
                executable: "/usr/bin/ditto",
                arguments: [mountedApp.path, stagingApp.path]
            )
            guard copyRes.exitCode == 0 else {
                throw AppUpdateError.copyFailed(copyRes.stderr.isEmpty ? copyRes.stdout : copyRes.stderr)
            }
            return stagingApp
        }
    }

    /// Генерирует shell-скрипт ожидания выхода процесса, безопасной замены `.app` и перезапуска.
    public static func buildSwapScript(
        oldPID: Int32,
        stagingApp: URL,
        targetApp: URL,
        stagingDir: URL,
        logFile: URL
    ) -> String {
        let qStagingApp = shellQuote(stagingApp.path)
        let qTargetApp = shellQuote(targetApp.path)
        let qStagingDir = shellQuote(stagingDir.path)
        let qLogFile = shellQuote(logFile.path)
        return """
        #!/bin/sh
        set -u
        OLD_PID=\(oldPID)
        STAGING_APP=\(qStagingApp)
        TARGET_APP=\(qTargetApp)
        STAGING_DIR=\(qStagingDir)
        LOG_FILE=\(qLogFile)
        BACKUP="${TARGET_APP}.backup.${OLD_PID}"

        TRIES=0
        while kill -0 "$OLD_PID" >> "$LOG_FILE" 2>&1; do
            TRIES=$((TRIES + 1))
            if [ "$TRIES" -ge 150 ]; then
                echo "Timeout waiting for PID $OLD_PID" >> "$LOG_FILE"
                exit 1
            fi
            sleep 0.1
        done

        if [ -e "$TARGET_APP" ]; then
            if ! mv "$TARGET_APP" "$BACKUP" >> "$LOG_FILE" 2>&1; then
                echo "Failed to backup target app" >> "$LOG_FILE"
                exit 1
            fi
        fi

        if ! mv "$STAGING_APP" "$TARGET_APP" >> "$LOG_FILE" 2>&1; then
            if ! ditto "$STAGING_APP" "$TARGET_APP" >> "$LOG_FILE" 2>&1; then
                echo "Install failed, rolling back" >> "$LOG_FILE"
                if [ -e "$BACKUP" ]; then
                    mv "$BACKUP" "$TARGET_APP" >> "$LOG_FILE" 2>&1 || true
                fi
                exit 1
            fi
        fi

        xattr -dr com.apple.quarantine "$TARGET_APP" >> "$LOG_FILE" 2>&1 || true
        rm -rf "$BACKUP" "$STAGING_DIR" >> "$LOG_FILE" 2>&1 || true
        /usr/bin/open -n "$TARGET_APP" >> "$LOG_FILE" 2>&1
        """
    }

    /// Записывает скрипт замены во временную папку и запускает его отвязанным процессом перед выходом приложения.
    public func scheduleReplaceAndRelaunch(
        stagingApp: URL,
        targetApp: URL,
        stagingDir: URL,
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        logFileURL: URL? = nil
    ) throws {
        let logFile = logFileURL ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MacComander/updater.log")
        let scriptURL = stagingDir.appendingPathComponent("apply_update.sh")
        let scriptContent = Self.buildSwapScript(
            oldPID: currentPID,
            stagingApp: stagingApp,
            targetApp: targetApp,
            stagingDir: stagingDir,
            logFile: logFile
        )
        do {
            try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
            try runner.launchDetached(executable: "/bin/sh", arguments: [scriptURL.path], logFileURL: logFile)
        } catch {
            throw AppUpdateError.helperLaunchFailed(error.localizedDescription)
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
