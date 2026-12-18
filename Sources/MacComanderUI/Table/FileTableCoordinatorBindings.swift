import AppKit

/// Привязка действий таблицы, выделения и контекстного меню к `FileTableViewRepresentable.Coordinator`.
extension FileTableViewRepresentable.Coordinator {
    func bindTableActions(to tableView: CommanderTableView) {
        tableView.onSwitchPanel = { [weak self] in self?.parent.onSwitchPanel() }
        tableView.onCycleTab = { [weak self] delta in
            delta >= 0 ? self?.parent.pane.selectNextTab() : self?.parent.pane.selectPreviousTab()
        }
        tableView.onFocusChanged = { [weak self] in self?.parent.onActivatePanel() }
        tableView.onToggleHidden = { [weak self] in self?.parent.onToggleHidden() }
        tableView.onSelectAll = { [weak self] in self?.parent.pane.selectAll() }
        tableView.onInvertSelection = { [weak self] in self?.parent.pane.invertSelection() }
        tableView.onGoUp = { [weak self] in
            guard let self else { return }
            self.parent.pane.handleBackspace(allowGoUp: self.parent.goUpOnBackspace)
        }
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
        tableView.onToggleSelectCurrent = { [weak self] in
            self?.toggleSelectionAtCurrentRow(moveDown: false)
        }
        tableView.onToggleSelectAndMoveDown = { [weak self] in
            self?.toggleSelectionAtCurrentRow(moveDown: true)
        }
    }

    private func toggleSelectionAtCurrentRow(moveDown: Bool) {
        guard let tv = tableView, parent.pane.visibleItems.indices.contains(tv.selectedRow) else { return }
        let row = tv.selectedRow
        let item = parent.pane.visibleItems[row]
        parent.pane.cursorID = item.id
        let wasSelected = parent.pane.selectedIDs.contains(item.id)
        parent.pane.toggleSelection(for: item)
        if !wasSelected && item.isDirectory && !item.isParentEntry {
            parent.pane.calculateSizeIfNeeded(for: item)
        }
        guard moveDown else { return }
        let nextRow = min(row + 1, parent.pane.visibleItems.count - 1)
        guard nextRow != row else { return }
        let nextItem = parent.pane.visibleItems[nextRow]
        parent.pane.cursorID = nextItem.id
        isProgrammaticSelection = true
        tv.selectRowIndexes(IndexSet(integer: nextRow), byExtendingSelection: false)
        isProgrammaticSelection = false
        tv.scrollRowToVisible(nextRow)
        parent.onCursorChanged(nextItem)
    }
}
