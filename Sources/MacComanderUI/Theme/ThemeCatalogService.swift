import CoreModels
import Foundation

/// Протокол загрузки данных из сети для каталога тем (подменяется моком в тестах).
public protocol ThemeNetworkFetching: Sendable {
    func fetchData(from url: URL) async throws -> Data
}

/// Дефолтная реализация сетевого загрузчика с ограниченными таймаутами и лимитом 50 МБ.
public struct URLSessionThemeFetcher: ThemeNetworkFetching {
    public static let maxResponseBytes = 50 * 1024 * 1024
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    public func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("MacComander/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ThemeCatalogError.httpError((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let expected = http.expectedContentLength
        if expected > Int64(Self.maxResponseBytes) || data.count > Self.maxResponseBytes {
            throw ThemeCatalogError.responseTooLarge(maxBytes: Self.maxResponseBytes)
        }
        return data
    }
}

/// Источник онлайн-каталога тем.
public enum ThemeCatalogSource: String, CaseIterable, Codable, Sendable, Identifiable {
    case iterm2GitHub = "iTerm2-Color-Schemes (GitHub)"
    case openVSX = "Open VSX Themes"
    public var id: String { rawValue }

    /// Имя файла локального кэша для каталога.
    public var cacheFileName: String {
        switch self {
        case .iterm2GitHub: return "iterm2-catalog.json"
        case .openVSX: return "openvsx-catalog.json"
        }
    }
}

/// Элемент каталога доступных к установке тем.
public struct ThemeCatalogItem: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let source: ThemeCatalogSource
    public let downloadURL: URL
    public let isVSIX: Bool

    public init(id: String, name: String, subtitle: String, source: ThemeCatalogSource, downloadURL: URL, isVSIX: Bool) {
        self.id = id; self.name = name; self.subtitle = subtitle
        self.source = source; self.downloadURL = downloadURL; self.isVSIX = isVSIX
    }
}

public enum ThemeCatalogError: LocalizedError, Sendable, Equatable {
    case httpError(Int)
    case responseTooLarge(maxBytes: Int)
    case invalidCatalogResponse
    case archiveExtractionFailed(String)
    case themeNotFoundInVSIX
    case iconPackNotColorTheme
    case unsafeArchivePath(String)
    case timedOut(seconds: Int)

    public var errorDescription: String? {
        switch self {
        case .httpError(let code): return L10n.f("err.theme.http", "Ошибка сети (HTTP %d)", code)
        case .responseTooLarge(let maxBytes): return L10n.f("err.theme.too_large", "Файл темы превышает лимит %d МБ", maxBytes / (1024 * 1024))
        case .invalidCatalogResponse: return L10n.t("err.theme.invalid_catalog", "Не удалось разобрать ответ каталога тем")
        case .archiveExtractionFailed(let msg): return L10n.f("err.theme.vsix_extract", "Ошибка распаковки VSIX: %@", msg)
        case .themeNotFoundInVSIX: return L10n.t("err.theme.vsix_not_found", "В пакете VSIX не найден файл темы")
        case .iconPackNotColorTheme: return L10n.t("err.theme.icon_pack", "Пакет содержит только набор иконок, без цветовой темы")
        case .unsafeArchivePath(let path): return L10n.f("err.theme.unsafe_path", "Небезопасный путь или ссылка в архиве: %@", path)
        case .timedOut(let seconds): return L10n.f("err.theme.timeout", "Превышено время ожидания загрузки темы (%d с)", seconds)
        }
    }
}

/// Сервис загрузки онлайн-каталогов, локального импорта и безопасной распаковки `.vsix`.
public struct ThemeCatalogService: Sendable {
    private let fetcher: any ThemeNetworkFetching

    public init(fetcher: any ThemeNetworkFetching = URLSessionThemeFetcher()) {
        self.fetcher = fetcher
    }

