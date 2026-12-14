import AppKit
import CoreModels

/// AppKit `NSCollectionView` для режимов «Список» (`.brief`) и «Папки» (`.icons`) с 2D-навигацией и хоткеями TC.
public final class CommanderCollectionView: NSCollectionView {
    var viewMode: PaneViewMode = .icons
    var itemCountProvider: () -> Int = { 0 }
    var currentCursorIndexProvider: () -> Int? = { nil }
    var onMoveCursorIndex: ((Int) -> Void)?
    var onSwitchPanel: (() -> Void)?
    var onFocusChanged: (() -> Void)?
    var onOpenSelectedRow: (() -> Void)?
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

    public override func keyDown(with event: NSEvent) {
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
                onMoveCursorIndex?(next)
                scrollToItems(at: [IndexPath(item: next, section: 0)], scrollPosition: [.nearestHorizontalEdge, .nearestVerticalEdge])
            }
            return
        }

        switch event.keyCode {
        case 53: onClearQuickFilter?()
        case 99: onOpenLister?()
        case 48:
            if event.modifierFlags.intersection([.command, .control, .option]).isEmpty { onSwitchPanel?() } else { super.keyDown(with: event) }
        case 49:
            if flags.contains(.shift) { onOpenQuickLook?() } else { onToggleSelectAndMoveDown?() }
        case 114: onToggleSelectAndMoveDown?()
        case 36, 76: onOpenSelectedRow?()
        case 51:
            if flags.contains(.command) { onDelete?(false) } else { onGoUp?() }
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
