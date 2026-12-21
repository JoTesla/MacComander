import Foundation

/// Семантическая версия формата `major.minor.patch[-prerelease]`.
public struct SemanticVersion: Comparable, Codable, Sendable, Hashable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.prerelease = (prerelease?.isEmpty == false) ? prerelease : nil
    }

    public init?(string: String) {
        var trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreParts = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard coreParts.count >= 2 && coreParts.count <= 3,
              let major = Int(coreParts[0]),
              let minor = Int(coreParts[1]) else {
            return nil
        }
        let patch: Int
        if coreParts.count == 3 {
            guard let parsedPatch = Int(coreParts[2]) else { return nil }
            patch = parsedPatch
        } else {
            patch = 0
        }
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }

        let prerelease = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
        self.init(major: major, minor: minor, patch: patch, prerelease: prerelease)
    }

    public var description: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (nil, .some): return false
        case (.some, nil): return true
        case (.some(let l), .some(let r)):
            return l.compare(r, options: [.numeric]) == .orderedAscending
        }
    }
}

/// Интервал фоновой проверки обновлений.
public enum UpdateCheckInterval: String, Codable, CaseIterable, Sendable, Identifiable {
    case every15Minutes
    case hourly
    case daily
    case weekly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .every15Minutes: return L10n.t("update.interval.15m", "Каждые 15 минут")
        case .hourly: return L10n.t("update.interval.hourly", "Раз в час")
        case .daily: return L10n.t("update.interval.daily", "Раз в день")
        case .weekly: return L10n.t("update.interval.weekly", "Раз в неделю")
        }
    }

    public var timeInterval: TimeInterval {
        switch self {
        case .every15Minutes: return 900
        case .hourly: return 3600
        case .daily: return 86400
        case .weekly: return 604800
        }
    }
}

/// Режим установки обнаруженных обновлений.
public enum UpdateInstallMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case manual
    case automatic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: return L10n.t("update.install.manual", "Вручную")
        case .automatic: return L10n.t("update.install.automatic", "Автоматически")
        }
    }
}

/// Способ доставки уведомлений о новых версиях приложения.
public enum UpdateNotificationDelivery: String, Codable, CaseIterable, Sendable, Identifiable {
    case inApp
    case systemPush

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inApp: return L10n.t("update.delivery.in_app", "Только в окне приложения")
        case .systemPush: return L10n.t("update.delivery.system_push", "Системный пуш macOS")
        }
    }

    public var description: String {
        switch self {
        case .inApp:
            return L10n.t("update.delivery.in_app.desc", "Баннер появляется только внутри окна MacComander во время работы.")
        case .systemPush:
            return L10n.t("update.delivery.system_push.desc", "Проверка работает и при свёрнутом процессе (пока горит точка в Dock) и отправляет пуш macOS.")
        }
    }
}

/// Текущий статус разрешения системных уведомлений macOS для MacComander.
public enum SystemNotificationPermissionStatus: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case unavailable
}

/// Информация о релизе приложения на GitHub Releases.
public struct AppReleaseInfo: Codable, Sendable, Equatable {
    public let tagName: String
    public let version: SemanticVersion
    public let name: String
    public let notes: String
    public let publishedAt: Date?
    public let htmlURL: URL
    public let dmgDownloadURL: URL
    public let dmgFileName: String
    public let dmgSize: Int64
    public let checksumsDownloadURL: URL?

    public init(
        tagName: String,
        version: SemanticVersion,
        name: String,
        notes: String,
        publishedAt: Date?,
        htmlURL: URL,
        dmgDownloadURL: URL,
        dmgFileName: String,
        dmgSize: Int64,
        checksumsDownloadURL: URL?
    ) {
        self.tagName = tagName
        self.version = version
        self.name = name
        self.notes = notes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.dmgDownloadURL = dmgDownloadURL
        self.dmgFileName = dmgFileName
        self.dmgSize = dmgSize
        self.checksumsDownloadURL = checksumsDownloadURL
    }
}

/// Текущее состояние процесса проверки и установки обновлений.
public enum AppUpdateState: Sendable, Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(AppReleaseInfo)
    case downloading(release: AppReleaseInfo, progress: Double)
    case verifying(release: AppReleaseInfo)
    case installing(release: AppReleaseInfo)
    case relaunching(release: AppReleaseInfo)
    case failed(message: String)

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing, .relaunching:
            return true
        case .idle, .upToDate, .available, .failed:
            return false
        }
    }

    public var isInstallingOrDownloading: Bool {
        switch self {
        case .downloading, .verifying, .installing, .relaunching:
            return true
        case .idle, .checking, .upToDate, .available, .failed:
            return false
        }
    }
}
