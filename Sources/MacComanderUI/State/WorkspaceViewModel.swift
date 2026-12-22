import AppKit
import CoreFileSystem
import CoreModels
import Foundation

/// Главная ViewModel рабочего пространства MacComander.
@MainActor
public final class WorkspaceViewModel: ObservableObject {
    public let leftPane: FilePaneViewModel
    public let rightPane: FilePaneViewModel
    @Published public var activePanel: PanelSide
    @Published public private(set) var panelFocusToken: UInt64 = 1
    @Published public var showTerminal: Bool = false
    @Published public var isSearchPresented: Bool = false
    @Published public var autoCalculateFolderSizes: Bool = false
    @Published public internal(set) var volumes: [VolumeEntry] = []
    @Published public var lastNotification: String = L10n.t("status_bar.ready", "Готово к работе")
    @Published public private(set) var notificationToken: UInt64 = 0
    @Published public var terminalSyncURL: URL?

    private let volumeReader: VolumeInfoReader
    private let defaults: UserDefaults
    private let sessionKey: String
    private var volumesTask: Task<Void, Never>?
    private nonisolated(unsafe) var mountObservers: [NSObjectProtocol] = []

    public var activePane: FilePaneViewModel {
        activePanel == .left ? leftPane : rightPane
    }

    public var inactivePane: FilePaneViewModel {
        activePanel == .left ? rightPane : leftPane
    }

