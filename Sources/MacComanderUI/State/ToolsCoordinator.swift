import AppKit
import CoreModels
import CoreNetwork
import CoreOperations
import Foundation

/// Итог сравнения двух каталогов.
public struct DirectoryCompareSummary: Equatable, Sendable {
    public let leftSelectedCount: Int
    public let rightSelectedCount: Int

    public var hasDifferences: Bool {
        leftSelectedCount > 0 || rightSelectedCount > 0
    }

    public var statusMessage: String {
        if !hasDifferences {
            return L10n.t("compare.dirs_identical", "Каталоги совпадают: различий не найдено")
        }
        return L10n.f("compare.dirs_summary", "Сравнение каталогов: выделено слева %d, справа %d", leftSelectedCount, rightSelectedCount)
    }
}

/// Координатор инструментов просмотра (`F3`, `Cmd+Q`, `Cmd+Y`) и переименования (`Cmd+M`).
@MainActor
public final class ToolsCoordinator: ObservableObject {
    @Published public var listerTargetURL: URL?
    @Published public var quickViewSide: PanelSide?
    @Published public var quickViewTargetItem: FileItem?
    @Published public var isListerPresented: Bool = false
    @Published public var isMultiRenamePresented: Bool = false
    @Published public var multiRenameItems: [FileItem] = []
    @Published public var lastRenameTransaction: MultiRenameTransaction?
    @Published public var isComparePresented: Bool = false
    @Published public var comparePair: (left: URL, right: URL)?
    @Published public var isSyncPresented: Bool = false
    @Published public var syncRoots: (left: URL, right: URL)?
    @Published public var isChecksumPresented: Bool = false
    @Published public var checksumPayload: (urls: [URL], baseDirectory: URL)?
    @Published public var isRemoteConnectionsPresented: Bool = false {
        didSet { if !isRemoteConnectionsPresented { refreshRemoteProfileNames() } }
    }
    @Published public private(set) var remoteProfileNames: [UUID: String] = [:]

    public let diskAnalyzer = DiskAnalyzerViewModel()
    public let bottomPanel = BottomPanelCoordinator()
    private let quickLook = QuickLookController.shared

    public init() {
        refreshRemoteProfileNames()
    }

    /// Обновляет кэш имён удалённых профилей в фоне (для отображения в заголовках вкладок).
    public func refreshRemoteProfileNames() {
        Task { [weak self] in
            let profiles = await Task.detached(priority: .utility) {
                (try? ConnectionProfilesStore().loadProfiles()) ?? []
            }.value
            guard !Task.isCancelled else { return }
            self?.remoteProfileNames = TabAndTerminalTitleFormatter.remoteProfileNames(from: profiles)
        }
    }

    /// Открывает окно Lister (`F3`) для обычного файла.
    public func openLister(for item: FileItem?) {
        guard let item, !item.isParentEntry, !item.isDirectory, case .local(let url) = item.location else {
            return
        }
        listerTargetURL = url
        isListerPresented = true
    }

    /// Открывает окно Lister напрямую по URL файла.
    public func openLister(url: URL) {
        listerTargetURL = url.standardizedFileURL
        isListerPresented = true
    }

    public func closeLister() {
        isListerPresented = false
        listerTargetURL = nil
    }

    /// Переключает режим Quick View (`Cmd+Q`) в противоположной панели.
    public func toggleQuickView(activeSide: PanelSide, targetItem: FileItem?) {
        let oppositeSide = activeSide.toggled()
        if quickViewSide == oppositeSide {
            closeQuickView()
            return
        }
        quickViewSide = oppositeSide
        quickViewTargetItem = targetItem
    }

    /// Обновляет содержимое Quick View при перемещении курсора в активной панели.
    public func updateQuickViewTarget(item: FileItem?, activeSide: PanelSide) {
        guard let qvSide = quickViewSide, qvSide != activeSide else { return }
        quickViewTargetItem = item
    }

    public func closeQuickView() {
        quickViewSide = nil
        quickViewTargetItem = nil
    }

    /// Открывает нативный `QLPreviewPanel` (`Cmd+Y` / `Shift+Space`).
    public func openQuickLook(urls: [URL]) {
        guard !urls.isEmpty else { return }
        quickLook.show(urls: urls)
    }

    /// Открывает диалог группового переименования (`Cmd+M`).
    public func openMultiRename(items: [FileItem]) {
        let valid = items.filter { !$0.isParentEntry }
        guard !valid.isEmpty || lastRenameTransaction != nil else { return }
        multiRenameItems = valid
        isMultiRenamePresented = true
    }

    /// Открывает сравнение файлов по содержимому, либо сравнивает каталоги с выделением отличий.
    @discardableResult
    public func openCompare(activePane: FilePaneViewModel, leftPane: FilePaneViewModel, rightPane: FilePaneViewModel) -> String? {
        if let pair = resolveCompareFilePair(activePane: activePane, leftPane: leftPane, rightPane: rightPane) {
            comparePair = pair
            isComparePresented = true
            return nil
        }
        return compareDirectories(leftPane: leftPane, rightPane: rightPane).statusMessage
    }

