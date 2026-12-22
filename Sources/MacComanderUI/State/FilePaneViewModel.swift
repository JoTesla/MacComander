import AppKit
import CoreArchives
import CoreFileSystem
import CoreModels
import CoreNetwork
import Foundation

/// Модель состояния одной файловой панели (вкладки, файлы, выделение, watcher).
@MainActor
public final class FilePaneViewModel: ObservableObject {
    @Published public var tabs: [PaneTabState]
    @Published public var activeTabIndex: Int
    @Published public internal(set) var items: [FileItem] = []
    @Published public var selectedIDs: Set<FileItem.ID> = []
    @Published public var cursorID: FileItem.ID?
    @Published public var showHiddenFiles: Bool
    @Published public var hideDSStoreFiles: Bool = true
    @Published public var foldersAlwaysOnTop: Bool = true
    @Published public var autoCalculateFolderSizes: Bool = false
    @Published public internal(set) var isLoading = false
    @Published public private(set) var loadingPath: String = ""
    @Published public var statusMessage: String = ""
    @Published public var quickFilterText: String = ""
    @Published public var isQuickFilterVisible: Bool = false
    @Published public internal(set) var calculatingSizeIDs: Set<FileItem.ID> = []
    @Published public private(set) var diskSpace: (availableBytes: Int64, totalBytes: Int64) = (0, 0)
    var searchResultsByTabID: [UUID: [FileItem]] = [:]
    var shiftSelectionAnchorID: FileItem.ID?
    var shiftSelectionBaseIDs: Set<FileItem.ID> = []
    var pendingNavigationCursorID: FileItem.ID?

    private let fileReader: LocalFileReader
    let sizeCalculator: DirectorySizeCalculator
    let folderSizeCache: FolderSizeCache = .shared
    private let volumeReader: VolumeInfoReader
    let archiveProvider: ArchiveVFSProvider = ArchiveVFSProvider()
    var networkProvider: NetworkVFSProvider?
    private var directoryWatcher: DirectoryWatcher?
    private var watchedURL: URL?
    private var loadTask: Task<Void, Never>?
    var sizeTask: Task<Void, Never>?
    var sizeRefreshTask: Task<Void, Never>?
    var itemSizeTasks: [FileItem.ID: Task<Void, Never>] = [:]
    var cachedDirectorySizes: [FileItem.ID: Int64] = [:]
    var cachedDirectorySizesLocation: VFSLocation?
    var directorySizeProvider: @Sendable (URL) async throws -> Int64 = {
        try await DirectorySizeCalculator().calculateSize(of: $0)
    }
    private var diskSpaceTask: Task<Void, Never>?
    var onSessionChanged: (() -> Void)?
    var onDirectoryChanged: ((URL) -> Void)?
    var externalURLOpener: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var isPackageChecker: (URL) -> Bool = { NSWorkspace.shared.isFilePackage(atPath: $0.resolvingSymlinksInPath().path) }
    var directoryReader: @Sendable (URL, Bool) async throws -> [FileItem] = { url, includeHidden in
        try await LocalFileReader().readDirectory(at: url, includeHidden: includeHidden)
    }

    public var activeTab: PaneTabState {
        let safeIndex = min(max(0, activeTabIndex), max(0, tabs.count - 1))
        return tabs[safeIndex]
    }

    public var currentURL: URL {
        activeTab.currentURL
    }

    public var sortDescriptor: FileSortDescriptor {
        get { activeTab.sortDescriptor }
        set {
            guard tabs.indices.contains(activeTabIndex) else { return }
            tabs[activeTabIndex].sortDescriptor = newValue
            items = newValue.sort(items)
            onSessionChanged?()
        }
    }

    public var selectedCount: Int { selectedIDs.count }

    public var totalFileCount: Int {
        items.filter { !$0.isParentEntry }.count
    }

    public var selectedBytes: Int64 {
        items.filter { selectedIDs.contains($0.id) }.compactMap(\.size).reduce(0, +)
    }

