import CoreModels
import Foundation

/// Состояние каталога и временного предпросмотра тем в окне настроек.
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

    var catalogTask: Task<Void, Never>?
    var installTask: Task<Void, Never>?
    var previewTask: Task<Void, Never>?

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
    }
}
