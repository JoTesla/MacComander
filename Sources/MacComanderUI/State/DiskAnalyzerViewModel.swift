import CoreFileSystem
import CoreModels
import CoreOperations
import Foundation

/// ViewModel отдельного окна анализатора дискового пространства (`Sunburst` + список папок).
@MainActor
public final class DiskAnalyzerViewModel: ObservableObject {
    public static let windowID = "disk-analyzer"

    @Published public private(set) var scanRootURL: URL = FileManager.default.homeDirectoryForCurrentUser
    @Published public private(set) var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    @Published public private(set) var rootNode: FolderSizeNode?
    @Published public private(set) var currentNode: FolderSizeNode?
    @Published public var hoveredNodeID: FolderSizeNode.ID?
    @Published public var selectedNodeID: FolderSizeNode.ID?
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var scannedFilesCount: Int = 0
    @Published public private(set) var scannedBytes: Int64 = 0
    @Published public var errorMessage: String?
    @Published public var pendingTrashNode: FolderSizeNode?

    private let cache: FolderSizeCache
    private var scanTask: Task<Void, Never>?

    public init(cache: FolderSizeCache = .shared) {
        self.cache = cache
    }

    public var breadcrumbs: [URL] {
        let rootStd = scanRootURL.standardizedFileURL
        let curStd = currentURL.standardizedFileURL
        let rootPath = rootStd.path
        let curPath = curStd.path
        if rootPath == curPath { return [rootStd] }
        guard curPath.hasPrefix(rootPath == "/" ? "/" : rootPath + "/") else {
            return [curStd]
        }
        var chain: [URL] = []
        var cursor = curStd
        while true {
            chain.append(cursor)
            if cursor.path == rootPath { break }
            let parent = cursor.deletingLastPathComponent()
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
        currentURL.standardizedFileURL.path != scanRootURL.standardizedFileURL.path
    }

    public func open(rootURL: URL) {
        let normalized = rootURL.standardizedFileURL
        scanRootURL = normalized
        currentURL = normalized
        selectedNodeID = nil
        hoveredNodeID = nil
        errorMessage = nil
        startScan(at: normalized, forceRefresh: false)
    }

    public func switchRoot(to url: URL) {
        let normalized = url.standardizedFileURL
        scanRootURL = normalized
        currentURL = normalized
        selectedNodeID = nil
        hoveredNodeID = nil
        errorMessage = nil
        startScan(at: normalized, forceRefresh: false)
    }

    public func refresh() {
        errorMessage = nil
        startScan(at: scanRootURL, forceRefresh: true)
    }

    public func drillDown(to node: FolderSizeNode) {
        guard node.isDirectory else {
            selectedNodeID = node.id
            return
        }
        let targetURL = node.url.standardizedFileURL
        currentURL = targetURL
        selectedNodeID = nil
        hoveredNodeID = nil
        if let existing = rootNode.flatMap({ Self.findNode(url: targetURL, in: $0) }),
           !existing.children.isEmpty || existing.itemCount == 0 {
            currentNode = existing
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if let cached = await self.cache.buildTree(at: targetURL, maxDepth: 4) {
                self.currentNode = cached
            } else {
                self.startScan(at: targetURL, forceRefresh: false)
            }
        }
    }

    public func navigateUp() {
        guard canNavigateUp else { return }
        let parent = currentURL.deletingLastPathComponent().standardizedFileURL
        navigateBreadcrumb(to: parent)
    }

    public func navigateBreadcrumb(to url: URL) {
        let target = url.standardizedFileURL
        currentURL = target
        selectedNodeID = nil
        hoveredNodeID = nil
        if target == scanRootURL.standardizedFileURL, let rootNode {
            currentNode = rootNode
            return
        }
        if let found = rootNode.flatMap({ Self.findNode(url: target, in: $0) }),
           !found.children.isEmpty || found.itemCount == 0 {
            currentNode = found
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if let cached = await self.cache.buildTree(at: target, maxDepth: 4) {
                self.currentNode = cached
            } else {
                self.startScan(at: target, forceRefresh: false)
            }
        }
    }

    public func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    public func trashNode(_ node: FolderSizeNode) {
        pendingTrashNode = nil
        let targetURL = node.url.standardizedFileURL
        let cacheRef = cache
        errorMessage = nil
        Task { [weak self] in
            do {
                try await BlockingIOExecutor.run(label: "com.maccomander.analyzer.trash", qos: .userInitiated) { _ in
                    try FileOperationsWorker().deleteItems([targetURL], moveToTrash: true)
                }
                await cacheRef.invalidate(url: targetURL)
                guard let self else { return }
                if self.selectedNodeID == node.id { self.selectedNodeID = nil }
                if self.hoveredNodeID == node.id { self.hoveredNodeID = nil }
                if self.currentURL.standardizedFileURL == targetURL {
                    self.currentURL = targetURL.deletingLastPathComponent().standardizedFileURL
                }
                self.startScan(at: self.scanRootURL, forceRefresh: true)
            } catch {
                guard let self else { return }
                self.errorMessage = L10n.f("analyzer.trash_error", "Не удалось удалить «%@» в Корзину: %@", node.name, error.localizedDescription)
            }
        }
    }

    private func startScan(at targetURL: URL, forceRefresh: Bool) {
        scanTask?.cancel()
        isScanning = true
        scannedFilesCount = 0
        scannedBytes = 0
        let cacheRef = cache
        let normalized = targetURL.standardizedFileURL
        scanTask = Task { [weak self] in
            do {
                for try await progress in await cacheRef.scanDirectoryTree(at: normalized, forceRefresh: forceRefresh) {
                    guard !Task.isCancelled, let self else { return }
                    self.scannedFilesCount = progress.scannedFiles
                    self.scannedBytes = progress.scannedBytes
                    if progress.isComplete, let snapshot = progress.rootSnapshot {
                        if normalized == self.scanRootURL.standardizedFileURL {
                            self.rootNode = snapshot
                            self.currentNode = Self.findNode(url: self.currentURL, in: snapshot) ?? snapshot
                        } else if normalized == self.currentURL.standardizedFileURL {
                            self.currentNode = snapshot
                        }
                        self.isScanning = false
                    }
                }
                if !Task.isCancelled {
                    self?.isScanning = false
                }
            } catch is CancellationError {
                self?.isScanning = false
            } catch {
                guard let self else { return }
                self.isScanning = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private static func findNode(url: URL, in root: FolderSizeNode) -> FolderSizeNode? {
        let target = url.standardizedFileURL.path
        if root.url.standardizedFileURL.path == target { return root }
        for child in root.children {
            if let found = findNode(url: url, in: child) { return found }
        }
        return nil
    }

    private static func findNode(id: FolderSizeNode.ID, in root: FolderSizeNode) -> FolderSizeNode? {
        if root.id == id { return root }
        for child in root.children {
            if let found = findNode(id: id, in: child) { return found }
        }
        return nil
    }
}
