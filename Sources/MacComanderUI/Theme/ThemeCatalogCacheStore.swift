import CoreModels
import Foundation

/// Снимок сохранённого на диске онлайн-каталога тем.
public struct CachedThemeCatalog: Codable, Sendable, Equatable {
    public let source: ThemeCatalogSource
    public let updatedAt: Date
    public let items: [ThemeCatalogItem]

    public init(source: ThemeCatalogSource, updatedAt: Date = Date(), items: [ThemeCatalogItem]) {
        self.source = source
        self.updatedAt = updatedAt
        self.items = items
    }
}

/// Локальное дисковое хранилище списков каталога тем и предзагруженных палитр (`~/Library/Caches/MacComander/ThemeCatalog/`).
public actor ThemeCatalogCacheStore {
    public static let shared = ThemeCatalogCacheStore()

    private let cacheDirectory: URL
    private var cachedPreviewsMemory: [String: AppColorTheme]?

    /// Возвращает стандартную системную директорию кэша приложения в macOS.
    public static func defaultCacheDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("MacComander", isDirectory: true)
            .appendingPathComponent("ThemeCatalog", isDirectory: true)
    }

    public init(cacheDirectory: URL = ThemeCatalogCacheStore.defaultCacheDirectory()) {
        self.cacheDirectory = cacheDirectory
    }

    /// Загружает сохранённый список тем для выбранного каталога; при отсутствии или повреждении файла возвращает `nil`.
    public func loadCatalog(for source: ThemeCatalogSource) -> CachedThemeCatalog? {
        let fileURL = cacheDirectory.appendingPathComponent(source.cacheFileName)
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedThemeCatalog.self, from: data)
    }

    /// Сохраняет список тем в локальный кэш, при `mergeExisting` объединяя со старыми записями без дубликатов.
    @discardableResult
    public func saveCatalog(
        _ items: [ThemeCatalogItem],
        for source: ThemeCatalogSource,
        mergeExisting: Bool = false
    ) throws -> CachedThemeCatalog {
        let finalItems: [ThemeCatalogItem]
        if mergeExisting, let existing = loadCatalog(for: source) {
            finalItems = Self.mergedCatalogItems(fresh: items, existing: existing.items)
        } else {
            finalItems = Self.deduplicatedItems(items)
        }
        let snapshot = CachedThemeCatalog(source: source, updatedAt: Date(), items: finalItems)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try ensureCacheDirectoryExists()
        let fileURL = cacheDirectory.appendingPathComponent(source.cacheFileName)
        try data.write(to: fileURL, options: .atomic)
        return snapshot
    }

    /// Возвращает словарь закэшированных превью-палитр тем (`[item.id: AppColorTheme]`).
    public func loadPreviews() -> [String: AppColorTheme] {
        if let inMemory = cachedPreviewsMemory {
            return inMemory
        }
        let fileURL = cacheDirectory.appendingPathComponent("previews.json")
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: AppColorTheme].self, from: data) else {
            cachedPreviewsMemory = [:]
            return [:]
        }
        cachedPreviewsMemory = decoded
        return decoded
    }

    /// Сохраняет палитру одной темы в локальный кэш превью.
    public func savePreview(_ theme: AppColorTheme, for itemID: String) throws {
        var current = loadPreviews()
        current[itemID] = theme
        try savePreviews(current)
    }

    /// Полностью записывает словарь превью-палитр на диск.
    public func savePreviews(_ previews: [String: AppColorTheme]) throws {
        cachedPreviewsMemory = previews
        let data = try JSONEncoder().encode(previews)
        try ensureCacheDirectoryExists()
        let fileURL = cacheDirectory.appendingPathComponent("previews.json")
        try data.write(to: fileURL, options: .atomic)
    }

    private func ensureCacheDirectoryExists() throws {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    private static func deduplicatedItems(_ items: [ThemeCatalogItem]) -> [ThemeCatalogItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private static func mergedCatalogItems(
        fresh: [ThemeCatalogItem],
        existing: [ThemeCatalogItem]
    ) -> [ThemeCatalogItem] {
        var byID: [String: ThemeCatalogItem] = [:]
        for item in existing { byID[item.id] = item }
        for item in fresh { byID[item.id] = item }

        var result: [ThemeCatalogItem] = []
        var added = Set<String>()
        for item in fresh {
            if added.insert(item.id).inserted, let resolved = byID[item.id] {
                result.append(resolved)
            }
        }
        for item in existing {
            if added.insert(item.id).inserted, let resolved = byID[item.id] {
                result.append(resolved)
            }
        }
        return result
    }
}
