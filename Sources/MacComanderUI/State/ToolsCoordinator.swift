import AppKit
import CoreModels
import CoreOperations
import Foundation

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
    @Published public var isRemoteConnectionsPresented: Bool = false

    private let quickLook = QuickLookController.shared

    public init() {}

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

    /// Открывает сравнение файлов (2 выбранных в активной панели или по 1 файлу под курсором в обеих).
    public func openCompare(activePane: FilePaneViewModel, leftPane: FilePaneViewModel, rightPane: FilePaneViewModel) {
        let selectedInActive = activePane.visibleItems.filter {
            activePane.selectedIDs.contains($0.id) && !$0.isParentEntry && !$0.isDirectory
        }
        if selectedInActive.count == 2,
           case .local(let first) = selectedInActive[0].location,
           case .local(let second) = selectedInActive[1].location {
            comparePair = (first, second)
            isComparePresented = true
            return
        }
        guard let leftItem = leftPane.cursorID.flatMap({ id in leftPane.visibleItems.first(where: { $0.id == id && !$0.isDirectory && !$0.isParentEntry }) }),
              let rightItem = rightPane.cursorID.flatMap({ id in rightPane.visibleItems.first(where: { $0.id == id && !$0.isDirectory && !$0.isParentEntry }) }),
              case .local(let lURL) = leftItem.location,
              case .local(let rURL) = rightItem.location else {
            return
        }
        comparePair = (lURL, rURL)
        isComparePresented = true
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

    public func closeRemoteConnections() {
        isRemoteConnectionsPresented = false
    }

    /// Открывает локальный файл во внешнем редакторе (`F4 Правка`).
    @discardableResult
    public func openInExternalEditor(item: FileItem?) -> Bool {
        guard let item, !item.isParentEntry, !item.isDirectory, case .local(let url) = item.location else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}
