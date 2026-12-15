import AppKit
import CoreModels
import SwiftUI

/// Представление режимов «Список» (`.brief`) и «Папки» (`.icons`) на базе `NSCollectionView`.
public struct FileCollectionViewRepresentable: NSViewRepresentable {
    @ObservedObject var pane: FilePaneViewModel
    let viewMode: PaneViewMode
    let scale: InterfaceScale
    let iconsSize: Int
    let briefColumnWidth: Int
    let isActivePanel: Bool
    let focusToken: UInt64
    let theme: AppColorTheme
    let rightClickMode: RightClickMode; let navigationShortcuts: NavigationShortcuts; let goUpOnBackspace: Bool
    let onSwitchPanel: () -> Void
    let onActivatePanel: () -> Void
    let onSyncFirstResponder: () -> Void
    let onToggleHidden: () -> Void
    let onRequestMaskDialog: (Bool) -> Void
    let onCopy: () -> Void
    let onMove: () -> Void
    let onCreateDirectory: () -> Void
    let onDelete: (Bool) -> Void
    let onOpenLister: () -> Void
    let onEditFile: () -> Void
    let onOpenQuickLook: () -> Void
    let onCursorChanged: (FileItem?) -> Void

    public init(
        pane: FilePaneViewModel,
        viewMode: PaneViewMode,
        scale: InterfaceScale,
        iconsSize: Int,
        briefColumnWidth: Int,
        isActivePanel: Bool,
        focusToken: UInt64,
        theme: AppColorTheme,
        rightClickMode: RightClickMode = .contextMenu, navigationShortcuts: NavigationShortcuts = .defaults, goUpOnBackspace: Bool = false,
        onSwitchPanel: @escaping () -> Void,
        onActivatePanel: @escaping () -> Void,
        onSyncFirstResponder: @escaping () -> Void,
        onToggleHidden: @escaping () -> Void,
        onRequestMaskDialog: @escaping (Bool) -> Void,
        onCopy: @escaping () -> Void,
        onMove: @escaping () -> Void,
        onCreateDirectory: @escaping () -> Void,
        onDelete: @escaping (Bool) -> Void,
        onOpenLister: @escaping () -> Void,
        onEditFile: @escaping () -> Void = {},
        onOpenQuickLook: @escaping () -> Void,
        onCursorChanged: @escaping (FileItem?) -> Void
    ) {
        self.pane = pane; self.viewMode = viewMode; self.scale = scale
        self.iconsSize = iconsSize; self.briefColumnWidth = briefColumnWidth
        self.isActivePanel = isActivePanel; self.focusToken = focusToken
        self.theme = theme; self.rightClickMode = rightClickMode; self.navigationShortcuts = navigationShortcuts; self.goUpOnBackspace = goUpOnBackspace
        self.onSwitchPanel = onSwitchPanel; self.onActivatePanel = onActivatePanel
        self.onSyncFirstResponder = onSyncFirstResponder; self.onToggleHidden = onToggleHidden
        self.onRequestMaskDialog = onRequestMaskDialog
        self.onCopy = onCopy; self.onMove = onMove; self.onCreateDirectory = onCreateDirectory
        self.onDelete = onDelete; self.onOpenLister = onOpenLister; self.onEditFile = onEditFile
        self.onOpenQuickLook = onOpenQuickLook; self.onCursorChanged = onCursorChanged
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = viewMode == .icons
        scrollView.hasHorizontalScroller = viewMode == .brief
        scrollView.drawsBackground = false

        let layout = NSCollectionViewFlowLayout()
        applyLayout(layout)

        let cv = CommanderCollectionView()
        cv.collectionViewLayout = layout
        cv.backgroundColors = [.clear]
        cv.isSelectable = false
        cv.dataSource = context.coordinator
        cv.delegate = context.coordinator
        cv.register(FileGridCollectionItem.self, forItemWithIdentifier: FileGridCollectionItem.reuseID)
        bindHandlers(cv, coordinator: context.coordinator)

        scrollView.documentView = cv
        context.coordinator.collectionView = cv
        cv.syncPanelFocus(isActive: isActivePanel, focusToken: focusToken)
        return scrollView
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let cv = context.coordinator.collectionView else { return }
        cv.viewMode = viewMode
        cv.rightClickMode = rightClickMode; cv.navigationShortcuts = navigationShortcuts
        nsView.hasVerticalScroller = viewMode == .icons
        nsView.hasHorizontalScroller = viewMode == .brief
        let appearance = theme.preferredNSAppearance
        if nsView.appearance !== appearance { nsView.appearance = appearance }
        bindHandlers(cv, coordinator: context.coordinator)

        if let flow = cv.collectionViewLayout as? NSCollectionViewFlowLayout {
            applyLayout(flow)
        }
        let sig = Signature(
            viewMode: viewMode,
            scale: scale,
            iconsSize: iconsSize,
            briefColumnWidth: briefColumnWidth,
            theme: theme,
            isActivePanel: isActivePanel,
            quickFilter: pane.quickFilterText,
            itemIDs: pane.visibleItems.map(\.id),
            selectedIDs: pane.selectedIDs, calculatingSizeIDs: pane.calculatingSizeIDs,
            cursorID: pane.cursorID
        )
        if context.coordinator.lastSignature != sig {
            context.coordinator.lastSignature = sig
            cv.reloadData()
        }
        cv.syncPanelFocus(isActive: isActivePanel, focusToken: focusToken)
    }

