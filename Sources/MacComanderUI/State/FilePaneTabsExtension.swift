import CoreFileSystem
import CoreModels
import Foundation

/// Управление вкладками, выделением и сортировкой для `FilePaneViewModel`.
extension FilePaneViewModel {
    public func selectAll() {
        selectedIDs = Set(visibleItems.filter { !$0.isParentEntry }.map(\.id))
    }

    public func invertSelection() {
        let selectable = Set(visibleItems.filter { !$0.isParentEntry }.map(\.id))
        selectedIDs = selectable.symmetricDifference(selectedIDs)
    }

    public func selectByMask(_ pattern: String) {
        let matcher = WildcardMaskMatcher(pattern: pattern)
        for item in visibleItems where !item.isParentEntry && matcher.matches(item.name) {
            selectedIDs.insert(item.id)
        }
    }

    public func deselectByMask(_ pattern: String) {
        let matcher = WildcardMaskMatcher(pattern: pattern)
        for item in visibleItems where !item.isParentEntry && matcher.matches(item.name) {
            selectedIDs.remove(item.id)
        }
    }

    public func toggleSelection(for item: FileItem) {
        guard !item.isParentEntry else { return }
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }
    public func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        activeTabIndex = index
        reload()
        onSessionChanged?()
        onDirectoryChanged?(currentURL)
    }

    public var activeViewMode: PaneViewMode {
        activeTab.viewMode
    }

    public func setActiveTabViewMode(_ mode: PaneViewMode) {
        guard tabs.indices.contains(activeTabIndex), tabs[activeTabIndex].viewMode != mode else { return }
        tabs[activeTabIndex].viewMode = mode
        onSessionChanged?()
    }

    public func addTab(url: URL? = nil, viewMode: PaneViewMode? = nil) {
        let target = (url ?? currentURL).standardizedFileURL
        let resolvedMode = viewMode ?? activeTab.viewMode
        tabs.append(PaneTabState(currentURL: target, viewMode: resolvedMode))
        activeTabIndex = tabs.count - 1
        reload()
        onSessionChanged?()
    }

    public func duplicateTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        tabs.insert(tabs[index].duplicated(), at: index + 1)
        activeTabIndex = index + 1
        reload()
        onSessionChanged?()
    }

    public func closeTab(at index: Int) {
        guard tabs.count > 1, tabs.indices.contains(index) else { return }
        let removed = tabs.remove(at: index)
        removeSearchResultsStorage(for: removed)
        activeTabIndex = min(activeTabIndex, tabs.count - 1)
        reload()
        onSessionChanged?()
    }

    public func toggleLock(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        tabs[index].toggleLock()
        onSessionChanged?()
    }

    public func moveTab(from sourceIndex: Int, to destinationIndex: Int) {
        guard tabs.indices.contains(sourceIndex),
              tabs.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else {
            return
        }
        let activeID = activeTab.id
        let moved = tabs.remove(at: sourceIndex)
        tabs.insert(moved, at: destinationIndex)
        if let newActive = tabs.firstIndex(where: { $0.id == activeID }) {
            activeTabIndex = newActive
        }
        onSessionChanged?()
    }

    public func setSortColumn(_ column: FileSortColumn) {
        var descriptor = sortDescriptor
        if descriptor.column == column {
            descriptor.direction = descriptor.direction.toggled()
        } else {
            descriptor.column = column
            descriptor.direction = .ascending
        }
        sortDescriptor = descriptor
    }

    /// Выводит все вкладки (включая неактивные и закреплённые) с отключаемого тома и закрывает его watcher.
    @discardableResult
    public func evacuateVolume(rootURL: URL, fallbackURL: URL) -> Bool {
        let targetPath = rootURL.standardizedFileURL.path
        let safeFallback = fallbackURL.standardizedFileURL
        let prefix = targetPath == "/" ? "/" : targetPath + "/"
        var touchedAny = false
        var touchedActive = false
        for i in tabs.indices {
            let tabPath = tabs[i].currentURL.standardizedFileURL.path
            let isOnVolume = tabPath == targetPath || tabPath.hasPrefix(prefix)
            let lockOnVolume = tabs[i].rootLockURL.map {
                let lp = $0.standardizedFileURL.path
                return lp == targetPath || lp.hasPrefix(prefix)
            } ?? false
            guard isOnVolume || lockOnVolume else { continue }
            touchedAny = true
            if i == activeTabIndex { touchedActive = true }
            tabs[i].rootLockURL = nil
            tabs[i].virtualLocation = nil
            tabs[i].searchResultsID = nil
            tabs[i].currentURL = safeFallback
            tabs[i].title = PaneTabState.displayTitle(for: safeFallback)
            tabs[i].history.append(safeFallback)
            tabs[i].historyIndex = tabs[i].history.count - 1
        }
        if touchedActive {
            stopWatcher()
            reload()
            onDirectoryChanged?(safeFallback)
        }
        if touchedAny { onSessionChanged?() }
        return touchedAny
    }
}
