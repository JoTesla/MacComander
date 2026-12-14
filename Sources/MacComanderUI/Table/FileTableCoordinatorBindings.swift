import AppKit

/// Привязка действий таблицы, выделения и контекстного меню к `FileTableViewRepresentable.Coordinator`.
extension FileTableViewRepresentable.Coordinator {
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
        tableView.onShiftSelectToRow = { [weak self] row in
            guard let self else { return }
            self.parent.pane.extendShiftSelection(to: row)
            if self.parent.pane.visibleItems.indices.contains(row) {
                self.parent.onCursorChanged(self.parent.pane.visibleItems[row])
            }
        }
        tableView.onCmdClickRow = { [weak self] row in
            guard let self else { return }
            _ = self.parent.pane.toggleSelection(at: row)
            if self.parent.pane.visibleItems.indices.contains(row) {
                self.parent.onCursorChanged(self.parent.pane.visibleItems[row])
            }
        }
        tableView.onClearShiftAnchor = { [weak self] in self?.parent.pane.clearShiftSelectionAnchor() }
        tableView.onRightClickSelectRow = { [weak self] row, forced in
            guard let self else { return nil }
            let result = self.parent.pane.toggleSelection(at: row, forcedState: forced)
            if self.parent.pane.visibleItems.indices.contains(row) {
                self.parent.onCursorChanged(self.parent.pane.visibleItems[row])
            }
            return result
        }
        tableView.contextMenuProvider = { [weak self] row in
            guard let self else { return nil }
            let callbacks = FilePaneActionCallbacks(
                onOpenLister: { [weak self] in self?.parent.onOpenLister() },
                onEditFile: { [weak self] in self?.parent.onEditFile() },
                onOpenQuickLook: { [weak self] in self?.parent.onOpenQuickLook() },
                onCopy: { [weak self] in self?.parent.onCopy() },
                onMove: { [weak self] in self?.parent.onMove() },
                onCreateDirectory: { [weak self] in self?.parent.onCreateDirectory() },
                onDelete: { [weak self] perm in self?.parent.onDelete(perm) },
                onStartInlineRename: { [weak self] in self?.beginInlineRename() }
            )
            return FileContextMenuBuilder.makeMenu(pane: self.parent.pane, targetRow: row, callbacks: callbacks)
        }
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
}