    private func applyLayout(_ flow: NSCollectionViewFlowLayout) {
        if viewMode == .brief {
            flow.scrollDirection = .horizontal
            flow.itemSize = NSSize(width: CGFloat(briefColumnWidth), height: scale.rowHeight + 2)
            flow.minimumInteritemSpacing = 2
            flow.minimumLineSpacing = 8
            flow.sectionInset = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        } else {
            flow.scrollDirection = .vertical
            flow.itemSize = NSSize(width: CGFloat(iconsSize + 36), height: CGFloat(iconsSize + 44))
            flow.minimumInteritemSpacing = 8
            flow.minimumLineSpacing = 10
            flow.sectionInset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        }
    }

    private func bindHandlers(_ cv: CommanderCollectionView, coordinator: Coordinator) {
        cv.itemCountProvider = { [weak coordinator] in coordinator?.parent.pane.visibleItems.count ?? 0 }
        cv.currentCursorIndexProvider = { [weak coordinator] in
            guard let items = coordinator?.parent.pane.visibleItems,
                  let id = coordinator?.parent.pane.cursorID else { return nil }
            return items.firstIndex(where: { $0.id == id })
        }
        cv.onMoveCursorIndex = { [weak coordinator] idx in
            guard let coordinator else { return }
            let p = coordinator.parent.pane
            guard p.visibleItems.indices.contains(idx) else { return }
            let item = p.visibleItems[idx]
            p.cursorID = item.id
            coordinator.parent.onCursorChanged(item)
        }
        cv.onShiftMoveCursorIndex = { [weak coordinator] idx in
            guard let coordinator else { return }
            let p = coordinator.parent.pane
            p.extendShiftSelection(to: idx)
            if p.visibleItems.indices.contains(idx) {
                coordinator.parent.onCursorChanged(p.visibleItems[idx])
            }
        }
        cv.onClearShiftAnchor = { [weak coordinator] in
            coordinator?.parent.pane.clearShiftSelectionAnchor()
        }
        cv.onRightClickSelectIndex = { [weak coordinator] idx, forced in
            guard let coordinator else { return nil }
            let p = coordinator.parent.pane
            let result = p.toggleSelection(at: idx, forcedState: forced)
            if p.visibleItems.indices.contains(idx) {
                coordinator.parent.onCursorChanged(p.visibleItems[idx])
            }
            return result
        }
        cv.contextMenuProvider = { [weak coordinator] idx in
            guard let coordinator else { return nil }
            let parent = coordinator.parent
            let callbacks = FilePaneActionCallbacks(
                onOpenLister: parent.onOpenLister,
                onEditFile: parent.onEditFile,
                onOpenQuickLook: parent.onOpenQuickLook,
                onCopy: parent.onCopy,
                onMove: parent.onMove,
                onCreateDirectory: parent.onCreateDirectory,
                onDelete: parent.onDelete
            )
            return FileContextMenuBuilder.makeMenu(pane: parent.pane, targetRow: idx, callbacks: callbacks)
        }
        cv.onSwitchPanel = onSwitchPanel
        cv.onFocusChanged = onSyncFirstResponder
        cv.onOpenSelectedRow = { [weak coordinator] in coordinator?.openCurrentCursorItem() }
        cv.onToggleSelectCurrent = { [weak coordinator] in coordinator?.toggleSelect(moveDown: false) }
        cv.onToggleSelectAndMoveDown = { [weak coordinator] in coordinator?.toggleSelect(moveDown: true) }
        cv.onGoUp = { [weak coordinator] in guard let c = coordinator else { return }; c.parent.pane.handleBackspace(allowGoUp: c.parent.goUpOnBackspace) }
        cv.onSelectAll = { [weak coordinator] in coordinator?.parent.pane.selectAll() }
        cv.onInvertSelection = { [weak coordinator] in coordinator?.parent.pane.invertSelection() }
        cv.onRequestMaskSelect = onRequestMaskDialog
        cv.onToggleHidden = onToggleHidden
        cv.onOpenQuickFilter = { [weak coordinator] in coordinator?.parent.pane.openQuickFilter() }
        cv.onClearQuickFilter = { [weak coordinator] in coordinator?.parent.pane.clearQuickFilter() }
        cv.onQuickFilterCharacter = { [weak coordinator] ch in coordinator?.parent.pane.appendQuickFilterCharacter(ch) }
        cv.onCopy = onCopy; cv.onMove = onMove; cv.onCreateDirectory = onCreateDirectory
        cv.onDelete = onDelete; cv.onOpenLister = onOpenLister; cv.onOpenQuickLook = onOpenQuickLook
    }