    /// Выполняет асинхронную операцию с жёстким таймаутом и отменой при превышении времени.
    public static func withTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let clamped = max(0.05, seconds)
        let displaySeconds = max(1, Int(clamped.rounded()))
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
                throw ThemeCatalogError.timedOut(seconds: displaySeconds)
            }
            guard let first = try await group.next() else {
                throw CancellationError()
            }
            group.cancelAll()
            return first
        }
    }

    public func fetchITerm2Catalog() async throws -> [ThemeCatalogItem] {
        guard let url = URL(string: "https://api.github.com/repos/mbadolato/iTerm2-Color-Schemes/contents/vscode") else {
            throw ThemeCatalogError.invalidCatalogResponse
        }
        let data = try await fetcher.fetchData(from: url)
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ThemeCatalogError.invalidCatalogResponse
        }
        return entries.compactMap { entry in
            guard let fileName = entry["name"] as? String, fileName.lowercased().hasSuffix(".json") else { return nil }
            let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
            let rawString = (entry["download_url"] as? String)
                ?? "https://raw.githubusercontent.com/mbadolato/iTerm2-Color-Schemes/master/vscode/\(encoded)"
            guard let dlURL = URL(string: rawString) else { return nil }
            return ThemeCatalogItem(id: "gh.\(fileName)", name: String(fileName.dropLast(5)), subtitle: "iTerm2-Color-Schemes", source: .iterm2GitHub, downloadURL: dlURL, isVSIX: false)
        }
    }

    public func fetchOpenVSXCatalog(query: String = "") async throws -> [ThemeCatalogItem] {
        var comps = URLComponents(string: "https://open-vsx.org/api/-/search")!
        var items = [
            URLQueryItem(name: "category", value: "Themes"),
            URLQueryItem(name: "size", value: "25"),
            URLQueryItem(name: "sortBy", value: "downloadCount"),
            URLQueryItem(name: "sortOrder", value: "desc")
        ]
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { items.append(URLQueryItem(name: "query", value: query)) }
        comps.queryItems = items
        guard let url = comps.url else { throw ThemeCatalogError.invalidCatalogResponse }
        let data = try await fetcher.fetchData(from: url)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let extensions = root["extensions"] as? [[String: Any]] else {
            throw ThemeCatalogError.invalidCatalogResponse
        }
        return extensions.compactMap { ext in
            guard let files = ext["files"] as? [String: Any],
                  let dlString = files["download"] as? String,
                  let dlURL = URL(string: dlString) else { return nil }
            let rawName = (ext["name"] as? String) ?? ""
            let name = (ext["displayName"] as? String) ?? (rawName.isEmpty ? "Theme" : rawName)
            let desc = (ext["description"] as? String) ?? ""
            guard !Self.isIconOnlyExtension(displayName: name, name: rawName, description: desc) else { return nil }
            let ns = (ext["namespace"] as? String) ?? "Open VSX"
            return ThemeCatalogItem(id: "ovsx.\(ns).\(name)", name: name, subtitle: ns, source: .openVSX, downloadURL: dlURL, isVSIX: true)
        }
    }

    static func isIconOnlyExtension(displayName: String, name: String, description: String) -> Bool {
        let lowerName = name.lowercased()
        let combinedTitle = "\(displayName.lowercased()) \(lowerName)"
        if combinedTitle.contains("color theme") { return false }
        let markers = [
            "icon theme", "file icon", "product icon", "vscode-icons",
            "material-icon", "material icon", "seti", "file-icons", "icons theme"
        ]
        if markers.contains(where: { combinedTitle.contains($0) }) { return true }
        return lowerName.hasSuffix("-icons") || lowerName.hasSuffix(".icons")
    }

    public func install(item: ThemeCatalogItem, timeoutSeconds: Double = 15) async throws -> AppColorTheme {
        let fetcher = self.fetcher
        return try await Self.withTimeout(seconds: timeoutSeconds) {
            let data = try await fetcher.fetchData(from: item.downloadURL)
            try Task.checkCancellation()
            if item.isVSIX {
                return try await VSIXThemeExtractor.importVSIX(data: data, fallbackName: item.name)
            }
            return try ExternalThemeImporter.importTheme(from: data, fallbackName: item.name, fileExtension: "json")
        }
    }

    public func importLocalFile(url: URL) async throws -> AppColorTheme {
        let ext = url.pathExtension.lowercased()
        let fallback = url.deletingPathExtension().lastPathComponent
        let work = Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }
        let data = try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
        if ext == "vsix" { return try await VSIXThemeExtractor.importVSIX(data: data, fallbackName: fallback) }
        return try ExternalThemeImporter.importTheme(from: data, fallbackName: fallback, fileExtension: ext)
    }

    static func validateArchiveListing(_ listing: String) throws {
        try VSIXThemeExtractor.validateArchiveListing(listing)
    }

    static func runBsdtar(arguments: [String], box: ProcessCancellationBox = ProcessCancellationBox()) throws -> String {
        try VSIXThemeExtractor.runBsdtar(arguments: arguments, box: box)
    }
}
