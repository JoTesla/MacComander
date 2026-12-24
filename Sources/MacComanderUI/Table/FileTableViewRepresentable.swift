import AppKit
import CoreModels
import SwiftUI

/// Высокопроизводительный `NSTableView` с инлайн-переименованием `Shift+F6` и нативным Drag-and-Drop.
public struct FileTableViewRepresentable: NSViewRepresentable {
    @ObservedObject var pane: FilePaneViewModel
    let scale: InterfaceScale
    let isActivePanel: Bool
    let focusToken: UInt64
    let theme: AppColorTheme
    let rightClickMode: RightClickMode
    let navigationShortcuts: NavigationShortcuts
    let goUpOnBackspace: Bool
    let onSwitchPanel: () -> Void
    let onActivatePanel: () -> Void
    let onToggleHidden: () -> Void
    let onRequestMaskDialog: (Bool) -> Void
    let onCopy: () -> Void
    let onMove: () -> Void
    let onCreateDirectory: () -> Void
    let onDelete: (Bool) -> Void
    let onRenameItem: (FileItem, String) -> Bool
    let onDropURLs: ([URL], URL, Bool) -> Void
    let onOpenLister: () -> Void
    let onEditFile: () -> Void
    let onOpenQuickLook: () -> Void
    let onCursorChanged: (FileItem?) -> Void

