import AppKit
import Darwin
import Foundation

/// Статус разрешения «Полный доступ к диску» в настройках приватности macOS.
public enum FullDiskAccessStatus: Equatable, Sendable {
    case granted
    case notGranted
}

/// Целевой системный объект для проверки выдачи «Полного доступа к диску».
public enum FullDiskAccessProbe: Equatable, Sendable {
    case file(String)
    case directory(String)
}

/// Контракт управления проверкой и настройками «Полного доступа к диску» (FDA).
public protocol FullDiskAccessManaging: Sendable {
    func checkStatus() -> FullDiskAccessStatus
    @discardableResult
    func resetSystemPermissionEntry() -> Bool
    @MainActor
    @discardableResult
    func openSystemSettings() -> Bool
    @MainActor
    func revealAppInFinder()
}

/// Системная реализация `FullDiskAccessManaging`.
public struct SystemFullDiskAccessManager: FullDiskAccessManaging {
    public init() {}

    public func checkStatus() -> FullDiskAccessStatus {
        FullDiskAccessService.checkStatus()
    }

    @discardableResult
    public func resetSystemPermissionEntry() -> Bool {
        FullDiskAccessService.resetSystemPermissionEntry()
    }

    @MainActor
    @discardableResult
    public func openSystemSettings() -> Bool {
        FullDiskAccessService.openSystemSettings()
    }

    @MainActor
    public func revealAppInFinder() {
        FullDiskAccessService.revealAppInFinder()
    }
}

/// Проверка статуса Full Disk Access, сброс устаревшей TCC-записи и переход в Системные настройки macOS.
public enum FullDiskAccessService {
    public static let previouslyGrantedKey = "com.maccomander.fda.previouslyGranted"
    public static let systemSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )!

    public static func defaultProbes(homeDirectory: String = NSHomeDirectory()) -> [FullDiskAccessProbe] {
        let home = homeDirectory as NSString
        return [
            .file("/Library/Application Support/com.apple.TCC/TCC.db"),
            .file(home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")),
            .file(home.appendingPathComponent("Library/Safari/Bookmarks.plist")),
            .directory(home.appendingPathComponent("Library/Safari")),
            .directory(home.appendingPathComponent("Library/Mail")),
            .directory(home.appendingPathComponent("Library/Messages"))
        ]
    }

    public static func defaultProbePaths() -> [String] {
        defaultProbes().compactMap { probe in
            if case .file(let path) = probe { return path }
            return nil
        }
    }

    public static func checkStatus(probes: [FullDiskAccessProbe]? = nil) -> FullDiskAccessStatus {
        for probe in probes ?? defaultProbes() {
            switch probe {
            case .file(let path):
                let fd = Darwin.open(path, O_RDONLY)
                if fd >= 0 {
                    Darwin.close(fd)
                    return .granted
                }
            case .directory(let path):
                if let dir = Darwin.opendir(path) {
                    Darwin.closedir(dir)
                    return .granted
                }
            }
        }
        return .notGranted
    }

    public static func checkStatus(probePaths: [String]) -> FullDiskAccessStatus {
        checkStatus(probes: probePaths.map(FullDiskAccessProbe.file))
    }

    @MainActor
    @discardableResult
    public static func openSystemSettings() -> Bool {
        NSWorkspace.shared.open(systemSettingsURL)
    }

    @MainActor
    public static func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    @discardableResult
    public static func resetSystemPermissionEntry(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.maccomander.app",
        runner: ((String, [String]) -> Int32)? = nil
    ) -> Bool {
        let execute = runner ?? runProcess
        return execute("/usr/bin/tccutil", ["reset", "SystemPolicyAllFiles", bundleIdentifier]) == 0
    }

    private static func runProcess(executable: String, arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}
