import AppKit
import CoreModels

/// AppKit `NSCollectionView` для режимов «Список» (`.brief`) и «Папки» (`.icons`) с 2D-навигацией и хоткеями TC.
public final class CommanderCollectionView: NSCollectionView {
    var viewMode: PaneViewMode = .icons
    var rightClickMode: RightClickMode = .contextMenu
    var navigationShortcuts: NavigationShortcuts = .defaults
    var itemCountProvider: () -> Int = { 0 }
    var currentCursorIndexProvider: () -> Int? = { nil }
    var onMoveCursorIndex: ((Int) -> Void)?
    var onShiftMoveCursorIndex: ((Int) -> Void)?
    var onClearShiftAnchor: (() -> Void)?
    var onRightClickSelectIndex: ((Int, Bool?) -> Bool?)?
    var contextMenuProvider: ((Int?) -> NSMenu?)?
    var onSwitchPanel: (() -> Void)?; var onCycleTab: ((Int) -> Void)?
    var onFocusChanged: (() -> Void)?
    var onOpenSelectedRow: (() -> Void)?
    var onToggleSelectCurrent: (() -> Void)?
    var onToggleSelectAndMoveDown: (() -> Void)?
    var onGoUp: (() -> Void)?
    var onSelectAll: (() -> Void)?
    var onInvertSelection: (() -> Void)?
    var onRequestMaskSelect: ((Bool) -> Void)?
    var onToggleHidden: (() -> Void)?
    var onOpenQuickFilter: (() -> Void)?
    var onClearQuickFilter: (() -> Void)?
    var onQuickFilterCharacter: ((String) -> Void)?
    var onCopy: (() -> Void)?
    var onMove: (() -> Void)?
    var onCreateDirectory: (() -> Void)?
    var onDelete: ((Bool) -> Void)?
    var onOpenLister: (() -> Void)?
    var onOpenQuickLook: (() -> Void)?

    var isActivePanel = false
    private var lastAppliedFocusToken: UInt64 = 0
    private var pendingFocusToken: UInt64?
    private var isApplyingProgrammaticFocus = false

    public override var acceptsFirstResponder: Bool { true }

    /// Вычисляет новый индекс курсора при нажатии стрелок в сетке (`.icons`) или многоколоночном списке (`.brief`).
    public static func nextIndex(
        from currentIndex: Int?,
        count: Int,
        keyCode: UInt16,
        mode: PaneViewMode,
        viewportSize: CGSize,
        itemSize: CGSize,
        lineSpacing: CGFloat,
        interitemSpacing: CGFloat,
        insets: CGFloat = 16
    ) -> Int? {
        guard count > 0 else { return nil }
        guard let idx = currentIndex else { return 0 }
        let clamped = min(max(0, idx), count - 1)
        if mode == .brief {
            let stepH = max(1, itemSize.height + interitemSpacing)
            let rows = max(1, Int(floor((max(itemSize.height, viewportSize.height - insets) + interitemSpacing) / stepH)))
            switch keyCode {
            case 126: return max(0, clamped - 1)
            case 125: return min(count - 1, clamped + 1)
            case 123: return clamped >= rows ? clamped - rows : clamped
            case 124: return clamped + rows < count ? clamped + rows : count - 1
            default: return nil
            }
        } else {
            let stepW = max(1, itemSize.width + interitemSpacing)
            let cols = max(1, Int(floor((max(itemSize.width, viewportSize.width - insets) + interitemSpacing) / stepW)))
            switch keyCode {
            case 123: return max(0, clamped - 1)
            case 124: return min(count - 1, clamped + 1)
            case 126: return clamped >= cols ? clamped - cols : clamped
            case 125: return clamped + cols < count ? clamped + cols : count - 1
            default: return nil
            }
        }
    }