    public init(
        defaults: UserDefaults = .standard,
        sessionKey: String = WorkspaceSessionSnapshot.defaultStorageKey,
        volumeReader: VolumeInfoReader = VolumeInfoReader(),
        loadInitialData: Bool = true,
        restoreTabsOnLaunch: Bool = true
    ) {
        self.defaults = defaults
        self.sessionKey = sessionKey
        self.volumeReader = volumeReader

        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let snapshot = restoreTabsOnLaunch ? WorkspaceSessionSnapshot.load(from: defaults, key: sessionKey) : nil

        self.leftPane = FilePaneViewModel(
            initialURL: homeURL,
            tabs: snapshot?.leftTabs,
            activeTabIndex: snapshot?.leftActiveIndex ?? 0,
            showHiddenFiles: snapshot?.showHiddenFiles ?? false,
            volumeReader: volumeReader
        )
        self.rightPane = FilePaneViewModel(
            initialURL: URL(fileURLWithPath: "/Applications"),
            tabs: snapshot?.rightTabs,
            activeTabIndex: snapshot?.rightActiveIndex ?? 0,
            showHiddenFiles: snapshot?.showHiddenFiles ?? false,
            volumeReader: volumeReader
        )
        self.activePanel = snapshot?.activePanel ?? .left

        self.leftPane.attachCallbacks(
            onSessionChanged: { [weak self] in self?.persistSession() },
            onDirectoryChanged: { [weak self] url in
                guard let self, self.activePanel == .left else { return }
                self.terminalSyncURL = url
            }
        )
        self.rightPane.attachCallbacks(
            onSessionChanged: { [weak self] in self?.persistSession() },
            onDirectoryChanged: { [weak self] url in
                guard let self, self.activePanel == .right else { return }
                self.terminalSyncURL = url
            }
        )

        if loadInitialData {
            volumes = volumeReader.baseLocalVolumes()
            refreshVolumes()
            leftPane.reload()
            rightPane.reload()
            terminalSyncURL = activePane.currentURL
            let center = NSWorkspace.shared.notificationCenter
            mountObservers = [
                center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.refreshVolumes() }
                },
                center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.refreshVolumes() }
                }
            ]
        }
    }

    deinit {
        volumesTask?.cancel()
        let center = NSWorkspace.shared.notificationCenter
        for observer in mountObservers {
            center.removeObserver(observer)
        }
    }

    public func refreshVolumes() {
        if volumes.isEmpty {
            volumes = volumeReader.baseLocalVolumes()
        }
        volumesTask?.cancel()
        let reader = volumeReader
        volumesTask = Task { [weak self] in
            guard let loaded = try? await reader.availableVolumesAsync(),
                  !Task.isCancelled,
                  let self else { return }
            self.volumes = loaded
        }
    }

    /// Отключает сетевой или внешний том и возвращает все открытые на нём вкладки (включая закреплённые) в домашнюю папку.
    public func unmountVolume(_ volume: VolumeEntry) {
        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        for pane in [leftPane, rightPane] {
            pane.evacuateVolume(rootURL: volume.url, fallbackURL: homeURL)
        }
        let targetURL = volume.url
        let name = volume.name
        Task { [weak self] in
            do {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    DispatchQueue.global(qos: .userInitiated).async {
                        do {
                            try NSWorkspace.shared.unmountAndEjectDevice(at: targetURL)
                            cont.resume()
                        } catch {
                            cont.resume(throwing: error)
                        }
                    }
                }
                await MainActor.run {
                    self?.refreshVolumes()
                    self?.lastNotification = L10n.f("drive.unmounted", "Диск «%@» отключён", name)
                }
            } catch {
                await MainActor.run {
                    self?.lastNotification = L10n.f("drive.unmount_failed", "Не удалось отключить «%@»: %@", name, error.localizedDescription)
                }
            }
        }
    }

    public func switchActivePanel() {
        activePanel = activePanel.toggled()
        if activePane.cursorID == nil {
            activePane.cursorID = activePane.visibleItems.first?.id
        }
        terminalSyncURL = activePane.currentURL
        panelFocusToken &+= 1
        persistSession()
    }

    public func activatePanel(_ side: PanelSide) {
        requestTableFocus(for: side)
    }

    public func requestTableFocus(for side: PanelSide) {
        let changed = activePanel != side
        if changed {
            activePanel = side
            terminalSyncURL = activePane.currentURL
        }
        if activePane.cursorID == nil {
            activePane.cursorID = activePane.visibleItems.first?.id
        }
        panelFocusToken &+= 1
        if changed {
            persistSession()
        }
    }

    public func syncActivePanelFromFirstResponder(_ side: PanelSide) {
        guard activePanel != side else { return }
        activePanel = side
        terminalSyncURL = activePane.currentURL
        persistSession()
    }

    /// Уравнивает пути обеих панелей (`Cmd+E`).
    public func equalizePanels() {
        let target = activePane.currentURL
        _ = inactivePane.navigate(to: target)
        lastNotification = L10n.f("workspace.panels_synced", "Панели синхронизированы: %@", target.path)
    }

    /// Открывает папку под курсором в противоположной панели (`Cmd+Left`/`Cmd+Right`).
    public func openCursorInOppositePanel(targetSide: PanelSide) {
        let sourcePane = targetSide == .right ? leftPane : rightPane
        let destinationPane = targetSide == .right ? rightPane : leftPane
        guard let cursorID = sourcePane.cursorID,
              let item = sourcePane.items.first(where: { $0.id == cursorID }),
              item.isDirectory,
              case .local(let url) = item.location else {
            return
        }
        _ = destinationPane.navigate(to: url)
    }

    /// Переключает отображение скрытых файлов в обеих панелях (`Cmd+.`).
    public func toggleHiddenFiles() {
        let newValue = !activePane.showHiddenFiles
        leftPane.showHiddenFiles = newValue
        rightPane.showHiddenFiles = newValue
        objectWillChange.send()
        leftPane.reload(preservingSelection: true)
        rightPane.reload(preservingSelection: true)
        persistSession()
    }

    /// Переключает автоматический подсчёт размеров папок в обеих панелях.
    public func toggleAutoFolderSizes() {
        let newValue = !autoCalculateFolderSizes
        autoCalculateFolderSizes = newValue
        leftPane.autoCalculateFolderSizes = newValue
        rightPane.autoCalculateFolderSizes = newValue
        if newValue {
            activePane.startAutoFolderSizeScanning(for: activePane.currentURL)
            if inactivePane.currentURL != activePane.currentURL {
                inactivePane.startAutoFolderSizeScanning(for: inactivePane.currentURL)
            }
        } else {
            leftPane.cancelAllSizeCalculations()
            rightPane.cancelAllSizeCalculations()
        }
    }

    /// Обновляет политику скрытия `.DS_Store` и при необходимости перечитывает открытые панели.
    public func setHideDSStoreFiles(_ hide: Bool) {
        let changed = leftPane.hideDSStoreFiles != hide || rightPane.hideDSStoreFiles != hide
        leftPane.hideDSStoreFiles = hide
        rightPane.hideDSStoreFiles = hide
        guard changed else { return }
        if leftPane.showHiddenFiles { leftPane.reload(preservingSelection: true) }
        if rightPane.showHiddenFiles { rightPane.reload(preservingSelection: true) }
    }

    public func toggleTerminal() {
        showTerminal.toggle()
        if showTerminal {
            terminalSyncURL = activePane.currentURL
        } else {
            panelFocusToken &+= 1
        }
    }

    public func openSearch() {
        isSearchPresented = true
    }

    public func navigateActivePane(to url: URL) {
        _ = activePane.navigate(to: url)
    }

    /// Открывает указанный том в заданной панели и переносит на неё фокус клавиатуры.
    public func openDrive(_ url: URL, in side: PanelSide) {
        let targetPane = side == .left ? leftPane : rightPane
        _ = targetPane.navigate(to: url)
        requestTableFocus(for: side)
    }

    /// Публикует уведомление в интерфейс и обновляет токен для показа баннера.
    public func postNotification(_ message: String) {
        lastNotification = message
        notificationToken &+= 1
    }

    public func persistSession() {
        let filteredLeft = Self.persistentTabs(from: leftPane)
        let filteredRight = Self.persistentTabs(from: rightPane)
        let snapshot = WorkspaceSessionSnapshot(
            leftTabs: filteredLeft.tabs,
            leftActiveIndex: filteredLeft.activeIndex,
            rightTabs: filteredRight.tabs,
            rightActiveIndex: filteredRight.activeIndex,
            activePanel: activePanel,
            showHiddenFiles: leftPane.showHiddenFiles
        )
        snapshot.save(to: defaults, key: sessionKey)
    }

    private static func persistentTabs(from pane: FilePaneViewModel) -> (tabs: [PaneTabState], activeIndex: Int) {
        let nonSearch = pane.tabs.filter { !$0.isSearchResults }
        guard !nonSearch.isEmpty else {
            return ([PaneTabState(currentURL: pane.currentURL)], 0)
        }
        let activeID = pane.activeTab.id
        let newIndex = nonSearch.firstIndex(where: { $0.id == activeID }) ?? 0
        return (nonSearch, newIndex)
    }
}