    public init(
        initialURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        tabs: [PaneTabState]? = nil,
        activeTabIndex: Int = 0,
        showHiddenFiles: Bool = false,
        fileReader: LocalFileReader = LocalFileReader(),
        sizeCalculator: DirectorySizeCalculator = DirectorySizeCalculator(),
        volumeReader: VolumeInfoReader = VolumeInfoReader()
    ) {
        let resolvedTabs = (tabs?.isEmpty == false) ? (tabs ?? []) : [PaneTabState(currentURL: initialURL)]
        self.tabs = resolvedTabs
        self.activeTabIndex = min(max(0, activeTabIndex), resolvedTabs.count - 1)
        self.showHiddenFiles = showHiddenFiles
        self.fileReader = fileReader
        self.sizeCalculator = sizeCalculator
        self.volumeReader = volumeReader
    }

    func attachCallbacks(
        onSessionChanged: @escaping () -> Void,
        onDirectoryChanged: @escaping (URL) -> Void
    ) {
        self.onSessionChanged = onSessionChanged
        self.onDirectoryChanged = onDirectoryChanged
    }

    /// Перечитывает текущую директорию (или фильтрует существующие файлы вкладки поиска) и обновляет наблюдатель ФС.
    public func reload(preservingSelection: Bool = false) {
        reloadVFSOrLocal(preservingSelection: preservingSelection, pendingCursorID: pendingNavigationCursorID)
    }

    func reloadVFSOrLocal(preservingSelection: Bool = false, pendingCursorID: FileItem.ID? = nil) {
        if let pendingCursorID { pendingNavigationCursorID = pendingCursorID }
        if let searchID = activeTab.searchResultsID {
            reloadSearchResults(searchID: searchID, preservingSelection: preservingSelection)
            return
        }
        if case .archive = currentLocation {
            reloadVFS(location: currentLocation, preservingSelection: preservingSelection, pendingCursorID: pendingCursorID); return
        }
        if case .remote = currentLocation {
            reloadVFS(location: currentLocation, preservingSelection: preservingSelection, pendingCursorID: pendingCursorID); return
        }
        let targetURL = currentURL
        let includeHidden = showHiddenFiles
        let hideDSStore = hideDSStoreFiles
        let descriptor = sortDescriptor
        let reader = directoryReader

        if watchedURL != targetURL.standardizedFileURL {
            stopWatcher()
        }

        loadTask?.cancel()
        loadingPath = targetURL.path
        isLoading = true
        statusMessage = ""
        loadTask = Task { [weak self] in
            do {
                let loaded = try await reader(targetURL, includeHidden)
                guard !Task.isCancelled, let self else { return }
                let filtered = Self.excludingDSStore(loaded, hideDSStore: hideDSStore)
                let withLocalCache = self.applyCachedDirectorySizes(to: filtered, location: .local(targetURL))
                let hydrated = self.autoCalculateFolderSizes ? await self.applyTreeCacheSizes(to: withLocalCache) : withLocalCache
                guard !Task.isCancelled else { return }
                let sorted = descriptor.sort(hydrated)
                self.items = sorted
                if preservingSelection { self.selectedIDs.formIntersection(Set(sorted.map(\.id))) } else { self.selectedIDs.removeAll() }
                let effectivePending = pendingCursorID ?? self.pendingNavigationCursorID
                self.pendingNavigationCursorID = nil
                if let effectivePending, sorted.contains(where: { $0.id == effectivePending }) {
                    self.cursorID = effectivePending
                } else if self.cursorID == nil || !sorted.contains(where: { $0.id == self.cursorID }) {
                    self.cursorID = sorted.first?.id
                }
                self.isLoading = false; self.loadingPath = ""; self.statusMessage = ""
                self.restartWatcherIfNeeded(for: targetURL)
                self.refreshDiskSpace(for: targetURL)
                if self.autoCalculateFolderSizes { self.startAutoFolderSizeScanning(for: targetURL) }
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                self.isLoading = false
                self.loadingPath = ""
                self.statusMessage = error.localizedDescription
            }
        }
    }