    public static func navigationTargetIndex(
        from currentIndex: Int?, count: Int, command: NavigationCommand, mode: PaneViewMode,
        viewportSize: CGSize, itemSize: CGSize, lineSpacing: CGFloat, interitemSpacing: CGFloat, insets: CGFloat = 16
    ) -> Int? {
        guard count > 0 else { return nil }
        let clamped = min(max(0, currentIndex ?? 0), count - 1)
        switch command {
        case .scrollToTop: return 0
        case .scrollToBottom: return count - 1
        case .pageUp, .pageDown:
            let pageStep: Int
            if mode == .brief {
                let stepH = max(1, itemSize.height + interitemSpacing)
                let stepW = max(1, itemSize.width + lineSpacing)
                let rows = max(1, Int(floor((max(itemSize.height, viewportSize.height - insets) + interitemSpacing) / stepH)))
                let cols = max(1, Int(floor((max(itemSize.width, viewportSize.width - insets) + lineSpacing) / stepW)))
                pageStep = max(1, rows * cols - 1)
            } else {
                let stepW = max(1, itemSize.width + interitemSpacing)
                let stepH = max(1, itemSize.height + lineSpacing)
                let cols = max(1, Int(floor((max(itemSize.width, viewportSize.width - insets) + interitemSpacing) / stepW)))
                let rows = max(1, Int(floor((max(itemSize.height, viewportSize.height - insets) + lineSpacing) / stepH)))
                pageStep = max(1, cols * max(1, rows - 1))
            }
            return command == .pageUp ? max(0, clamped - pageStep) : min(count - 1, clamped + pageStep)
        }
    }

    private func applyNavigationCommand(_ command: NavigationCommand, extendSelection: Bool) {
        guard let flow = collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        let viewport = enclosingScrollView?.contentView.bounds.size ?? bounds.size
        guard let next = Self.navigationTargetIndex(
            from: currentCursorIndexProvider(), count: itemCountProvider(),
            command: command, mode: viewMode, viewportSize: viewport,
            itemSize: flow.itemSize, lineSpacing: flow.minimumLineSpacing, interitemSpacing: flow.minimumInteritemSpacing
        ) else { return }
        if extendSelection { onShiftMoveCursorIndex?(next) } else { onClearShiftAnchor?(); onMoveCursorIndex?(next) }
        scrollToItems(at: [IndexPath(item: next, section: 0)], scrollPosition: [.nearestHorizontalEdge, .nearestVerticalEdge])
    }

    func syncPanelFocus(isActive: Bool, focusToken: UInt64) {
        isActivePanel = isActive
        if !isActive {
            pendingFocusToken = nil
            return
        }
        if lastAppliedFocusToken != focusToken {
            pendingFocusToken = focusToken
            if window != nil {
                DispatchQueue.main.async { [weak self] in
                    self?.performPendingMakeFirstResponder()
                }
            }
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && isActivePanel && pendingFocusToken != nil {
            performPendingMakeFirstResponder()
        }
    }

    private func performPendingMakeFirstResponder() {
        guard let token = pendingFocusToken, isActivePanel, let window = self.window else { return }
        if window.firstResponder !== self {
            isApplyingProgrammaticFocus = true
            defer { isApplyingProgrammaticFocus = false }
            _ = window.makeFirstResponder(self)
        }
        lastAppliedFocusToken = token
        pendingFocusToken = nil
        needsDisplay = true
    }

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok && !isApplyingProgrammaticFocus {
            onFocusChanged?()
        }
        return ok
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if rightClickMode == .selectFiles && !flags.contains(.control) && !flags.contains(.option) {
            return nil
        }
        if window?.firstResponder !== self {
            _ = window?.makeFirstResponder(self)
        }
        onFocusChanged?()
        let point = convert(event.locationInWindow, from: nil)
        let idx = indexPathForItem(at: point)?.item
        if let idx {
            onMoveCursorIndex?(idx)
        }
        return contextMenuProvider?(idx)
    }

