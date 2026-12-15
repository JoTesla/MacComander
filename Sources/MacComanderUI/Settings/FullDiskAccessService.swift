import AppKit
import Darwin
import Foundation

/// Статус разрешения «Полный доступ к диску» в настройках приватности macOS.
public enum FullDiskAccessStatus: Equatable, Sendable {
    case granted
    case notGranted
}

/// Проверка статуса Full Disk Access и быстрый переход в Системные настройки macOS.
public enum FullDiskAccessService {
    public static let systemSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )!

    public static func defaultProbePaths() -> [String] {
        [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        ]
    }

    public static func checkStatus(probePaths: [String]? = nil) -> FullDiskAccessStatus {
        for path in probePaths ?? defaultProbePaths() {
            let fd = Darwin.open(path, O_RDONLY)
            if fd >= 0 {
                Darwin.close(fd)
                return .granted
            }
        }
        return .notGranted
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
}
