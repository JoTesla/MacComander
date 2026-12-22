import CoreFileSystem
import CoreModels
import CoreOperations
import Foundation

/// ViewModel отдельного окна анализатора дискового пространства (`Sunburst` + список папок).
@MainActor
public final class DiskAnalyzerViewModel: ObservableObject {
    public static let windowID = "disk-analyzer"

    @Published public internal(set) var scanRootURL: URL = FileManager.default.homeDirectoryForCurrentUser
    @Published public internal(set) var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    @Published public internal(set) var rootNode: FolderSizeNode?
    @Published public internal(set) var currentNode: FolderSizeNode?
    @Published public var hoveredNodeID: FolderSizeNode.ID?
    @Published public var selectedNodeID: FolderSizeNode.ID?
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var scannedFilesCount: Int = 0
    @Published public private(set) var scannedBytes: Int64 = 0
    @Published public private(set) var scanningPaths: Set<String> = []
    @Published public var errorMessage: String?
    @Published public var pendingTrashNode: FolderSizeNode?
    @Published public var isSeparateWindowPresented: Bool = false
    @Published public private(set) var mountedExternalVolumes: [MountedExternalVolume] = []
    @Published public var includedExternalVolumePaths: Set<String> = []
    @Published public internal(set) var deletingNodeIDs: Set<FolderSizeNode.ID> = []
    @Published public internal(set) var volumeTotalBytes: Int64 = 0
    @Published public internal(set) var volumeAvailableBytes: Int64 = 0
    @Published public internal(set) var volumeName: String = ""

    internal let cache: FolderSizeCache
    internal var scanTask: Task<Void, Never>?
    internal var scanGeneration: UInt64 = 0
    internal var trashQueue: [FolderSizeNode] = []
    internal var isProcessingTrashQueue: Bool = false
    internal var needsBranchRescanAfterTrash: Bool = false
    internal var diskSpaceTask: Task<Void, Never>?
    internal var deleteHandler: @Sendable ([URL], Bool) throws -> Void = {
        try FileOperationsWorker().deleteItems($0, moveToTrash: $1)
    }

    public init(cache: FolderSizeCache = .shared) {
        self.cache = cache
    }

    public var isScanningSystemRoot: Bool {
        scanRootURL.standardizedFileURL.path == "/"
    }

    public var parentFolderName: String? {
        guard canNavigateUp else { return nil }
        let parent = currentURL.deletingLastPathComponent().standardizedFileURL
        if parent.path == "/" { return "Macintosh HD" }
        return parent.lastPathComponent.isEmpty ? parent.path : parent.lastPathComponent
    }

    public var breadcrumbs: [URL] {
        let curStd = currentURL.standardizedFileURL
        var chain: [URL] = []
        var cursor = curStd
        while true {
            chain.append(cursor)
            if cursor.path == "/" { break }
            let parent = cursor.deletingLastPathComponent().standardizedFileURL
            if parent.path == cursor.path { break }
            cursor = parent
        }
        return chain.reversed()
    }

    public var selectedNode: FolderSizeNode? {
        guard let selectedNodeID, let node = currentNode else { return nil }
        return Self.findNode(id: selectedNodeID, in: node) ?? rootNode.flatMap { Self.findNode(id: selectedNodeID, in: $0) }
    }

    public var canNavigateUp: Bool {
        currentURL.standardizedFileURL.path != "/"
    }

    public func open(rootURL: URL) { switchRoot(to: rootURL) }

    public func switchRoot(to url: URL) {
        let normalized = url.standardizedFileURL
        reloadMountedExternalVolumes()
        scanRootURL = normalized
        currentURL = normalized
        if rootNode?.url.standardizedFileURL != normalized {
            currentNode = nil
        }
        selectedNodeID = nil
        hoveredNodeID = nil
        errorMessage = nil
        refreshVolumeDiskSpace(for: normalized)
        startScan(at: normalized, forceRefresh: false)
    }

    public func reloadMountedExternalVolumes() {
        let volumes = FolderSizeTreeScanner.mountedExternalVolumes()
        mountedExternalVolumes = volumes
        let validPaths = Set(volumes.map(\.id))
        includedExternalVolumePaths = includedExternalVolumePaths.intersection(validPaths)
    }

