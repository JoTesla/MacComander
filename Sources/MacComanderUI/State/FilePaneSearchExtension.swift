import CoreModels
import Darwin
import Foundation

/// Поддержка быстрого фильтра и виртуальных вкладок результатов поиска (`Feed to listbox`).
extension FilePaneViewModel {
    /// Исключает служебные файлы `.DS_Store`, если в настройках включено их скрытие.
    static func excludingDSStore(_ items: [FileItem], hideDSStore: Bool) -> [FileItem] {
        guard hideDSStore else { return items }
        return items.filter { $0.name.caseInsensitiveCompare(".DS_Store") != .orderedSame }
    }

    /// Элементы, видимые с учётом активного быстрого фильтра (`..` всегда сохраняется первым).
    public var visibleItems: [FileItem] {
        let base = Self.excludingDSStore(items, hideDSStore: hideDSStoreFiles)
        let query = quickFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return base
        }
        return base.filter { item in
            item.isParentEntry || item.name.localizedCaseInsensitiveContains(query)
        }
    }

    public var isActiveTabSearchResults: Bool {
        activeTab.isSearchResults
    }

    /// Открывает новую вкладку с результатами поиска (`Feed to listbox`).
    public func feedSearchResults(_ results: [FileItem], title: String? = nil) {
        let resolvedTitle = title ?? L10n.t("common.search", "Поиск")
        cancelAllSizeCalculations()
        let searchID = UUID()
        var tab = PaneTabState(currentURL: currentURL, title: resolvedTitle)
        tab.searchResultsID = searchID
        tabs.append(tab)
        activeTabIndex = tabs.count - 1
        let sorted = sortDescriptor.sort(results)
        searchResultsByTabID[searchID] = sorted
        items = sorted
        cursorID = sorted.first?.id
        quickFilterText = ""
        isQuickFilterVisible = false
        reload()
        onSessionChanged?()
    }

    /// Актуализирует список найденных файлов в фоне, исключая удалённые или перемещённые пути.
    func reloadSearchResults(searchID: UUID, preservingSelection: Bool) {
        let stored = searchResultsByTabID[searchID] ?? []
        let descriptor = sortDescriptor
        isLoading = true

        Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                stored.filter { item in
                    guard case .local(let url) = item.location else { return true }
                    var st = Darwin.stat()
                    return Darwin.lstat(url.path, &st) == 0
                }
            }
            let existing = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            let sorted = descriptor.sort(existing)
            self.searchResultsByTabID[searchID] = sorted
            guard self.activeTab.searchResultsID == searchID else { return }
            self.items = sorted
            if preservingSelection {
                self.selectedIDs.formIntersection(Set(sorted.map(\.id)))
            } else {
                self.selectedIDs.removeAll()
            }
            if self.cursorID == nil || !sorted.contains(where: { $0.id == self.cursorID }) {
                self.cursorID = sorted.first?.id
            }
            self.isLoading = false
        }
    }

    public func appendQuickFilterCharacter(_ chars: String) {
        isQuickFilterVisible = true
        quickFilterText.append(chars)
    }

    public func clearQuickFilter() {
        quickFilterText = ""
        isQuickFilterVisible = false
    }

    public func openQuickFilter() {
        isQuickFilterVisible = true
    }

    public func deleteLastQuickFilterCharacter() {
        if !quickFilterText.isEmpty {
            quickFilterText.removeLast()
            if quickFilterText.isEmpty {
                isQuickFilterVisible = false
            }
        } else if isQuickFilterVisible {
            isQuickFilterVisible = false
        }
    }

    public func handleBackspace(allowGoUp: Bool) {
        if isQuickFilterVisible || !quickFilterText.isEmpty {
            deleteLastQuickFilterCharacter()
            return
        }
        if allowGoUp {
            goUp()
        }
    }

    public func removeSearchResultsStorage(for tab: PaneTabState) {
        if let sid = tab.searchResultsID {
            searchResultsByTabID.removeValue(forKey: sid)
        }
    }
}
