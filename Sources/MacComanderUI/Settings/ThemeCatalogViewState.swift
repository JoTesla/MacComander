import CoreModels
import Foundation

/// Состояние каталога, локального кэша и временного предпросмотра тем в окне настроек.
@MainActor
final class ThemeCatalogViewState: ObservableObject {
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
                    statusMessage = "Из кэша: \(cached.items.count) тем"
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

        catalogTask = Task {
            do {
                let items: [ThemeCatalogItem]
                switch source {
                case .iterm2GitHub: items = try await service.fetchITerm2Catalog()
                case .openVSX: items = try await service.fetchOpenVSXCatalog(query: query)
                }
                guard !Task.isCancelled else { return }

                catalogItems = items
                statusMessage = "Обновлено: \(items.count) тем"
                isLoadingCatalog = false

                let mergeExisting = (source == .openVSX && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                _ = try? await store.saveCatalog(items, for: source, mergeExisting: mergeExisting)
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    return
                }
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
}
