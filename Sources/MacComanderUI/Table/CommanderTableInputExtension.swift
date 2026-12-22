import AppKit

/// Обработка клавиатурного ввода, Shift-выделения и правой кнопки мыши для `CommanderTableView`.
extension CommanderTableView {
    func handleMouseDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let clickedRow = row(at: convert(event.locationInWindow, from: nil))
        if clickedRow >= 0 && (flags.contains(.shift) || flags.contains(.command)) {
            if window?.firstResponder !== self {
                _ = window?.makeFirstResponder(self)
            }
            onFocusChanged?()
            if flags.contains(.shift) {
                onShiftSelectToRow?(clickedRow)
            } else {
                onCmdClickRow?(clickedRow)
            }
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
            scrollRowToVisible(clickedRow)
            return true
        }
        onClearShiftAnchor?()
        return false
    }

    func handleContextMenu(for event: NSEvent) -> NSMenu? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if rightClickMode == .selectFiles && !flags.contains(.control) && !flags.contains(.option) {
            return nil
        }
        if window?.firstResponder !== self {
            _ = window?.makeFirstResponder(self)
        }
        onFocusChanged?()
        let clickedRow = row(at: convert(event.locationInWindow, from: nil))
        if clickedRow >= 0 && selectedRow != clickedRow {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        }
        return contextMenuProvider?(clickedRow >= 0 ? clickedRow : nil)
    }

    func handleRightMouseDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if rightClickMode == .contextMenu || flags.contains(.control) || flags.contains(.option) {
            return false
        }
        if window?.firstResponder !== self {
            _ = window?.makeFirstResponder(self)
        }
        onFocusChanged?()
        let startRow = row(at: convert(event.locationInWindow, from: nil))
        guard startRow >= 0 else {
            if let menu = contextMenuProvider?(nil) {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
            return true
        }
        RightClickSelectionTracker.trackSelection(
            in: self,
            initialEvent: event,
            startIndex: startRow,
            indexAtWindowPoint: { [weak self] winPoint in
                guard let self else { return nil }
                let idx = self.row(at: self.convert(winPoint, from: nil))
                return idx >= 0 ? idx : nil
            },
            applySelection: { [weak self] idx, forced in
                self?.onRightClickSelectRow?(idx, forced)
            },
            contextMenuForIndex: { [weak self] idx in
                self?.contextMenuProvider?(idx)
            }
        )
        return true
    }

    func handleTableKeyDown(_ event: NSEvent) -> Bool {
        if let nav = navigationShortcuts.match(
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags
        ) {
            applyNavigationCommand(nav.command, extendSelection: nav.extendSelection)
            return true
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let pureMods = flags.intersection([.command, .option, .control, .shift])

        if [126, 125].contains(event.keyCode) {
            if pureMods == [.shift], numberOfRows > 0 {
                let current = selectedRow >= 0 ? selectedRow : 0
                let target = event.keyCode == 126 ? max(0, current - 1) : min(numberOfRows - 1, current + 1)
                onShiftSelectToRow?(target)
                selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
                scrollRowToVisible(target)
                return true
            }
            onClearShiftAnchor?()
            return false
        }

        if flags.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "a" { onSelectAll?(); return true }
            if chars == "." { onToggleHidden?(); return true }
            if chars == "s" { onOpenQuickFilter?(); return true }
            if chars == "y" { onOpenQuickLook?(); return true }
        }

        switch event.keyCode {
        case 53: onClearQuickFilter?()
        case 99: onOpenLister?()
        case 48:
            let coreMods = event.modifierFlags.intersection([.command, .control, .option])
            if coreMods == .control {
                onCycleTab?(flags.contains(.shift) ? -1 : 1)
            } else if coreMods.isEmpty {
                onSwitchPanel?()
            } else {
                return false
            }
        case 49:
            if flags.contains(.shift) { onOpenQuickLook?() } else { onToggleSelectCurrent?() }
        case 114: onToggleSelectAndMoveDown?()
        case 36, 76: onOpenSelectedRow?()
        case 51:
            if flags.contains(.command) { onDelete?(flags.contains(.shift)) } else { onGoUp?() }
        case 117: onDelete?(flags.contains(.shift))
        case 96: onCopy?()
        case 97:
            if flags.contains(.shift) { onStartInlineRename?() } else { onMove?() }
        case 98: onCreateDirectory?()
        case 100: onDelete?(flags.contains(.shift))
        case 69: onRequestMaskSelect?(true)
        case 78: onRequestMaskSelect?(false)
        case 67: onInvertSelection?()
        default:
            if event.charactersIgnoringModifiers?.unicodeScalars.first?.value == UInt32(NSF8FunctionKey) { onDelete?(flags.contains(.shift)) }
            else if event.characters == "+" { onRequestMaskSelect?(true) }
            else if event.characters == "-" { onRequestMaskSelect?(false) }
            else if event.characters == "*" { onInvertSelection?() }
            else if !flags.contains(.command), !flags.contains(.control), !flags.contains(.option),
                    let chars = event.characters, chars.count == 1,
                    let scalar = chars.unicodeScalars.first,
                    CharacterSet.alphanumerics.contains(scalar) || chars == "." || chars == "_" {
                onQuickFilterCharacter?(chars)
            } else {
                return false
            }
        }
        return true
    }

    func handleNavigationKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.contains(.command),
              let nav = navigationShortcuts.match(
                  keyCode: event.keyCode,
                  charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                  modifierFlags: event.modifierFlags
              ) else {
            return false
        }
        applyNavigationCommand(nav.command, extendSelection: nav.extendSelection)
        return true
    }

    private func applyNavigationCommand(_ command: NavigationCommand, extendSelection: Bool) {
        guard numberOfRows > 0 else { return }
        let current = selectedRow >= 0 ? selectedRow : 0
        let rowStep = max(1, rowHeight + intercellSpacing.height)
        let rowsPerPage = max(1, Int(floor(visibleRect.height / rowStep)))
        let pageStep = max(1, rowsPerPage - 1)
        let target: Int
        switch command {
        case .scrollToTop: target = 0
        case .scrollToBottom: target = numberOfRows - 1
        case .pageUp: target = max(0, current - pageStep)
        case .pageDown: target = min(numberOfRows - 1, current + pageStep)
        }
        if extendSelection {
            onShiftSelectToRow?(target)
        } else {
            onClearShiftAnchor?()
        }
        selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        if (command == .pageUp || command == .pageDown), let scrollView = enclosingScrollView {
            let clipView = scrollView.contentView
            let minY = -clipView.contentInsets.top
            let maxY = max(minY, frame.height - clipView.bounds.height)
            let delta = CGFloat(pageStep) * rowStep * (command == .pageDown ? 1 : -1)
            let targetY = min(max(clipView.bounds.origin.y + delta, minY), maxY)
            clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clipView)
        }
        scrollRowToVisible(target)
    }
}
