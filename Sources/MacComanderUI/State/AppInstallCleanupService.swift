import CoreFileSystem
import CoreModels
import Foundation

/// Информация о смонтированном образе установщика `.dmg`.
public struct MountedInstallerImage: Equatable, Sendable {
    public let imagePath: URL
    public let mountPoint: URL

    public init(imagePath: URL, mountPoint: URL) {
        self.imagePath = imagePath
        self.mountPoint = mountPoint
    }
}

/// Контракт переноса `.app` в «Программы» и безопасного извлечения/удаления скачанного `.dmg`.
public protocol AppInstallCleanupManaging: Sendable {
    func isRunningFromDiskImageOrTranslocation() -> Bool
    func isInstalledInApplications() -> Bool
    func detectMountedInstallerDMG() async -> MountedInstallerImage?
    func ejectMountedImage(_ image: MountedInstallerImage) async throws
    func trashInstallerFile(_ fileURL: URL) async throws
    func moveCurrentAppToApplicationsAndRelaunch() async throws
}

/// Системная реализация переноса в `/Applications` и очистки `.dmg` через `hdiutil` + `FileManager`.
public struct MacOSAppInstallCleanupService: AppInstallCleanupManaging {
    public init() {}

    public func isRunningFromDiskImageOrTranslocation() -> Bool {
        Self.shouldOfferMoveToApplications(bundleURL: Bundle.main.bundleURL)
    }

    public func isInstalledInApplications() -> Bool {
        Self.isApplicationsBundle(bundleURL: Bundle.main.bundleURL)
    }

