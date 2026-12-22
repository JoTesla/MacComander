import CoreFileSystem
import CoreModels
import Foundation

/// Управление вкладками, выделением и сортировкой для `FilePaneViewModel`.
extension FilePaneViewModel {
    public func selectAll() {
        clearShiftSelectionAnchor()
        selectedIDs = Set(visibleItems.filter { !$0.isParentEntry }.map(\.id))
    }

    public func invertSelection() {
        clearShiftSelectionAnchor()
        let selectable = Set(visibleItems.filter { !$0.isParentEntry }.map(\.id))
        selectedIDs = selectable.symmetricDifference(selectedIDs)
    }

    public func selectByMask(_ pattern: String) {
        clearShiftSelectionAnchor()
        let matcher = WildcardMaskMatcher(pattern: pattern)
        for item in visibleItems where !item.isParentEntry && matcher.matches(item.name) {
            selectedIDs.insert(item.id)
        }
    }

    public func deselectByMask(_ pattern: String) {
        clearShiftSelectionAnchor()
        let matcher = WildcardMaskMatcher(pattern: pattern)
        for item in visibleItems where !item.isParentEntry && matcher.matches(item.name) {
            selectedIDs.remove(item.id)
        }
    }

    public func toggleSelection(for item: FileItem) {
        guard !item.isParentEntry else { return }
        clearShiftSelectionAnchor()
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }

    public func clearShiftSelectionAnchor() {
        shiftSelectionAnchorID = nil
        shiftSelectionBaseIDs = []
    }

    public func setSelected(_ isSelected: Bool, for item: FileItem) {
        guard !item.isParentEntry else { return }
        if isSelected {
            selectedIDs.insert(item.id)
        } else {
            selectedIDs.remove(item.id)
        }
    }

    /// Переключает или принудительно задаёт выделение элемента по индексу (для правой кнопки мыши и Cmd+клик).
    @discardableResult
    public func toggleSelection(at index: Int, forcedState: Bool? = nil) -> Bool? {
        guard visibleItems.indices.contains(index) else { return nil }
        let item = visibleItems[index]
        guard !item.isParentEntry else { return nil }
        let nextState = forcedState ?? !selectedIDs.contains(item.id)
        setSelected(nextState, for: item)
        cursorID = item.id
        clearShiftSelectionAnchor()
        if nextState && item.isDirectory {
            calculateSizeIfNeeded(for: item)
        }
        return nextState
    }

    /// Расширяет или сужает диапазонное выделение от якоря до целевого индекса (`Shift+стрелки` / `Shift+клик`).
    public func extendShiftSelection(to targetIndex: Int) {
        guard visibleItems.indices.contains(targetIndex) else { return }
        if shiftSelectionAnchorID == nil {
            shiftSelectionAnchorID = cursorID ?? visibleItems[targetIndex].id
            shiftSelectionBaseIDs = selectedIDs
        }
        let anchorIndex = shiftSelectionAnchorID.flatMap { anchorID in
            visibleItems.firstIndex(where: { $0.id == anchorID })
        } ?? targetIndex
        let lower = min(anchorIndex, targetIndex)
        let upper = max(anchorIndex, targetIndex)
        let previous = selectedIDs
        let rangeIDs = Set(visibleItems[lower...upper].filter { !$0.isParentEntry }.map(\.id))
        selectedIDs = shiftSelectionBaseIDs.union(rangeIDs)
        cursorID = visibleItems[targetIndex].id
        let added = selectedIDs.subtracting(previous)
        for item in visibleItems where added.contains(item.id) && item.isDirectory && !item.isParentEntry {
            calculateSizeIfNeeded(for: item)
        }
    }
    public func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        cancelAllSizeCalculations()
        activeTabIndex = index
        reload()
        onSessionChanged?()
        onDirectoryChanged?(currentURL)
    }

    public func selectNextTab() {
        guard tabs.count > 1 else { return }
        selectTab(at: (activeTabIndex + 1) % tabs.count)
    }

    public func selectPreviousTab() {
        guard tabs.count > 1 else { return }
        selectTab(at: (activeTabIndex - 1 + tabs.count) % tabs.count)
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
        cancelAllSizeCalculations()
        let target = (url ?? currentURL).standardizedFileURL
        let resolvedMode = viewMode ?? activeTab.viewMode
        tabs.append(PaneTabState(currentURL: target, sortDescriptor: FileSortDescriptor(foldersFirst: foldersAlwaysOnTop), viewMode: resolvedMode))
        activeTabIndex = tabs.count - 1
        reload()
        onSessionChanged?()
    }

    public func duplicateTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        cancelAllSizeCalculations()
        tabs.insert(tabs[index].duplicated(), at: index + 1)
        activeTabIndex = index + 1
        reload()
        onSessionChanged?()
    }

    public func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        closeTab(at: index)
    }

    public func closeTab(at index: Int) {
        guard tabs.count > 1, tabs.indices.contains(index) else { return }
        let wasActive = (index == activeTabIndex)
        let removed = tabs.remove(at: index)
        removeSearchResultsStorage(for: removed)
        if index < activeTabIndex {
            activeTabIndex -= 1
            onSessionChanged?()
            return
        }
        if wasActive {
            cancelAllSizeCalculations()
            activeTabIndex = min(activeTabIndex, tabs.count - 1)
            selectedIDs.removeAll()
            cursorID = nil
            reload()
        }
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
        descriptor.foldersFirst = foldersAlwaysOnTop
        sortDescriptor = descriptor
    }

    /// Обновляет режим «папки всегда сверху» для всех вкладок и сразу пересортирует текущий список.
    public func setFoldersAlwaysOnTop(_ enabled: Bool) {
        let changed = foldersAlwaysOnTop != enabled
        foldersAlwaysOnTop = enabled
        var updatedActive = false
        for i in tabs.indices where tabs[i].sortDescriptor.foldersFirst != enabled {
            tabs[i].sortDescriptor.foldersFirst = enabled
            if i == activeTabIndex { updatedActive = true }
        }
        if changed || updatedActive {
            items = activeTab.sortDescriptor.sort(items)
            onSessionChanged?()
        }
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
            cancelAllSizeCalculations()
            stopWatcher()
            reload()
            onDirectoryChanged?(safeFallback)
        }
        if touchedAny { onSessionChanged?() }
        return touchedAny
    }
}

extension WorkspaceViewModel {
    /// Синхронизирует настройку «Показывать папки всегда сверху» между обеими панелями.
    public func setFoldersAlwaysOnTop(_ enabled: Bool) {
        leftPane.setFoldersAlwaysOnTop(enabled)
        rightPane.setFoldersAlwaysOnTop(enabled)
    }
}
