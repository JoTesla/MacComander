import CoreModels
import CoreNetwork
import Foundation

/// Форматирование заголовков вкладок панелей (путь и сервер) и контекста шапки встроенного терминала.
public enum TabAndTerminalTitleFormatter {
    public static func remoteProfileNames(from profiles: [RemoteConnectionProfile]) -> [UUID: String] {
        Dictionary(
            profiles.map { ($0.id, $0.name.isEmpty ? $0.host : $0.name) },
            uniquingKeysWith: { _, latest in latest }
        )
    }

    public static func tabLabel(
        for tab: PaneTabState,
        showPath: Bool,
        homeDirectory: String = NSHomeDirectory(),
        remoteProfileNames: [UUID: String] = [:]
    ) -> String {
        guard showPath else { return tab.title }
        switch tab.currentLocation {
        case .local(let url):
            return compactDisplayPath(url.path, homeDirectory: homeDirectory)
        case .remote(let profileID, let path):
            let hostLabel = remoteProfileNames[profileID] ?? L10n.t("pane.server_label", "Сервер")
            return "\(hostLabel): \(compactDisplayPath(path, homeDirectory: nil))"
        case .archive(let archiveURL, let innerPath):
            let archiveName = archiveURL.lastPathComponent
            if innerPath.isEmpty { return archiveName }
            return "\(archiveName):/\(compactDisplayPath(innerPath, homeDirectory: nil))"
        case .searchResults(_, let title):
            return title
        }
    }

    public static func tabTooltip(
        for tab: PaneTabState,
        remoteProfileNames: [UUID: String] = [:]
    ) -> String {
        switch tab.currentLocation {
        case .local(let url):
            return L10n.f("pane.tab.tooltip_local", "Локально: %@", url.path)
        case .remote(let profileID, let path):
            let hostLabel = remoteProfileNames[profileID] ?? L10n.t("pane.tab.remote_fallback", "удалённый")
            return L10n.f("pane.tab.tooltip_remote", "Сервер (%@): %@", hostLabel, path)
        case .archive(let archiveURL, let innerPath):
            if innerPath.isEmpty { return L10n.f("pane.tab.tooltip_archive", "Архив: %@", archiveURL.path) }
            return L10n.f("pane.tab.tooltip_archive_inner", "Архив: %@ → /%@", archiveURL.path, innerPath)
        case .searchResults(_, let title):
            return title
        }
    }

    public static func terminalHeaderSubtitle(
        for syncURL: URL?,
        isRemotePanelActive: Bool,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        let baseLabel: String
        if let syncURL {
            baseLabel = abbreviateHome(syncURL.path, homeDirectory: homeDirectory)
        } else {
            baseLabel = L10n.t("terminal.local_mac", "Локальный Mac")
        }
        if isRemotePanelActive {
            return syncURL == nil
                ? L10n.t("terminal.local_mac_remote_active", "Локальный Mac (активная панель на сервере)")
                : L10n.f("terminal.local_mac_path_remote_active", "Локальный Mac · %@ (активная панель на сервере)", baseLabel)
        }
        return syncURL == nil ? L10n.t("terminal.local", "Локально") : L10n.f("terminal.local_path", "Локально · %@", baseLabel)
    }

    static func compactDisplayPath(_ rawPath: String, homeDirectory: String?) -> String {
        let display = homeDirectory.map { abbreviateHome(rawPath, homeDirectory: $0) } ?? rawPath
        if display == "/" || display == "~" || display.isEmpty {
            return display.isEmpty ? "/" : display
        }
        let isHome = display.hasPrefix("~/")
        let isAbsolute = display.hasPrefix("/")
        let trimmed = isHome ? String(display.dropFirst(2)) : (isAbsolute ? String(display.dropFirst()) : display)
        let components = trimmed.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return isHome ? "~" : "/" }
        if isHome {
            return components.count <= 2
                ? "~/" + components.joined(separator: "/")
                : "~/…/" + components.suffix(2).joined(separator: "/")
        }
        if isAbsolute {
            return components.count <= 3
                ? "/" + components.joined(separator: "/")
                : "/…/" + components.suffix(2).joined(separator: "/")
        }
        return components.count <= 3
            ? components.joined(separator: "/")
            : "…/" + components.suffix(2).joined(separator: "/")
    }

    private static func abbreviateHome(_ path: String, homeDirectory: String) -> String {
        guard !homeDirectory.isEmpty else { return path }
        let normalizedHome = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        if path == normalizedHome { return "~" }
        if path.hasPrefix(normalizedHome + "/") {
            return "~" + String(path.dropFirst(normalizedHome.count))
        }
        return path
    }
}