    public init(
        pane: FilePaneViewModel, scale: InterfaceScale, isActivePanel: Bool, focusToken: UInt64,
        theme: AppColorTheme = .macComanderAdaptive, rightClickMode: RightClickMode = .contextMenu,
        navigationShortcuts: NavigationShortcuts = .defaults,
        goUpOnBackspace: Bool = false,
        onSwitchPanel: @escaping () -> Void, onActivatePanel: @escaping () -> Void,
        onToggleHidden: @escaping () -> Void, onRequestMaskDialog: @escaping (Bool) -> Void,
        onCopy: @escaping () -> Void = {}, onMove: @escaping () -> Void = {},
        onCreateDirectory: @escaping () -> Void = {}, onDelete: @escaping (Bool) -> Void = { _ in },
        onRenameItem: @escaping (FileItem, String) -> Bool = { _, _ in false },
        onDropURLs: @escaping ([URL], URL, Bool) -> Void = { _, _, _ in },
        onOpenLister: @escaping () -> Void = {}, onEditFile: @escaping () -> Void = {},
        onOpenQuickLook: @escaping () -> Void = {}, onCursorChanged: @escaping (FileItem?) -> Void = { _ in }
    ) {
        self.pane = pane; self.scale = scale; self.isActivePanel = isActivePanel; self.focusToken = focusToken
        self.theme = theme; self.rightClickMode = rightClickMode; self.navigationShortcuts = navigationShortcuts; self.goUpOnBackspace = goUpOnBackspace
        self.onSwitchPanel = onSwitchPanel; self.onActivatePanel = onActivatePanel
        self.onToggleHidden = onToggleHidden; self.onRequestMaskDialog = onRequestMaskDialog
        self.onCopy = onCopy; self.onMove = onMove; self.onCreateDirectory = onCreateDirectory
        self.onDelete = onDelete; self.onRenameItem = onRenameItem; self.onDropURLs = onDropURLs
        self.onOpenLister = onOpenLister; self.onEditFile = onEditFile
        self.onOpenQuickLook = onOpenQuickLook; self.onCursorChanged = onCursorChanged
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let tableView = CommanderTableView()
        tableView.backgroundColor = .clear
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.allowsMultipleSelection = false
        tableView.rowHeight = scale.rowHeight
        tableView.headerView = ThemedTableHeaderView()
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.allowsExpansionToolTips = true
        tableView.intercellSpacing = NSSize(width: 6, height: 0)
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask(TableDragDropSupport.localDragMask, forLocal: true)
        tableView.setDraggingSourceOperationMask(TableDragDropSupport.externalDragMask, forLocal: false)
        ThemedTableViews.configureColumns(on: tableView)
        ThemedTableHeaderView.syncSortIndicator(sortDescriptor: pane.sortDescriptor, on: tableView)
        context.coordinator.bindTableActions(to: tableView)
        scrollView.documentView = tableView
        context.coordinator.tableView = tableView
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tableView = context.coordinator.tableView else { return }
        if tableView.rowHeight != scale.rowHeight {
            tableView.rowHeight = scale.rowHeight
        }
        tableView.rightClickMode = rightClickMode
        tableView.navigationShortcuts = navigationShortcuts
        var needsThemeApply = context.coordinator.lastTheme != theme
            || context.coordinator.lastIsActivePanel != isActivePanel
            || context.coordinator.lastScale != scale

        if !context.coordinator.isEditingName {
            let visibleItems = pane.visibleItems
            let signature = Coordinator.RenderSignature(
                itemIDs: visibleItems.map(\.id), itemSizes: visibleItems.map(\.size),
                selectedIDs: pane.selectedIDs, calculatingSizeIDs: pane.calculatingSizeIDs,
                showSizeBars: pane.autoCalculateFolderSizes, sortDescriptor: pane.sortDescriptor,
                languageCode: LocalizationManager.shared.currentLanguageCode,
                quickFilterText: pane.quickFilterText, scale: scale, theme: theme
            )
            let didReload = context.coordinator.lastSignature != signature
            if didReload {
                context.coordinator.lastSignature = signature
                context.coordinator.cachedSizeBarFractions = ThemedTableViews.sizeBarFractions(for: visibleItems, enabled: pane.autoCalculateFolderSizes)
                context.coordinator.isProgrammaticSelection = true
                tableView.reloadData()
                context.coordinator.isProgrammaticSelection = false
                needsThemeApply = true
            }
            if let cursorID = pane.cursorID,
               let row = visibleItems.firstIndex(where: { $0.id == cursorID }) {
                if didReload || tableView.selectedRow != row {
                    context.coordinator.isProgrammaticSelection = true
                    tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    context.coordinator.isProgrammaticSelection = false
                }
                if didReload || isActivePanel { tableView.scrollRowToVisible(row) }
            }
        }
        if needsThemeApply {
            context.coordinator.lastTheme = theme
            context.coordinator.lastIsActivePanel = isActivePanel
            context.coordinator.lastScale = scale
            ThemedTableViews.applyTheme(theme, isActivePanel: isActivePanel, to: scrollView, tableView: tableView, pane: pane)
        }
        tableView.syncPanelFocus(isActive: isActivePanel, focusToken: focusToken, isEditingInline: context.coordinator.isEditingInline)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        struct RenderSignature: Equatable {
            let itemIDs: [String]; let itemSizes: [Int64?]
            let selectedIDs: Set<String>; let calculatingSizeIDs: Set<String>
            let showSizeBars: Bool; let sortDescriptor: FileSortDescriptor
            let languageCode: String; let quickFilterText: String
            let scale: InterfaceScale; let theme: AppColorTheme
        }
        private static let rowReuseIdentifier = NSUserInterfaceItemIdentifier("ThemedTableRow")
        var parent: FileTableViewRepresentable
        weak var tableView: CommanderTableView?
        var lastSignature: RenderSignature?
        var cachedSizeBarFractions: [FileItem.ID: CGFloat] = [:]
        var lastTheme: AppColorTheme?
        var lastIsActivePanel: Bool?
        var lastScale: InterfaceScale?
        var isProgrammaticSelection = false
        var isEditingName = false
        var isEditingInline: Bool { isEditingName }
        private var editingItem: FileItem?

        init(parent: FileTableViewRepresentable) {
            self.parent = parent
        }

        func beginInlineRename() {
            guard let tv = tableView, tv.selectedRow >= 0, parent.pane.visibleItems.indices.contains(tv.selectedRow) else { return }
            let item = parent.pane.visibleItems[tv.selectedRow]
            guard !item.isParentEntry,
                  let cell = tv.view(atColumn: 0, row: tv.selectedRow, makeIfNecessary: false) as? NSTableCellView,
                  let field = cell.textField else { return }
            isEditingName = true
            editingItem = item
            field.stringValue = item.name
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            field.isEditable = true
            field.isSelectable = true
            field.delegate = self
            tv.window?.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                let stemLength = item.isDirectory ? item.name.utf16.count : item.stem.utf16.count
                editor.selectedRange = NSRange(location: 0, length: min(stemLength, item.name.utf16.count))
            }
        }