    public func toggleExternalVolume(path: String) {
        if !includedExternalVolumePaths.insert(path).inserted {
            includedExternalVolumePaths.remove(path)
        }
        if isScanningSystemRoot {
            errorMessage = nil
            startScan(at: scanRootURL, forceRefresh: true)
        }
    }

    public func refresh() {
        errorMessage = nil
        reloadMountedExternalVolumes()
        let branch = currentURL.standardizedFileURL
        let root = scanRootURL.standardizedFileURL
        refreshVolumeDiskSpace(for: branch)
        if branch == root { startScan(at: root, forceRefresh: true); return }
        runScan(target: branch, isBranchRescan: true, branchRoot: root, forceRefresh: true)
    }

    public func handleChartSelection(_ node: FolderSizeNode) {
        if node.isDirectory { selectedNodeID = node.id; drillDown(to: node); return }
        let parentURL = node.url.deletingLastPathComponent().standardizedFileURL
        selectedNodeID = node.id
        guard parentURL != currentURL.standardizedFileURL else { return }
        currentURL = parentURL
        hoveredNodeID = nil
        if let found = rootNode.flatMap({ Self.findNode(url: parentURL, in: $0) }),
           !found.children.isEmpty || found.itemCount == 0 {
            currentNode = found; return
        }
        Task { [weak self] in
            if let cached = await self?.cache.buildTree(at: parentURL, maxDepth: 4) { self?.currentNode = cached }
        }
    }

    public func drillDown(to node: FolderSizeNode) {
        guard node.isDirectory else { selectedNodeID = node.id; return }
        navigateBreadcrumb(to: node.url)
    }

    public func navigateUp() {
        guard canNavigateUp else { return }
        navigateBreadcrumb(to: currentURL.deletingLastPathComponent())
    }

    public func navigateBreadcrumb(to url: URL) {
        let target = url.standardizedFileURL
        let rootPath = scanRootURL.standardizedFileURL.path
        let rootPrefix = rootPath == "/" ? "/" : rootPath + "/"
        let outsideCurrentRoot = target.path != rootPath && !target.path.hasPrefix(rootPrefix)

        currentURL = target
        selectedNodeID = nil
        hoveredNodeID = nil
        refreshVolumeDiskSpace(for: target)
        if outsideCurrentRoot {
            scanRootURL = target; currentNode = nil; rootNode = nil
            reloadMountedExternalVolumes()
            Task { [weak self] in
                guard let self else { return }
                if let cached = await self.cache.buildTree(at: target, maxDepth: 4) {
                    self.rootNode = cached; self.currentNode = cached
                } else {
                    self.startScan(at: target, forceRefresh: false)
                }
            }
            return
        }
        if target == scanRootURL.standardizedFileURL, let rootNode { currentNode = rootNode; return }
        if let found = rootNode.flatMap({ Self.findNode(url: target, in: $0) }), !found.children.isEmpty || found.itemCount == 0 {
            currentNode = found; return
        }
        Task { [weak self] in
            guard let self else { return }
            if let cached = await self.cache.buildTree(at: target, maxDepth: 4) { self.currentNode = cached }
            else { self.startScan(at: target, forceRefresh: false) }
        }
    }

    /// Перезапускает скан, если вкладка показана без данных, не в процессе сканирования и без ошибки.
    public func ensureLoadedIfIdle() {
        guard currentNode == nil, !isScanning, errorMessage == nil else { return }
        startScan(at: currentURL, forceRefresh: false)
    }

    public func cancelScan() {
        scanGeneration &+= 1; scanTask?.cancel(); scanTask = nil; isScanning = false; scanningPaths = []
    }

    internal func scanVolumeFilters() -> (excluded: Set<String>, included: Set<String>) {
        if isScanningSystemRoot {
            let allPaths = Set(mountedExternalVolumes.map(\.id))
            return (allPaths.subtracting(includedExternalVolumePaths), includedExternalVolumePaths)
        }
        return ([], [scanRootURL.standardizedFileURL.path])
    }

    internal func startScan(at targetURL: URL, forceRefresh: Bool) {
        runScan(target: targetURL.standardizedFileURL, isBranchRescan: false, branchRoot: nil, forceRefresh: forceRefresh)
    }

