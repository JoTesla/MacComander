import AppKit
import CoreModels

/// Источник перетаскивания для режимов «Список» (`.brief`) и «Папки» (`.icons`).
@MainActor
final class CollectionDragSource: NSObject, NSDraggingSource {
    static func operationMask(for context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? TableDragDropSupport.localDragMask : TableDragDropSupport.externalDragMask
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        Self.operationMask(for: context)
    }
}

extension FileCollectionViewRepresentable.Coordinator {
    func beginDrag(at index: Int, event: NSEvent, from sourceView: NSView) {
        let urls = TableDragDropSupport.dragURLs(
            forInitiatingRow: index,
            visibleItems: parent.pane.visibleItems,
            selectedIDs: parent.pane.selectedIDs
        )
        guard !urls.isEmpty else { return }
        let localPoint = sourceView.convert(event.locationInWindow, from: nil)
        let items = TableDragDropSupport.makeDraggingItems(for: urls, at: localPoint)
        guard !items.isEmpty else { return }
        sourceView.beginDraggingSession(with: items, event: event, source: dragSource)
    }

    public func collectionView(
        _ collectionView: NSCollectionView,
        validateDrop draggingInfo: any NSDraggingInfo,
        proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>
    ) -> NSDragOperation {
        let urls = TableDragDropSupport.droppedURLs(from: draggingInfo)
        guard !urls.isEmpty else { return [] }
        dropOperation.pointee = .on
        return NSEvent.modifierFlags.contains(.option) ? .copy : .move
    }

    public func collectionView(
        _ collectionView: NSCollectionView,
        acceptDrop draggingInfo: any NSDraggingInfo,
        indexPath: IndexPath,
        dropOperation: NSCollectionView.DropOperation
    ) -> Bool {
        let urls = TableDragDropSupport.droppedURLs(from: draggingInfo)
        guard !urls.isEmpty else { return false }
        parent.onDropURLs(urls, parent.pane.currentURL, NSEvent.modifierFlags.contains(.option))
        return true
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
