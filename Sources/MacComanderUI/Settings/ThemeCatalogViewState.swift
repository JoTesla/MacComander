import CoreModels
import Foundation
import os

private let themeCacheLogger = Logger(subsystem: "com.maccomander.app", category: "themes")

/// Подвкладка раздела «Цветовые схемы» в окне настроек.
enum ThemeSettingsSubTab: String, CaseIterable, Identifiable {
    case collection
    case automation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .collection:
            return L10n.t("settings.themes.tab.collection", "Темы и каталог")
        case .automation:
            return L10n.t("settings.themes.tab.automation", "Настройки")
        }
    }
}

/// Состояние каталога, локального кэша и временного предпросмотра тем в окне настроек.
@MainActor
final class ThemeCatalogViewState: ObservableObject {
    @Published var selectedSubTab: ThemeSettingsSubTab = .collection
    @Published var selectedCatalog: ThemeCatalogSource = .iterm2GitHub
    @Published var searchQuery = ""
    @Published var catalogItems: [ThemeCatalogItem] = []
    @Published var isLoadingCatalog = false
    @Published var installingID: String?
    @Published var previewingID: String?
    @Published var activePreviewCatalogID: String?
    @Published var previewCache: [String: AppColorTheme] = [:]
    @Published var statusMessage = ""
    @Published var isError = false

    let cacheStore: ThemeCatalogCacheStore
    var catalogTask: Task<Void, Never>?
    var installTask: Task<Void, Never>?
    var previewTask: Task<Void, Never>?
    var cacheTask: Task<Void, Never>?

    init(cacheStore: ThemeCatalogCacheStore = .shared) {
        self.cacheStore = cacheStore
    }

    var filteredItems: [ThemeCatalogItem] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return catalogItems }
        return catalogItems.filter {
            $0.name.lowercased().contains(query) || $0.subtitle.lowercased().contains(query)
        }
    }

    func cancelAllTasks() {
        catalogTask?.cancel()
        installTask?.cancel()
        previewTask?.cancel()
        cacheTask?.cancel()
    }

    /// Восстанавливает закэшированный список текущего каталога и превью-палитры с диска.
    func restoreFromCache() {
        cacheTask?.cancel()
        let source = selectedCatalog
        let store = cacheStore
        cacheTask = Task {
            async let previewsTask = store.loadPreviews()
            async let catalogTask = store.loadCatalog(for: source)
            let diskPreviews = await previewsTask
            let cachedCatalog = await catalogTask
            guard !Task.isCancelled else { return }

            for (id, theme) in diskPreviews where previewCache[id] == nil {
                previewCache[id] = theme
            }

            if selectedCatalog == source && !isLoadingCatalog {
                if let cached = cachedCatalog {
                    catalogItems = cached.items
                    isError = false
                    statusMessage = L10n.f("settings.themes.from_cache", "Из кэша: %d тем", cached.items.count)
                    themeCacheLogger.info("Восстановлен кэш каталога \(source.rawValue, privacy: .public): \(cached.items.count) тем")
                } else {
                    catalogItems = []
                    isError = false
                    statusMessage = ""
                }
            }
        }
    }

    /// Переключает активный источник каталога и подгружает его кэш с диска без потери превью-палитр.
    func switchCatalog(to newSource: ThemeCatalogSource) {
        _ = newSource
        catalogTask?.cancel()
        isLoadingCatalog = false
        restoreFromCache()
    }

    /// Загружает актуальный список тем из сети и сохраняет его в локальный кэш.
    func loadCatalog(using service: ThemeCatalogService) {
        catalogTask?.cancel()
        cacheTask?.cancel()
        isLoadingCatalog = true
        statusMessage = ""
        isError = false

        let source = selectedCatalog
        let query = searchQuery
        let store = cacheStore
        themeCacheLogger.info("Загрузка каталога тем: \(source.rawValue, privacy: .public)")

        catalogTask = Task {
            do {
                let items: [ThemeCatalogItem]
                switch source {
                case .iterm2GitHub: items = try await service.fetchITerm2Catalog()
                case .openVSX: items = try await service.fetchOpenVSXCatalog(query: query)
                }
                guard !Task.isCancelled else { return }

                catalogItems = items
                statusMessage = L10n.f("settings.themes.updated_count", "Обновлено: %d тем", items.count)
                isLoadingCatalog = false
                themeCacheLogger.info("Каталог \(source.rawValue, privacy: .public) загружен: \(items.count) тем")

                let mergeExisting = (source == .openVSX && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                _ = try? await store.saveCatalog(items, for: source, mergeExisting: mergeExisting)
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    return
                }
                themeCacheLogger.error("Ошибка загрузки каталога \(source.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                isError = true
                statusMessage = error.localizedDescription
                isLoadingCatalog = false
            }
        }
    }

    /// Сохраняет превью-палитру темы в память и на диск.
    func cachePreview(_ theme: AppColorTheme, for itemID: String) {
        previewCache[itemID] = theme
        let store = cacheStore
        Task {
            try? await store.savePreview(theme, for: itemID)
        }
    }

    /// Проверяет, установлена ли уже тема из каталога среди локальных тем.
    func isInstalled(_ item: ThemeCatalogItem, in installedThemes: [AppColorTheme]) -> Bool {
        Self.isItemInstalled(item, cachedPreview: previewCache[item.id], installedThemes: installedThemes)
    }

    static func isItemInstalled(
        _ item: ThemeCatalogItem,
        cachedPreview: AppColorTheme?,
        installedThemes: [AppColorTheme]
    ) -> Bool {
        if let cached = cachedPreview {
            let cachedNorm = normalizeThemeName(cached.name)
            if installedThemes.contains(where: { $0.id == cached.id || normalizeThemeName($0.name) == cachedNorm }) {
                return true
            }
        }

        let itemNorm = normalizeThemeName(item.name)
        guard !itemNorm.isEmpty else { return false }
        if installedThemes.contains(where: { normalizeThemeName($0.name) == itemNorm }) {
            return true
        }

        guard item.source == .openVSX, itemNorm.count >= 4 else { return false }
        let variantSuffixes: Set<String> = [
            "dark", "light", "dimmed", "soft", "hard", "medium",
            "default", "high contrast", "mocha", "latte", "frappe",
            "macchiato", "night", "day", "storm", "moon"
        ]
        for installed in installedThemes where installed.source == .vscode {
            let installedNorm = normalizeThemeName(installed.name)
            guard installedNorm.hasPrefix(itemNorm + " ") else { continue }
            let suffix = String(installedNorm.dropFirst(itemNorm.count + 1))
            if variantSuffixes.contains(suffix) {
                return true
            }
        }
        return false
    }

    private static func normalizeThemeName(_ raw: String) -> String {
        var value = raw.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        let removableSuffixes = [
            " (built in)", " (built-in)", " color theme",
            " theme", " for vscode", " for vs code", " official"
        ]
        var changed = true
        while changed {
            changed = false
            value = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            for suffix in removableSuffixes where value.hasSuffix(suffix) {
                value = String(value.dropLast(suffix.count))
                changed = true
            }
        }
        return value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
