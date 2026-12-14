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
    let onOpenQuickLook: () -> Void
    let onCursorChanged: (FileItem?) -> Void

    public init(
        pane: FilePaneViewModel,
        scale: InterfaceScale,
        isActivePanel: Bool,
        focusToken: UInt64,
        theme: AppColorTheme = .pearcleanerAdaptive,
        onSwitchPanel: @escaping () -> Void,
        onActivatePanel: @escaping () -> Void,
        onToggleHidden: @escaping () -> Void,
        onRequestMaskDialog: @escaping (Bool) -> Void,
        onCopy: @escaping () -> Void = {},
        onMove: @escaping () -> Void = {},
        onCreateDirectory: @escaping () -> Void = {},
        onDelete: @escaping (Bool) -> Void = { _ in },
        onRenameItem: @escaping (FileItem, String) -> Bool = { _, _ in false },
        onDropURLs: @escaping ([URL], URL, Bool) -> Void = { _, _, _ in },
        onOpenLister: @escaping () -> Void = {},
        onOpenQuickLook: @escaping () -> Void = {},
        onCursorChanged: @escaping (FileItem?) -> Void = { _ in }
    ) {
        self.pane = pane; self.scale = scale; self.isActivePanel = isActivePanel; self.focusToken = focusToken; self.theme = theme
        self.onSwitchPanel = onSwitchPanel; self.onActivatePanel = onActivatePanel
        self.onToggleHidden = onToggleHidden; self.onRequestMaskDialog = onRequestMaskDialog
        self.onCopy = onCopy; self.onMove = onMove; self.onCreateDirectory = onCreateDirectory
        self.onDelete = onDelete; self.onRenameItem = onRenameItem; self.onDropURLs = onDropURLs
        self.onOpenLister = onOpenLister; self.onOpenQuickLook = onOpenQuickLook; self.onCursorChanged = onCursorChanged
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

        let tableView = CommanderTableView()
        tableView.backgroundColor = .clear
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.allowsMultipleSelection = false
        tableView.rowHeight = scale.rowHeight
        tableView.headerView = NSTableHeaderView()
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.allowsExpansionToolTips = true
        tableView.intercellSpacing = NSSize(width: 6, height: 0)
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy], forLocal: false)

        let columns: [(String, String, CGFloat, CGFloat)] = [
            ("name", "Имя", 260, 120), ("extension", "Расш.", 70, 50), ("size", "Размер", 90, 70),
            ("modificationDate", "Дата изменения", 130, 100), ("permissions", "Права", 96, 80)
        ]
        for (id, title, width, minWidth) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = minWidth
            column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            tableView.addTableColumn(column)
        }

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
        if !context.coordinator.isEditingName {
            let signature = Coordinator.RenderSignature(
                itemIDs: pane.visibleItems.map(\.id),
                selectedIDs: pane.selectedIDs,
                quickFilterText: pane.quickFilterText,
                scale: scale,
                themeID: theme.id
            )
            if context.coordinator.lastSignature != signature {
                context.coordinator.lastSignature = signature
                tableView.reloadData()
            }
            if let cursorID = pane.cursorID,
               let row = pane.visibleItems.firstIndex(where: { $0.id == cursorID }) {
                if tableView.selectedRow != row {
                    context.coordinator.isProgrammaticSelection = true
                    tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    context.coordinator.isProgrammaticSelection = false
                }
                if isActivePanel {
                    tableView.scrollRowToVisible(row)
                }
            }
        }
        tableView.syncPanelFocus(isActive: isActivePanel, focusToken: focusToken, isEditingInline: context.coordinator.isEditingInline)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        struct RenderSignature: Equatable {
            let itemIDs: [String]
            let selectedIDs: Set<String>
            let quickFilterText: String
            let scale: InterfaceScale
            let themeID: String
        }
        var parent: FileTableViewRepresentable
        weak var tableView: CommanderTableView?
        var lastSignature: RenderSignature?
        var isProgrammaticSelection = false
        var isEditingName = false
        var isEditingInline: Bool { isEditingName }
        private var editingItem: FileItem?

        init(parent: FileTableViewRepresentable) {
            self.parent = parent
        }

        func bindTableActions(to tableView: CommanderTableView) {
            tableView.onSwitchPanel = { [weak self] in self?.parent.onSwitchPanel() }
            tableView.onFocusChanged = { [weak self] in self?.parent.onActivatePanel() }
            tableView.onToggleHidden = { [weak self] in self?.parent.onToggleHidden() }
            tableView.onSelectAll = { [weak self] in self?.parent.pane.selectAll() }
            tableView.onInvertSelection = { [weak self] in self?.parent.pane.invertSelection() }
            tableView.onGoUp = { [weak self] in self?.parent.pane.goUp() }
            tableView.onRequestMaskSelect = { [weak self] isSelect in self?.parent.onRequestMaskDialog(isSelect) }
            tableView.onCopy = { [weak self] in self?.parent.onCopy() }
            tableView.onMove = { [weak self] in self?.parent.onMove() }
            tableView.onCreateDirectory = { [weak self] in self?.parent.onCreateDirectory() }
            tableView.onDelete = { [weak self] permanent in self?.parent.onDelete(permanent) }
            tableView.onStartInlineRename = { [weak self] in self?.beginInlineRename() }
            tableView.onOpenSelectedRow = { [weak self] in self?.openCurrentRow() }
            tableView.onQuickFilterCharacter = { [weak self] ch in self?.parent.pane.appendQuickFilterCharacter(ch) }
            tableView.onOpenQuickFilter = { [weak self] in self?.parent.pane.openQuickFilter() }
            tableView.onClearQuickFilter = { [weak self] in self?.parent.pane.clearQuickFilter() }
            tableView.onOpenLister = { [weak self] in self?.parent.onOpenLister() }
            tableView.onOpenQuickLook = { [weak self] in self?.parent.onOpenQuickLook() }
            tableView.onToggleSelectAndMoveDown = { [weak self] in
                guard let self, let tv = self.tableView, self.parent.pane.visibleItems.indices.contains(tv.selectedRow) else { return }
                let row = tv.selectedRow
                let item = self.parent.pane.visibleItems[row]
                self.parent.pane.toggleSelection(for: item)
                if item.isDirectory && !item.isParentEntry {
                    self.parent.pane.calculateSizeForItem(item)
                }
                let nextRow = min(row + 1, self.parent.pane.visibleItems.count - 1)
                if nextRow != row {
                    tv.selectRowIndexes(IndexSet(integer: nextRow), byExtendingSelection: false)
                    tv.scrollRowToVisible(nextRow)
                }
            }
        }

        private func beginInlineRename() {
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

        @objc func handleDoubleClick() { openCurrentRow() }

        private func openCurrentRow() {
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
        }

        public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard parent.pane.visibleItems.indices.contains(row) else { return nil }
            return TableDragDropSupport.pasteboardWriter(for: parent.pane.visibleItems[row])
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

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, parent.pane.visibleItems.indices.contains(row) else { return nil }
            let item = parent.pane.visibleItems[row]
            return FileTableCellFactory.makeOrConfigureCell(
                tableView: tableView,
                owner: self,
                tableColumn: tableColumn,
                item: item,
                isSelected: parent.pane.selectedIDs.contains(item.id),
                scale: parent.scale,
                quickFilterText: parent.pane.quickFilterText,
                theme: parent.theme
            )
        }
    }
}