    struct Signature: Equatable {
        let viewMode: PaneViewMode
        let scale: InterfaceScale
        let iconsSize: Int
        let briefColumnWidth: Int
        let theme: AppColorTheme
        let isActivePanel: Bool
        let quickFilter: String
        let itemIDs: [FileItem.ID]
        let selectedIDs: Set<FileItem.ID>; let calculatingSizeIDs: Set<FileItem.ID>
        let cursorID: FileItem.ID?
    }

    @MainActor
    public final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        var parent: FileCollectionViewRepresentable
        weak var collectionView: CommanderCollectionView?
        var lastSignature: Signature?

        init(parent: FileCollectionViewRepresentable) { self.parent = parent }

        public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            parent.pane.visibleItems.count
        }

        public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let raw = collectionView.makeItem(withIdentifier: FileGridCollectionItem.reuseID, for: indexPath)
            guard let cell = raw as? FileGridCollectionItem,
                  parent.pane.visibleItems.indices.contains(indexPath.item) else { return raw }
            let item = parent.pane.visibleItems[indexPath.item]
            cell.configure(
                item: item,
                mode: parent.viewMode,
                scale: parent.scale,
                iconsSize: parent.iconsSize,
                isCursor: item.id == parent.pane.cursorID,
                isSelectedItem: parent.pane.selectedIDs.contains(item.id),
                isActivePanel: parent.isActivePanel,
                quickFilter: parent.pane.quickFilterText,
                theme: parent.theme, isCalculatingSize: parent.pane.calculatingSizeIDs.contains(item.id)
            )
            cell.onSingleClick = { [weak self] isCommand, isShift in
                guard let self else { return }
                let p = self.parent.pane
                self.parent.onActivatePanel()
                if isShift {
                    p.extendShiftSelection(to: indexPath.item)
                } else if isCommand {
                    _ = p.toggleSelection(at: indexPath.item)
                } else {
                    p.clearShiftSelectionAnchor()
                    p.cursorID = item.id
                }
                self.parent.onCursorChanged(item)
            }
            cell.onDoubleClick = { [weak self] in
                self?.parent.pane.openItem(item)
            }
            return cell
        }

        func openCurrentCursorItem() {
            let p = parent.pane
            guard let id = p.cursorID, let item = p.visibleItems.first(where: { $0.id == id }) else { return }
            p.openItem(item)
        }

        func toggleSelect(moveDown: Bool) {
            let p = parent.pane
            let items = p.visibleItems
            guard !items.isEmpty else { return }
            let idx = p.cursorID.flatMap { id in items.firstIndex(where: { $0.id == id }) } ?? 0
            guard items.indices.contains(idx) else { return }
            let item = items[idx]
            p.cursorID = item.id
            let wasSelected = p.selectedIDs.contains(item.id)
            p.toggleSelection(for: item)
            if !wasSelected && item.isDirectory && !item.isParentEntry { p.calculateSizeIfNeeded(for: item) }
            guard moveDown else { return }
            let next = min(items.count - 1, idx + 1)
            guard next != idx else { return }
            p.cursorID = items[next].id
            collectionView?.scrollToItems(at: [IndexPath(item: next, section: 0)], scrollPosition: [.nearestHorizontalEdge, .nearestVerticalEdge])
            parent.onCursorChanged(items[next])
        }
    }
}