        public func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let original = editingItem, newName = field.stringValue
            restoreTruncatedField(field); isEditingName = false; editingItem = nil
            if let original, newName != original.name { _ = parent.onRenameItem(original, newName) }
            if let original, let tv = tableView, let row = parent.pane.visibleItems.firstIndex(where: { $0.id == original.id }) {
                tv.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            }
            tableView?.window?.makeFirstResponder(tableView)
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.cancelOperation(_:)), let field = control as? NSTextField else { return false }
            let original = editingItem
            restoreTruncatedField(field); isEditingName = false; editingItem = nil
            if let original {
                let selected = parent.pane.selectedIDs.contains(original.id)
                let color = FileTableCellFactory.textColor(for: original, isSelected: selected, theme: parent.theme)
                let font = NSFont.systemFont(ofSize: parent.scale.fontSize, weight: selected ? .semibold : .regular)
                field.attributedStringValue = CommanderTableView.highlightedName(original.name, query: parent.pane.quickFilterText, baseColor: color, font: font)
                if let tv = tableView, let row = parent.pane.visibleItems.firstIndex(where: { $0.id == original.id }) { CursorRowTextContrastUpdater.refreshRow(at: row, in: tv) }
            }
            tableView?.window?.makeFirstResponder(tableView)
            return true
        }

        private func restoreTruncatedField(_ field: NSTextField) {
            field.isEditable = false; field.isSelectable = false
            field.cell?.isScrollable = false; field.cell?.wraps = false
            field.usesSingleLineMode = true; field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
        }

        @objc func handleDoubleClick() {
            guard let tv = tableView, tv.clickedRow >= 0,
                  parent.pane.visibleItems.indices.contains(tv.clickedRow) else { return }
            parent.pane.openItem(parent.pane.visibleItems[tv.clickedRow])
        }

        func openCurrentRow() {
            guard let row = tableView?.selectedRow, parent.pane.visibleItems.indices.contains(row) else { return }
            parent.pane.openItem(parent.pane.visibleItems[row])
        }

        public func numberOfRows(in tableView: NSTableView) -> Int { parent.pane.visibleItems.count }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isProgrammaticSelection, let row = tableView?.selectedRow, parent.pane.visibleItems.indices.contains(row) else { return }
            let item = parent.pane.visibleItems[row]
            parent.pane.cursorID = item.id
            parent.onCursorChanged(item)
        }

        public func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            guard let column = FileSortColumn(rawValue: tableColumn.identifier.rawValue) else { return }
            parent.pane.setSortColumn(column)
            ThemedTableHeaderView.syncSortIndicator(sortDescriptor: parent.pane.sortDescriptor, on: tableView)
        }

        public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard parent.pane.visibleItems.indices.contains(row) else { return nil }
            return TableDragDropSupport.pasteboardWriter(for: parent.pane.visibleItems[row])
        }

        public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            guard let row = rowIndexes.first else { return }
            let urls = TableDragDropSupport.dragURLs(
                forInitiatingRow: row,
                visibleItems: parent.pane.visibleItems,
                selectedIDs: parent.pane.selectedIDs
            )
            if urls.count > 1 {
                TableDragDropSupport.populatePasteboard(session.draggingPasteboard, with: urls)
            }
        }

        public func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            TableDragDropSupport.validateDrop(tableView)
        }

        public func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            let urls = TableDragDropSupport.droppedURLs(from: info)
            guard !urls.isEmpty else { return false }
            parent.onDropURLs(urls, parent.pane.currentURL, NSEvent.modifierFlags.contains(.option))
            return true
        }

        public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let rowView = (tableView.makeView(withIdentifier: Self.rowReuseIdentifier, owner: nil) as? ThemedTableRowView) ?? ThemedTableRowView()
            rowView.identifier = Self.rowReuseIdentifier
            let items = parent.pane.visibleItems, item = items.indices.contains(row) ? items[row] : nil
            ThemedTableViews.configureRowView(
                rowView, item: item, theme: parent.theme, isActivePanel: parent.isActivePanel,
                isMarked: item.map { parent.pane.selectedIDs.contains($0.id) } ?? false,
                isCalculating: item.map { parent.pane.calculatingSizeIDs.contains($0.id) } ?? false,
                sizeBarFraction: item.flatMap { cachedSizeBarFractions[$0.id] } ?? 0
            )
            return rowView
        }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, parent.pane.visibleItems.indices.contains(row) else { return nil }
            let item = parent.pane.visibleItems[row]
            return FileTableCellFactory.makeOrConfigureCell(tableView: tableView, owner: self, tableColumn: tableColumn, item: item, isSelected: parent.pane.selectedIDs.contains(item.id), isCursor: tableView.selectedRow == row || parent.pane.cursorID == item.id, isActivePanel: parent.isActivePanel, scale: parent.scale, quickFilterText: parent.pane.quickFilterText, theme: parent.theme)
        }
    }
}
