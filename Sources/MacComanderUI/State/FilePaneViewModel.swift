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
    @Published public internal(set) var isLoading = false
    @Published public var statusMessage: String = ""
    @Published public var quickFilterText: String = ""
    @Published public var isQuickFilterVisible: Bool = false
    @Published public private(set) var diskSpace: (availableBytes: Int64, totalBytes: Int64) = (0, 0)
    var searchResultsByTabID: [UUID: [FileItem]] = [:]
    var shiftSelectionAnchorID: FileItem.ID?
    var shiftSelectionBaseIDs: Set<FileItem.ID> = []

    private let fileReader: LocalFileReader
    private let sizeCalculator: DirectorySizeCalculator
    private let volumeReader: VolumeInfoReader
    let archiveProvider: ArchiveVFSProvider = ArchiveVFSProvider()
    var networkProvider: NetworkVFSProvider?
    private var directoryWatcher: DirectoryWatcher?
    private var watchedURL: URL?
    private var loadTask: Task<Void, Never>?
    private var sizeTask: Task<Void, Never>?
    private var diskSpaceTask: Task<Void, Never>?
    var onSessionChanged: (() -> Void)?
    var onDirectoryChanged: ((URL) -> Void)?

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
        reloadVFSOrLocal(preservingSelection: preservingSelection, pendingCursorID: nil)
    }

    func reloadVFSOrLocal(preservingSelection: Bool = false, pendingCursorID: FileItem.ID? = nil) {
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
        let reader = fileReader

        refreshDiskSpace(for: targetURL)
        restartWatcherIfNeeded(for: targetURL)

        loadTask?.cancel()
        isLoading = true
        loadTask = Task { [weak self] in
            do {
                let loaded = try await reader.readDirectory(at: targetURL, includeHidden: includeHidden)
                guard !Task.isCancelled, let self else { return }
                let filtered = Self.excludingDSStore(loaded, hideDSStore: hideDSStore)
                let sorted = descriptor.sort(filtered)
                self.items = sorted
                if preservingSelection {
                    self.selectedIDs.formIntersection(Set(sorted.map(\.id)))
                } else {
                    self.selectedIDs.removeAll()
                }
                if let pendingCursorID, sorted.contains(where: { $0.id == pendingCursorID }) {
                    self.cursorID = pendingCursorID
                } else if self.cursorID == nil || !sorted.contains(where: { $0.id == self.cursorID }) {
                    self.cursorID = sorted.first?.id
                }
                self.isLoading = false
                self.statusMessage = ""
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                self.isLoading = false
                self.statusMessage = error.localizedDescription
            }
        }
    }

    /// Переходит в указанную папку с соблюдением блокировки `Locked Tabs`.
    @discardableResult
    public func navigate(to url: URL) -> Bool {
        guard tabs.indices.contains(activeTabIndex) else { return false }
        let target = url.standardizedFileURL
        let previousSearchID = tabs[activeTabIndex].searchResultsID
        guard tabs[activeTabIndex].navigate(to: target) else {
            statusMessage = "Вкладка закреплена: \(tabs[activeTabIndex].rootLockURL?.path ?? "")"
            return false
        }
        if let previousSearchID {
            searchResultsByTabID.removeValue(forKey: previousSearchID)
        }
        selectedIDs.removeAll()
        cursorID = nil
        reload()
        onSessionChanged?()
        onDirectoryChanged?(target)
        return true
    }

    public func goUp() {
        if navigateUpVFS() { return }
        let parent = currentURL.deletingLastPathComponent()
        guard parent.path != currentURL.path else { return }
        _ = navigate(to: parent)
    }

    public func goBack() {
        guard tabs.indices.contains(activeTabIndex) else { return }
        let previousSearchID = tabs[activeTabIndex].searchResultsID
        guard tabs[activeTabIndex].goBack() else { return }
        if let previousSearchID {
            searchResultsByTabID.removeValue(forKey: previousSearchID)
        }
        reload()
        onSessionChanged?()
        onDirectoryChanged?(currentURL)
    }

    public func goForward() {
        guard tabs.indices.contains(activeTabIndex) else { return }
        let previousSearchID = tabs[activeTabIndex].searchResultsID
        guard tabs[activeTabIndex].goForward() else { return }
        if let previousSearchID {
            searchResultsByTabID.removeValue(forKey: previousSearchID)
        }
        reload()
        onSessionChanged?()
        onDirectoryChanged?(currentURL)
    }

    public func openItem(_ item: FileItem) {
        if item.isParentEntry { goUp(); return }
        if item.isDirectory {
            if case .local(let url) = item.location { _ = navigate(to: url) }
            else if case .archive = item.location { openVFSLocation(item.location) }
            else if case .remote = item.location { openVFSLocation(item.location) }
            return
        }
        _ = tryOpenArchive(item: item)
    }

    /// Устанавливает список элементов напрямую для модульных тестов.
    public func replaceItemsForTesting(_ newItems: [FileItem]) {
        items = sortDescriptor.sort(newItems)
        cursorID = items.first?.id
        selectedIDs.removeAll()
    }

    public func calculateSizeForItem(_ item: FileItem) {
        guard item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else {
            return
        }
        let calculator = sizeCalculator
        Task { [weak self] in
            guard let bytes = try? await calculator.calculateSize(of: url), let self else { return }
            self.updateSize(bytes, forID: item.id)
        }
    }

    public func calculateSizesForAllDirectories() {
        let targets: [(FileItem.ID, URL)] = items.compactMap { item in
            guard item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else {
                return nil
            }
            return (item.id, url)
        }
        guard !targets.isEmpty else { return }
        let idByURL = Dictionary(targets.map { ($0.1.standardizedFileURL, $0.0) }, uniquingKeysWith: { first, _ in first })
        sizeTask?.cancel()
        let calculator = sizeCalculator
        sizeTask = Task { [weak self] in
            do {
                for try await (url, bytes) in calculator.calculateAllSizes(in: targets.map(\.1)) {
                    guard !Task.isCancelled, let self else { return }
                    if let id = idByURL[url.standardizedFileURL] {
                        self.updateSize(bytes, forID: id)
                    }
                }
            } catch {
                return
            }
        }
    }

    private func updateSize(_ bytes: Int64, forID id: FileItem.ID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let old = items[idx]
        items[idx] = FileItem(
            id: old.id, name: old.name, stem: old.stem, fileExtension: old.fileExtension,
            isDirectory: old.isDirectory, isSymlink: old.isSymlink, isHidden: old.isHidden,
            isParentEntry: old.isParentEntry, size: bytes, modificationDate: old.modificationDate,
            permissions: old.permissions, location: old.location, symlinkTarget: old.symlinkTarget
        )
    }

    private func refreshDiskSpace(for url: URL) {
        refreshDiskSpaceForVFS(url: url)
    }

    func refreshDiskSpaceForVFS(url: URL) {
        diskSpaceTask?.cancel()
        let reader = volumeReader
        diskSpaceTask = Task { [weak self] in
            let work = Task.detached(priority: .utility) { reader.diskSpace(at: url) }
            let space = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.diskSpace = space
        }
    }

    func clearDiskSpaceForRemote() { diskSpaceTask?.cancel(); diskSpace = (0, 0) }
    func stopWatcher() { directoryWatcher?.stop(); directoryWatcher = nil; watchedURL = nil }
    func cancelLoadTask() { loadTask?.cancel() }
    func setLoadTask(_ task: Task<Void, Never>) { loadTask = task }

    private func restartWatcherIfNeeded(for url: URL) {
        let normalized = url.standardizedFileURL
        guard watchedURL != normalized else { return }
        directoryWatcher?.stop()
        watchedURL = normalized
        let watcher = DirectoryWatcher(directoryURL: normalized) { [weak self] in
            Task { @MainActor [weak self] in
                self?.reload(preservingSelection: true)
            }
        }
        try? watcher.start()
        directoryWatcher = watcher
    }
}