    /// Переходит в указанную папку с соблюдением блокировки `Locked Tabs`.
    @discardableResult
    public func navigate(to url: URL, pendingCursorID: FileItem.ID? = nil) -> Bool {
        guard tabs.indices.contains(activeTabIndex) else { return false }
        let target = url.standardizedFileURL
        let previousSearchID = tabs[activeTabIndex].searchResultsID
        guard tabs[activeTabIndex].navigate(to: target) else {
            statusMessage = L10n.f("pane.tab_locked_status", "Вкладка закреплена: %@", tabs[activeTabIndex].rootLockURL?.path ?? "")
            return false
        }
        if let previousSearchID { searchResultsByTabID.removeValue(forKey: previousSearchID) }
        selectedIDs.removeAll()
        cursorID = nil
        pendingNavigationCursorID = pendingCursorID
        cancelAllSizeCalculations()
        reloadVFSOrLocal(pendingCursorID: pendingCursorID)
        onSessionChanged?()
        onDirectoryChanged?(target)
        return true
    }

    public func goUp() {
        if !navigateUpVFS() { navigateUpLocal() }
    }

    public func goBack() {
        guard tabs.indices.contains(activeTabIndex), tabs[activeTabIndex].goBack() else { return }
        if let searchID = tabs[activeTabIndex].searchResultsID { searchResultsByTabID.removeValue(forKey: searchID) }
        pendingNavigationCursorID = nil
        cancelAllSizeCalculations()
        reload()
        onSessionChanged?()
        onDirectoryChanged?(currentURL)
    }

    public func goForward() {
        guard tabs.indices.contains(activeTabIndex), tabs[activeTabIndex].goForward() else { return }
        if let searchID = tabs[activeTabIndex].searchResultsID { searchResultsByTabID.removeValue(forKey: searchID) }
        pendingNavigationCursorID = nil
        cancelAllSizeCalculations()
        reload()
        onSessionChanged?()
        onDirectoryChanged?(currentURL)
    }

    /// Устанавливает список элементов напрямую для модульных тестов.
    public func replaceItemsForTesting(_ newItems: [FileItem]) {
        items = sortDescriptor.sort(newItems)
        cursorID = items.first?.id
        selectedIDs.removeAll()
    }

    private func refreshDiskSpace(for url: URL) {
        refreshDiskSpaceForVFS(url: url)
    }

    func refreshDiskSpaceForVFS(url: URL) {
        diskSpaceTask?.cancel()
        let reader = volumeReader
        diskSpaceTask = Task { [weak self] in
            guard let space = try? await reader.diskSpaceAsync(at: url),
                  !Task.isCancelled,
                  let self else { return }
            self.diskSpace = space
        }
    }

    /// Немедленно отменяет зависшую или длительную загрузку каталога в текущей вкладке.
    public func cancelCurrentLoad() {
        loadTask?.cancel()
        loadTask = nil
        diskSpaceTask?.cancel()
        stopWatcher()
        isLoading = false
        loadingPath = ""
        statusMessage = L10n.t("pane.load_cancelled", "Загрузка отменена")
    }

    /// Отменяет загрузку и переводит панель в домашнюю директорию.
    public func navigateToHome() {
        cancelCurrentLoad()
        let home = FileManager.default.homeDirectoryForCurrentUser
        if !navigate(to: home) {
            addTab(url: home)
        }
    }

    func clearDiskSpaceForRemote() { diskSpaceTask?.cancel(); diskSpace = (0, 0) }
    func stopWatcher() { directoryWatcher?.stop(); directoryWatcher = nil; watchedURL = nil }
    func cancelLoadTask() { loadTask?.cancel() }
    func setLoadTask(_ task: Task<Void, Never>) { loadTask = task }

    func setWatcherDebounceInterval(_ interval: TimeInterval) {
        watcherDebounceInterval = interval
        directoryWatcher?.setDebounceInterval(interval)
    }

    private var watcherDebounceInterval: TimeInterval = 0.12

    private func restartWatcherIfNeeded(for url: URL) {
        let normalized = url.standardizedFileURL
        guard watchedURL != normalized else { return }
        directoryWatcher?.stop()
        watchedURL = normalized
        let watcher = DirectoryWatcher(directoryURL: normalized, debounceInterval: watcherDebounceInterval) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.autoCalculateFolderSizes { await self.folderSizeCache.invalidate(url: normalized) }
                self.reload(preservingSelection: true)
            }
        }
        watcher.startAsync(); directoryWatcher = watcher
    }
}