    public override var mouseDownCanMoveWindow: Bool { false }

    public override func rightMouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if rightClickMode == .contextMenu || flags.contains(.control) || flags.contains(.option) {
            super.rightMouseDown(with: event)
            return
        }
        if window?.firstResponder !== self {
            _ = window?.makeFirstResponder(self)
        }
        onFocusChanged?()
        let point = convert(event.locationInWindow, from: nil)
        guard let startIdx = indexPathForItem(at: point)?.item else {
            if let menu = contextMenuProvider?(nil) {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
            return
        }
        RightClickSelectionTracker.trackSelection(
            in: self,
            initialEvent: event,
            startIndex: startIdx,
            indexAtWindowPoint: { [weak self] winPoint in
                guard let self else { return nil }
                return self.indexPathForItem(at: self.convert(winPoint, from: nil))?.item
            },
            applySelection: { [weak self] idx, forced in
                self?.onRightClickSelectIndex?(idx, forced)
            },
            contextMenuForIndex: { [weak self] idx in
                self?.contextMenuProvider?(idx)
            }
        )
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.type == .keyDown, event.modifierFlags.contains(.command),
           let nav = navigationShortcuts.match(keyCode: event.keyCode, charactersIgnoringModifiers: event.charactersIgnoringModifiers, modifierFlags: event.modifierFlags) {
            applyNavigationCommand(nav.command, extendSelection: nav.extendSelection)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func cancelOperation(_ sender: Any?) { onClearQuickFilter?() }

    public override func keyDown(with event: NSEvent) {
        if let nav = navigationShortcuts.match(keyCode: event.keyCode, charactersIgnoringModifiers: event.charactersIgnoringModifiers, modifierFlags: event.modifierFlags) {
            applyNavigationCommand(nav.command, extendSelection: nav.extendSelection)
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "a" { onSelectAll?(); return }
            if chars == "." { onToggleHidden?(); return }
            if chars == "s" { onOpenQuickFilter?(); return }
            if chars == "y" { onOpenQuickLook?(); return }
        }

        if let flow = collectionViewLayout as? NSCollectionViewFlowLayout,
           (123...126).contains(event.keyCode) {
            let viewport = enclosingScrollView?.contentView.bounds.size ?? bounds.size
            if let next = Self.nextIndex(
                from: currentCursorIndexProvider(),
                count: itemCountProvider(),
                keyCode: event.keyCode,
                mode: viewMode,
                viewportSize: viewport,
                itemSize: flow.itemSize,
                lineSpacing: flow.minimumLineSpacing,
                interitemSpacing: flow.minimumInteritemSpacing
            ) {
                if flags.contains(.shift) {
                    onShiftMoveCursorIndex?(next)
                } else {
                    onClearShiftAnchor?()
                    onMoveCursorIndex?(next)
                }
                scrollToItems(at: [IndexPath(item: next, section: 0)], scrollPosition: [.nearestHorizontalEdge, .nearestVerticalEdge])
            }
            return
        }

        switch event.keyCode {
        case 53: onClearQuickFilter?()
        case 99: onOpenLister?()
        case 48:
            let coreMods = event.modifierFlags.intersection([.command, .control, .option])
            if coreMods == .control { onCycleTab?(flags.contains(.shift) ? -1 : 1) } else if coreMods.isEmpty { onSwitchPanel?() } else { super.keyDown(with: event) }
        case 49:
            if flags.contains(.shift) { onOpenQuickLook?() } else { onToggleSelectCurrent?() }
        case 114: onToggleSelectAndMoveDown?()
        case 36, 76: onOpenSelectedRow?()
        case 51:
            if flags.contains(.command) { onDelete?(flags.contains(.shift)) } else { onGoUp?() }
        case 117: onDelete?(flags.contains(.shift))
        case 96: onCopy?()
        case 97: onMove?()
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
                super.keyDown(with: event)
            }
        }
    }
}