    /// Открывает только побайтовое/текстовое сравнение двух локальных файлов.
    @discardableResult
    public func openCompareFilesOnly(activePane: FilePaneViewModel, leftPane: FilePaneViewModel, rightPane: FilePaneViewModel) -> String? {
        guard let pair = resolveCompareFilePair(activePane: activePane, leftPane: leftPane, rightPane: rightPane) else {
            return L10n.t("compare.select_two_files", "Выберите 2 локальных файла или наведите курсор на файлы в обеих панелях")
        }
        comparePair = pair
        isComparePresented = true
        return nil
    }

    /// Сравнивает видимые элементы левой и правой панелей и выделяет различающиеся и отсутствующие записи.
    @discardableResult
    public func compareDirectories(leftPane: FilePaneViewModel, rightPane: FilePaneViewModel) -> DirectoryCompareSummary {
        let leftEntries = leftPane.visibleItems.filter { !$0.isParentEntry }
        let rightEntries = rightPane.visibleItems.filter { !$0.isParentEntry }
        let leftByKey = Dictionary(leftEntries.map { (Self.compareKey(for: $0), $0) }, uniquingKeysWith: { first, _ in first })
        let rightByKey = Dictionary(rightEntries.map { (Self.compareKey(for: $0), $0) }, uniquingKeysWith: { first, _ in first })

        let leftDiffIDs = Set(leftEntries.compactMap { item in
            Self.isItem(item, differentFrom: rightByKey[Self.compareKey(for: item)]) ? item.id : nil
        })
        let rightDiffIDs = Set(rightEntries.compactMap { item in
            Self.isItem(item, differentFrom: leftByKey[Self.compareKey(for: item)]) ? item.id : nil
        })

        leftPane.selectedIDs = leftDiffIDs
        rightPane.selectedIDs = rightDiffIDs
        return DirectoryCompareSummary(leftSelectedCount: leftDiffIDs.count, rightSelectedCount: rightDiffIDs.count)
    }

    private func resolveCompareFilePair(
        activePane: FilePaneViewModel,
        leftPane: FilePaneViewModel,
        rightPane: FilePaneViewModel
    ) -> (left: URL, right: URL)? {
        let selectedInActive = activePane.visibleItems.filter {
            activePane.selectedIDs.contains($0.id) && !$0.isParentEntry && !$0.isDirectory
        }
        if selectedInActive.count == 2,
           case .local(let first) = selectedInActive[0].location,
           case .local(let second) = selectedInActive[1].location {
            return (first, second)
        }
        guard let leftItem = leftPane.cursorID.flatMap({ id in leftPane.visibleItems.first(where: { $0.id == id && !$0.isDirectory && !$0.isParentEntry }) }),
              let rightItem = rightPane.cursorID.flatMap({ id in rightPane.visibleItems.first(where: { $0.id == id && !$0.isDirectory && !$0.isParentEntry }) }),
              case .local(let lURL) = leftItem.location,
              case .local(let rURL) = rightItem.location else {
            return nil
        }
        return (lURL, rURL)
    }

    private static func compareKey(for item: FileItem) -> String {
        item.name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func isItem(_ item: FileItem, differentFrom other: FileItem?) -> Bool {
        guard let other else { return true }
        if item.isDirectory != other.isDirectory { return true }
        guard !item.isDirectory else { return false }
        if item.size != other.size { return true }
        return item.modificationDate.timeIntervalSince(other.modificationDate) > 2.0
    }

    public func openSyncDirs(leftURL: URL, rightURL: URL) {
        syncRoots = (leftURL.standardizedFileURL, rightURL.standardizedFileURL)
        isSyncPresented = true
    }

    public func openChecksums(items: [FileItem], directory: URL) {
        let urls: [URL] = items.compactMap { item in
            guard !item.isParentEntry, !item.isDirectory, case .local(let url) = item.location else { return nil }
            return url
        }
        guard !urls.isEmpty else { return }
        checksumPayload = (urls, directory.standardizedFileURL)
        isChecksumPresented = true
    }

    public func openRemoteConnections() {
        isRemoteConnectionsPresented = true
    }

    public func openDiskAnalyzer(rootURL: URL) {
        diskAnalyzer.open(rootURL: rootURL)
    }

    public func closeRemoteConnections() {
        isRemoteConnectionsPresented = false
    }

    /// Открывает локальный файл во внешнем редакторе (`F4 Правка`), с fallback на TextEdit.
    @discardableResult
    public func openInExternalEditor(item: FileItem?) -> Bool {
        guard let item, !item.isParentEntry, !item.isDirectory, case .local(let url) = item.location else {
            return false
        }
        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil,
           NSWorkspace.shared.open(url) {
            return true
        }
        if let textEditURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open([url], withApplicationAt: textEditURL, configuration: NSWorkspace.OpenConfiguration())
            return true
        }
        return false
    }
}