    public static func isApplicationsBundle(
        bundleURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard bundleURL.pathExtension == "app" else { return false }
        let path = bundleURL.standardizedFileURL.path
        let userApps = homeDirectory.appendingPathComponent("Applications").standardizedFileURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApps + "/")
    }

    public static func shouldOfferMoveToApplications(
        bundleURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard bundleURL.pathExtension == "app",
              !isApplicationsBundle(bundleURL: bundleURL, homeDirectory: homeDirectory) else {
            return false
        }
        let path = bundleURL.standardizedFileURL.path
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    public static func defaultAllowedDMGDirectories(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        [
            homeDirectory.appendingPathComponent("Downloads"),
            homeDirectory.appendingPathComponent("Desktop")
        ]
    }

    /// Извлекает смонтированные образы `MacComander*.dmg`.
    /// Если `allowedDirectories` пуст, принимаются любые пользовательские папки (кроме системных каталогов).
    public static func parseMountedMacComanderImages(
        from plistData: Data,
        allowedDirectories: [URL] = []
    ) -> [MountedInstallerImage] {
        guard let root = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let images = root["images"] as? [[String: Any]] else {
            return []
        }
        let allowedPaths = allowedDirectories.map {
            $0.resolvingSymlinksInPath().standardizedFileURL.path
        }
        let excludedPrefixes = ["/System/", "/Library/", "/Applications/"]

        var result: [MountedInstallerImage] = []
        for entry in images {
            guard let rawImagePath = entry["image-path"] as? String else { continue }
            let imageURL = URL(fileURLWithPath: rawImagePath).resolvingSymlinksInPath().standardizedFileURL
            guard imageURL.pathExtension.lowercased() == "dmg" else { continue }

            let imagePath = imageURL.path
            guard !excludedPrefixes.contains(where: { imagePath.hasPrefix($0) }) else { continue }

            let isInAllowedDir = allowedPaths.isEmpty || allowedPaths.contains { dir in
                imagePath.hasPrefix(dir + "/")
            }
            guard isInAllowedDir,
                  let entities = entry["system-entities"] as? [[String: Any]],
                  let mountRaw = entities.compactMap({ $0["mount-point"] as? String }).first(where: { $0.hasPrefix("/Volumes/") }) else {
                continue
            }
            let mountURL = URL(fileURLWithPath: mountRaw).standardizedFileURL
            let matchesApp = imageURL.lastPathComponent.localizedCaseInsensitiveContains("maccomander")
                || mountURL.lastPathComponent.localizedCaseInsensitiveContains("maccomander")
            if matchesApp {
                result.append(MountedInstallerImage(imagePath: imageURL, mountPoint: mountURL))
            }
        }
        return result
    }

    public func detectMountedInstallerDMG() async -> MountedInstallerImage? {
        guard MacOSUpdateNotificationService.isRunningInsideAppBundle else { return nil }
        return try? await BlockingIOExecutor.run(label: "com.maccomander.install.hdiutil-info", qos: .utility) { _ in
            let output = try Self.runCommand("/usr/bin/hdiutil", arguments: ["info", "-plist"])
            guard output.exitCode == 0 else { return nil }
            return Self.parseMountedMacComanderImages(from: output.stdout).first
        }
    }

    public func ejectMountedImage(_ image: MountedInstallerImage) async throws {
        try await BlockingIOExecutor.run(label: "com.maccomander.install.detach", qos: .userInitiated) { _ in
            let result = try Self.runCommand("/usr/bin/hdiutil", arguments: ["detach", image.mountPoint.path])
            guard result.exitCode == 0 else {
                let msg = String(data: result.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw VFSError.ioError(msg.isEmpty ? L10n.f("cleanup.err_eject", "Не удалось извлечь образ %@", image.mountPoint.lastPathComponent) : msg)
            }
        }
    }

    public func trashInstallerFile(_ fileURL: URL) async throws {
        try await BlockingIOExecutor.run(label: "com.maccomander.install.trash-dmg", qos: .userInitiated) { _ in
            try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
        }
    }

    public func moveCurrentAppToApplicationsAndRelaunch() async throws {
        guard MacOSUpdateNotificationService.isRunningInsideAppBundle else {
            throw VFSError.invalidLocation(L10n.t("cleanup.err_only_bundle", "Перенос в «Программы» доступен только из собранного MacComander.app"))
        }
        let sourceURL = Bundle.main.bundleURL.standardizedFileURL
        try await BlockingIOExecutor.run(label: "com.maccomander.install.move-app", qos: .userInitiated) { _ in
            let fm = FileManager.default
            let globalApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
            let destDir: URL
            if fm.isWritableFile(atPath: globalApps.path) {
                destDir = globalApps
            } else {
                destDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
                try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            }

            let targetURL = destDir.appendingPathComponent(sourceURL.lastPathComponent)
            let stagingDir = fm.temporaryDirectory.appendingPathComponent("MacComander-Move-\(UUID().uuidString)")
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: stagingDir) }

            let stagedApp = stagingDir.appendingPathComponent(sourceURL.lastPathComponent)
            let copyResult = try Self.runCommand("/usr/bin/ditto", arguments: [sourceURL.path, stagedApp.path])
            guard copyResult.exitCode == 0 else {
                throw VFSError.ioError(L10n.t("cleanup.err_copy_apps", "Не удалось скопировать приложение в «Программы»"))
            }
            _ = try? Self.runCommand("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedApp.path])

            let backupURL = stagingDir.appendingPathComponent("Backup-\(sourceURL.lastPathComponent)")
            let hadExisting = fm.fileExists(atPath: targetURL.path)
            if hadExisting {
                try fm.moveItem(at: targetURL, to: backupURL)
            }
            do {
                try fm.moveItem(at: stagedApp, to: targetURL)
            } catch {
                if hadExisting && !fm.fileExists(atPath: targetURL.path) {
                    try? fm.moveItem(at: backupURL, to: targetURL)
                }
                throw error
            }

            let openResult = try Self.runCommand("/usr/bin/open", arguments: ["-n", targetURL.path])
            guard openResult.exitCode == 0 else {
                throw VFSError.ioError(L10n.f("cleanup.err_relaunch", "Приложение скопировано, но не удалось перезапустить из %@", targetURL.path))
            }
        }
    }

    private static func runCommand(
        _ executable: String,
        arguments: [String]
    ) throws -> (exitCode: Int32, stdout: Data, stderr: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
        let stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, stdout, stderr)
    }
}
