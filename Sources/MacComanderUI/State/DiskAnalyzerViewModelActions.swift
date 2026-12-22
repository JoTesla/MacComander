import CoreFileSystem
import CoreModels
import CoreOperations
import Foundation

extension DiskAnalyzerViewModel {
    /// План переключения между встроенной вкладкой и отдельным окном анализатора диска.
    public struct DisplayModeTransition: Equatable, Sendable {
        public let dismissSeparateWindow: Bool
        public let openSeparateWindow: Bool
        public let openBottomTab: Bool
        public let closeBottomTab: Bool

        public init(
            dismissSeparateWindow: Bool,
            openSeparateWindow: Bool,
            openBottomTab: Bool,
            closeBottomTab: Bool
        ) {
            self.dismissSeparateWindow = dismissSeparateWindow
            self.openSeparateWindow = openSeparateWindow
            self.openBottomTab = openBottomTab
            self.closeBottomTab = closeBottomTab
        }
    }

    /// Определяет, является ли конкретный хост активным владельцем UI и диалогов анализатора.
    public static func isHostActive(
        isEmbedded: Bool,
        displayMode: DiskAnalyzerDisplayMode,
        isBottomPanelVisible: Bool,
        isAnalyzerTabSelected: Bool
    ) -> Bool {
        if isEmbedded {
            return displayMode == .bottomPanel && isBottomPanelVisible && isAnalyzerTabSelected
        }
        return displayMode == .separateWindow
    }

    /// Вычисляет взаимоисключающие действия при смене режима отображения анализатора.
    public static func transitionForDisplayModeChange(
        to newMode: DiskAnalyzerDisplayMode,
        isSeparateWindowPresented: Bool,
        isBottomTabOpen: Bool
    ) -> DisplayModeTransition {
        switch newMode {
        case .bottomPanel:
            return DisplayModeTransition(
                dismissSeparateWindow: true,
                openSeparateWindow: false,
                openBottomTab: isSeparateWindowPresented && !isBottomTabOpen,
                closeBottomTab: false
            )
        case .separateWindow:
            return DisplayModeTransition(
                dismissSeparateWindow: false,
                openSeparateWindow: isBottomTabOpen && !isSeparateWindowPresented,
                openBottomTab: false,
                closeBottomTab: isBottomTabOpen
            )
        }
    }

    internal func applyLiveScanSnapshot(_ snapshot: FolderSizeNode, target: URL) {
        if target == scanRootURL.standardizedFileURL {
            rootNode = snapshot
            currentNode = Self.findNode(url: currentURL, in: snapshot) ?? snapshot
        } else if target == currentURL.standardizedFileURL {
            currentNode = snapshot
        }
    }

    public static var userTrashURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".Trash", isDirectory: true)
            .standardizedFileURL
    }

    public var volumeUsedBytes: Int64 {
        max(0, volumeTotalBytes - volumeAvailableBytes)
    }

    public func isItemInTrash(_ node: FolderSizeNode) -> Bool {
        let path = node.url.standardizedFileURL.path
        let trashPrefix = Self.userTrashURL.path + "/"
        return path.hasPrefix(trashPrefix) || path.contains("/.Trashes/")
    }

    /// Открывает системную Корзину `~/.Trash` с принудительным пересчётом только её содержимого.
    public func openTrash() {
        let trashURL = Self.userTrashURL
        reloadMountedExternalVolumes()
        scanRootURL = trashURL
        currentURL = trashURL
        currentNode = nil
        selectedNodeID = nil
        hoveredNodeID = nil
        errorMessage = nil
        refreshVolumeDiskSpace(for: trashURL)
        startScan(at: trashURL, forceRefresh: true)
    }

    /// Асинхронно обновляет статистику занятого, свободного и общего объёма тома для `url`.
    public func refreshVolumeDiskSpace(for url: URL) {
        diskSpaceTask?.cancel()
        let target = url.standardizedFileURL
        diskSpaceTask = Task { [weak self] in
            let reader = VolumeInfoReader()
            guard let space = try? await reader.diskSpaceAsync(at: target) else { return }
            guard !Task.isCancelled, let self else { return }
            let volName = (try? target.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? ""
            self.volumeAvailableBytes = space.availableBytes
            self.volumeTotalBytes = space.totalBytes
            self.volumeName = volName
        }
    }

    /// Добавляет элемент в последовательную очередь удаления, сразу отменяя текущий скан без пересчёта всего диска.
    public func trashNode(_ node: FolderSizeNode) {
        pendingTrashNode = nil
        errorMessage = nil
        guard !deletingNodeIDs.contains(node.id) else { return }

        let interruptedActiveScan = isScanning
        cancelScan()
        needsBranchRescanAfterTrash = needsBranchRescanAfterTrash || interruptedActiveScan

        deletingNodeIDs.insert(node.id)
        trashQueue.append(node)

        if selectedNodeID == node.id { selectedNodeID = nil }
        if hoveredNodeID == node.id { hoveredNodeID = nil }
        let targetURL = node.url.standardizedFileURL
        if currentURL.standardizedFileURL == targetURL {
            currentURL = targetURL.deletingLastPathComponent().standardizedFileURL
        }

        if !isProcessingTrashQueue {
            processTrashQueue()
        }
    }

    private func processTrashQueue() {
        isProcessingTrashQueue = true
        let cacheRef = cache
        let handler = deleteHandler
        Task { [weak self] in
            guard let self else { return }
            while !self.trashQueue.isEmpty {
                let node = self.trashQueue.removeFirst()
                let targetURL = node.url.standardizedFileURL
                let rootURL = self.scanRootURL.standardizedFileURL
                let moveToTrash = !self.isItemInTrash(node)
                do {
                    try await BlockingIOExecutor.run(label: "com.maccomander.analyzer.trash", qos: .userInitiated) { _ in
                        try handler([targetURL], moveToTrash)
                    }
                    let updatedInCache = await cacheRef.removeDeletedEntry(at: targetURL, under: rootURL)
                    if updatedInCache {
                        let curURL = self.currentURL.standardizedFileURL
                        if let updatedCur = await cacheRef.buildTree(at: curURL, maxDepth: 4) {
                            self.currentNode = updatedCur
                        }
                        if let updatedRoot = await cacheRef.buildTree(at: rootURL, maxDepth: 4) {
                            self.rootNode = updatedRoot
                        }
                    } else {
                        self.needsBranchRescanAfterTrash = true
                    }
                } catch is CancellationError {
                    // Пользователь отменил системный запрос Touch ID / пароля — не показываем ошибку.
                } catch {
                    self.errorMessage = moveToTrash
                        ? L10n.f("analyzer.trash_error", "Не удалось удалить «%@» в Корзину: %@", node.name, error.localizedDescription)
                        : L10n.f("analyzer.delete_perm_error", "Не удалось удалить «%@» безвозвратно: %@", node.name, error.localizedDescription)
                }
                self.deletingNodeIDs.remove(node.id)
            }
            self.isProcessingTrashQueue = false
            let cur = self.currentURL.standardizedFileURL
            let root = self.scanRootURL.standardizedFileURL
            self.refreshVolumeDiskSpace(for: cur)
            if self.needsBranchRescanAfterTrash {
                self.needsBranchRescanAfterTrash = false
                let isBranch = cur != root
                self.runScan(
                    target: cur,
                    isBranchRescan: isBranch,
                    branchRoot: isBranch ? root : nil,
                    forceRefresh: true
                )
            }
        }
    }
}