    internal func runScan(target: URL, isBranchRescan: Bool, branchRoot: URL?, forceRefresh: Bool) {
        scanTask?.cancel(); scanGeneration &+= 1
        let gen = scanGeneration; isScanning = true; scannedFilesCount = 0; scannedBytes = 0; scanningPaths = []
        let cacheRef = cache; let filters = scanVolumeFilters()
        scanTask = Task { [weak self] in
            do {
                let stream: AsyncThrowingStream<FolderScanProgress, Error>
                if isBranchRescan, let root = branchRoot {
                    stream = await cacheRef.rescanBranch(
                        at: target, under: root,
                        excludedPaths: filters.excluded, includedMountPaths: filters.included
                    )
                } else {
                    stream = await cacheRef.scanDirectoryTree(
                        at: target, forceRefresh: forceRefresh,
                        excludedPaths: filters.excluded, includedMountPaths: filters.included
                    )
                }
                for try await progress in stream {
                    guard !Task.isCancelled, let self, self.scanGeneration == gen else { return }
                    self.scannedFilesCount = progress.scannedFiles
                    self.scannedBytes = progress.scannedBytes
                    self.scanningPaths = progress.scanningPaths
                    if progress.isComplete {
                        self.scanningPaths = []
                        if let snapshot = progress.rootSnapshot {
                            await self.applyScanSnapshot(snapshot, target: target, branchRoot: branchRoot, cacheRef: cacheRef, generation: gen)
                        } else {
                            self.handleEmptyScanCompletion(target: target, branchRoot: branchRoot)
                        }
                    } else if let live = progress.rootSnapshot, branchRoot == nil {
                        self.applyLiveScanSnapshot(live, target: target)
                    }
                }
                if !Task.isCancelled, let self, self.scanGeneration == gen { self.isScanning = false; self.scanningPaths = [] }
            } catch is CancellationError {
                if let self, self.scanGeneration == gen { self.isScanning = false; self.scanningPaths = [] }
            } catch {
                guard let self, self.scanGeneration == gen else { return }
                self.isScanning = false; self.scanningPaths = []; self.errorMessage = error.localizedDescription
            }
        }
    }

    private func handleEmptyScanCompletion(target: URL, branchRoot: URL?) {
        if (try? FileManager.default.contentsOfDirectory(atPath: target.path)) != nil {
            let name = target.lastPathComponent.isEmpty ? target.path : target.lastPathComponent
            let emptyNode = FolderSizeNode(url: target, name: name, isDirectory: true, sizeBytes: 0, itemCount: 0, modificationDate: Date(), children: [])
            if branchRoot == nil && target == scanRootURL.standardizedFileURL { rootNode = emptyNode }
            currentNode = emptyNode
        } else {
            errorMessage = L10n.f("analyzer.err.unreadable", "Нет доступа к каталогу «%@»", target.path)
        }
    }

    internal func applyScanSnapshot(_ snapshot: FolderSizeNode, target: URL, branchRoot: URL?, cacheRef: FolderSizeCache, generation: UInt64) async {
        guard scanGeneration == generation else { return }
        if let root = branchRoot {
            currentNode = snapshot
            if let updatedRoot = await cacheRef.buildTree(at: root, maxDepth: 4) {
                guard scanGeneration == generation else { return }
                rootNode = updatedRoot
            }
            if let selectedID = selectedNodeID, Self.findNode(id: selectedID, in: snapshot) == nil {
                selectedNodeID = nil
            }
        } else if target == scanRootURL.standardizedFileURL {
            rootNode = snapshot
            currentNode = Self.findNode(url: currentURL, in: snapshot) ?? snapshot
        } else if target == currentURL.standardizedFileURL {
            currentNode = snapshot
        }
        isScanning = false
    }

    internal static func findNode(url: URL, in root: FolderSizeNode) -> FolderSizeNode? {
        let target = url.standardizedFileURL.path
        if root.url.standardizedFileURL.path == target { return root }
        for child in root.children {
            if let found = findNode(url: url, in: child) { return found }
        }
        return nil
    }

    internal static func findNode(id: FolderSizeNode.ID, in root: FolderSizeNode) -> FolderSizeNode? {
        if root.id == id { return root }
        for child in root.children {
            if let found = findNode(id: id, in: child) { return found }
        }
        return nil
    }
}
