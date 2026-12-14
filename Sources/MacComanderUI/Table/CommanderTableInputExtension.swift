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
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let pureMods = flags.intersection([.command, .option, .control, .shift])

        if [126, 125, 115, 119, 116, 121].contains(event.keyCode) {
            if pureMods == [.shift], numberOfRows > 0 {
                let current = selectedRow >= 0 ? selectedRow : 0
                let pageStep = max(1, Int(visibleRect.height / max(1, rowHeight)) - 1)
                let target: Int
                switch event.keyCode {
                case 126: target = max(0, current - 1)
                case 125: target = min(numberOfRows - 1, current + 1)
                case 115: target = 0
                case 119: target = numberOfRows - 1
                case 116: target = max(0, current - pageStep)
                default: target = min(numberOfRows - 1, current + pageStep)
                }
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
            if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                onSwitchPanel?()
            } else {
                return false
            }
        case 49:
            if flags.contains(.shift) { onOpenQuickLook?() } else { onToggleSelectAndMoveDown?() }
        case 114: onToggleSelectAndMoveDown?()
        case 36, 76: onOpenSelectedRow?()
        case 51:
            if flags.contains(.command) { onDelete?(false) } else { onGoUp?() }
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
            if event.characters == "+" { onRequestMaskSelect?(true) }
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
}
