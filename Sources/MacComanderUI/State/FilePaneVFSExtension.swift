import CoreArchives
import CoreModels
import CoreNetwork
import Foundation

/// Расширение `FilePaneViewModel` для навигации по виртуальным ФС (`.archive` и `.remote`).
extension FilePaneViewModel {
    /// Текущее VFS-расположение активной вкладки (`.local`, `.archive` или `.remote`).
    public var currentLocation: VFSLocation {
        activeTab.currentLocation
    }

    /// Истина, если активная вкладка подключена к удалённому серверу по VFS.
    public var isRemoteLocation: Bool {
        if case .remote = currentLocation { return true }
        return false
    }

    /// Короткая подпись пути для заголовка вкладки или адресной строки.
    public var currentDisplayPath: String {
        switch currentLocation {
        case .local(let url):
            return url.path
        case .archive(let archiveURL, let innerPath):
            let name = archiveURL.lastPathComponent
            return innerPath.isEmpty ? name : "\(name):/\(innerPath)"
        case .remote(_, let path):
            return path
        case .searchResults(_, let title):
            return title
        }
    }

    /// Подключает пользовательский провайдер сети (например, с `MockRemoteTransport` в тестах).
    public func setNetworkProvider(_ provider: NetworkVFSProvider) {
        self.networkProvider = provider
    }

    /// Открывает указанное VFS-расположение в активной вкладке.
    public func openVFSLocation(_ location: VFSLocation, pendingCursorID: FileItem.ID? = nil) {
        guard tabs.indices.contains(activeTabIndex) else { return }
        if case .local(let url) = location {
            let previousSearchID = tabs[activeTabIndex].searchResultsID
            guard tabs[activeTabIndex].navigate(to: url) else {
                statusMessage = "Вкладка закреплена: \(tabs[activeTabIndex].rootLockURL?.path ?? "")"
                return
            }
            if let previousSearchID {
                searchResultsByTabID.removeValue(forKey: previousSearchID)
            }
            selectedIDs.removeAll()
            cursorID = pendingCursorID
            cancelAllSizeCalculations()
            reloadVFSOrLocal(pendingCursorID: pendingCursorID)
            onSessionChanged?()
            onDirectoryChanged?(url)
            return
        }

        let previousSearchID = tabs[activeTabIndex].searchResultsID
        if let previousSearchID {
            searchResultsByTabID.removeValue(forKey: previousSearchID)
        }
        tabs[activeTabIndex].searchResultsID = nil
        tabs[activeTabIndex].virtualLocation = location
        tabs[activeTabIndex].title = Self.displayTitle(for: location)
        selectedIDs.removeAll()
        cursorID = nil
        cancelAllSizeCalculations()
        reloadVFS(location: location, preservingSelection: false, pendingCursorID: pendingCursorID)
    }

    /// Пытается открыть поддерживаемый архив по `Enter`.
    func tryOpenArchive(item: FileItem) -> Bool {
        guard !item.isDirectory, !item.isParentEntry, case .local(let url) = item.location else {
            return false
        }
        guard ArchiveFormat.detect(url: url) != nil else { return false }
        openVFSLocation(.archive(archiveURL: url.standardizedFileURL, innerPath: ""))
        return true
    }

    /// Обрабатывает переход на уровень вверх (`..` / `Backspace`) для `.archive` и `.remote`.
    func navigateUpVFS() -> Bool {
        switch currentLocation {
        case .archive(let archiveURL, let innerPath):
            let trimmed = innerPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmed.isEmpty {
                let parentDir = archiveURL.deletingLastPathComponent().standardizedFileURL
                let archiveItemID = "\(VFSLocation.local(archiveURL.standardizedFileURL).displayPath)#\(archiveURL.lastPathComponent)"
                openVFSLocation(.local(parentDir), pendingCursorID: archiveItemID)
            } else {
                let parentInner = trimmed.split(separator: "/").dropLast().joined(separator: "/")
                openVFSLocation(.archive(archiveURL: archiveURL, innerPath: parentInner))
            }
            return true
        case .remote(let profileID, let path):
            let normalized = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
            guard normalized != "/" else { return true }
            let parentPath = URL(fileURLWithPath: normalized).deletingLastPathComponent().path
            openVFSLocation(.remote(profileID: profileID, path: parentPath.isEmpty ? "/" : parentPath))
            return true
        case .local, .searchResults:
            return false
        }
    }

    /// Перечитывает содержимое `.archive` или `.remote` без запуска локального `DirectoryWatcher`.
    func reloadVFS(location: VFSLocation, preservingSelection: Bool, pendingCursorID: FileItem.ID? = nil) {
        stopWatcher()
        if case .archive(let archiveURL, _) = location {
            refreshDiskSpaceForVFS(url: archiveURL.deletingLastPathComponent())
        } else {
            clearDiskSpaceForRemote()
        }

        let includeHidden = showHiddenFiles
        let hideDSStore = hideDSStoreFiles
        let descriptor = sortDescriptor
        let archiver = archiveProvider
        let netProvider = networkProvider

        cancelLoadTask()
        isLoading = true
        setLoadTask(Task { [weak self] in
            do {
                let loaded: [FileItem]
                switch location {
                case .archive:
                    loaded = try await archiver.listDirectory(at: location, includeHidden: includeHidden)
                case .remote:
                    guard let netProvider else {
                        throw VFSError.connectionFailed("Сетевой провайдер не инициализирован")
                    }
                    loaded = try await netProvider.listDirectory(at: location, includeHidden: includeHidden)
                case .local, .searchResults:
                    return
                }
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
        })
    }

    public func openItem(_ item: FileItem) {
        if item.isParentEntry { goUp(); return }
        if item.isDirectory {
            switch item.location {
            case .local(let url):
                if isPackageChecker(url) {
                    openLocalURLWithDefaultApp(url, displayName: item.name)
                } else {
                    _ = navigate(to: url)
                }
            case .archive, .remote:
                openVFSLocation(item.location)
            case .searchResults:
                break
            }
            return
        }
        if tryOpenArchive(item: item) { return }
        if case .local(let url) = item.location {
            openLocalURLWithDefaultApp(url, displayName: item.name)
        }
    }

    private func openLocalURLWithDefaultApp(_ url: URL, displayName: String) {
        if externalURLOpener(url) {
            statusMessage = ""
        } else {
            statusMessage = "Не удалось открыть «\(displayName)»: не найдено приложение по умолчанию"
        }
    }

    static func displayTitle(for location: VFSLocation) -> String {
        switch location {
        case .local(let url):
            return PaneTabState.displayTitle(for: url)
        case .archive(let archiveURL, let innerPath):
            let name = archiveURL.lastPathComponent
            return innerPath.isEmpty ? name : "\(name):/\(innerPath)"
        case .remote(_, let path):
            let name = URL(fileURLWithPath: path).lastPathComponent
            return name.isEmpty ? "/" : name
        case .searchResults(_, let title):
            return title
        }
    }
}
