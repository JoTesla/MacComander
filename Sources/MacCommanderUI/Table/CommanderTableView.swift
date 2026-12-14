import AppKit
import CoreModels

/// Кэш системных иконок для плавного скролла больших списков файлов.
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()

    private var byExtension: [String: NSImage] = [:]
    private var folderIcon: NSImage?
    private var symlinkBadgeIcon: NSImage?

    func icon(for item: FileItem, size: CGFloat) -> NSImage {
        let base: NSImage
        if item.isParentEntry || (item.isDirectory && item.fileExtension != "app") {
            if let cached = folderIcon {
                base = cached
            } else {
                let image = NSWorkspace.shared.icon(for: .folder)
                folderIcon = image
                base = image
            }
        } else if item.fileExtension == "app", case .local(let url) = item.location {
            base = NSWorkspace.shared.icon(forFile: url.path)
        } else if item.isSymlink {
            if let cached = symlinkBadgeIcon {
                base = cached
            } else {
                let image = NSWorkspace.shared.icon(for: .symbolicLink)
                symlinkBadgeIcon = image
                base = image
            }
        } else {
            let extKey = item.fileExtension.isEmpty ? "__plain__" : item.fileExtension
            if let cached = byExtension[extKey] {
                base = cached
            } else if case .local(let url) = item.location {
                let image = NSWorkspace.shared.icon(forFile: url.path)
                byExtension[extKey] = image
                base = image
            } else {
                let image = NSWorkspace.shared.icon(for: .data)
                byExtension[extKey] = image
                base = image
            }
        }

        let copy = base.copy() as? NSImage ?? base
        copy.size = NSSize(width: size, height: size)
        return copy
    }
}

/// Кастомный `NSTableView` с горячими клавишами в стиле Total Commander.
final class CommanderTableView: NSTableView {
    var onSwitchPanel: (() -> Void)?
    var onToggleSelectAndMoveDown: (() -> Void)?
    var onOpenSelectedRow: (() -> Void)?
    var onGoUp: (() -> Void)?
    var onSelectAll: (() -> Void)?
    var onInvertSelection: (() -> Void)?
    var onToggleHidden: (() -> Void)?
    var onRequestMaskSelect: ((Bool) -> Void)?
    var onFocusChanged: (() -> Void)?
    var onCopy: (() -> Void)?
    var onMove: (() -> Void)?
    var onCreateDirectory: (() -> Void)?
    var onDelete: ((Bool) -> Void)?
    var onStartInlineRename: (() -> Void)?
    var onQuickFilterCharacter: ((String) -> Void)?
    var onOpenQuickFilter: (() -> Void)?
    var onClearQuickFilter: (() -> Void)?
    var onOpenLister: (() -> Void)?
    var onOpenQuickLook: (() -> Void)?
    var isActivePanel: Bool = false
    private var lastAppliedFocusToken: UInt64 = 0
    private var pendingFocusToken: UInt64?
    private var isApplyingProgrammaticFocus: Bool = false

    static func highlightedName(
        _ name: String,
        query: String,
        baseColor: NSColor,
        font: NSFont,
        alignment: NSTextAlignment = .left,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = lineBreakMode
        paragraph.allowsDefaultTighteningForTruncation = false
        let attributed = NSMutableAttributedString(
            string: name,
            attributes: [.foregroundColor: baseColor, .font: font, .paragraphStyle: paragraph]
        )
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return attributed }
        let nsName = name as NSString
        var searchRange = NSRange(location: 0, length: nsName.length)
        while searchRange.location < nsName.length {
            let found = nsName.range(of: trimmed, options: [.caseInsensitive], range: searchRange)
            guard found.location != NSNotFound else { break }
            attributed.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), range: found)
            let nextStart = found.location + found.length
            searchRange = NSRange(location: nextStart, length: nsName.length - nextStart)
        }
        return attributed
    }

    func syncPanelFocus(isActive: Bool, focusToken: UInt64, isEditingInline: Bool) {
        isActivePanel = isActive
        let desiredStyle: NSTableView.SelectionHighlightStyle = isActive ? .regular : .none
        if selectionHighlightStyle != desiredStyle {
            selectionHighlightStyle = desiredStyle
            needsDisplay = true
        }
        let shouldAllowEmpty = numberOfRows == 0
        if allowsEmptySelection != shouldAllowEmpty {
            allowsEmptySelection = shouldAllowEmpty
        }
        if !isActive {
            pendingFocusToken = nil
            return
        }
        if !isEditingInline && lastAppliedFocusToken != focusToken {
            pendingFocusToken = focusToken
            if window != nil {
                DispatchQueue.main.async { [weak self] in
                    self?.performPendingMakeFirstResponder()
                }
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && isActivePanel && pendingFocusToken != nil {
            performPendingMakeFirstResponder()
        }
    }

    private func performPendingMakeFirstResponder() {
        guard let token = pendingFocusToken, isActivePanel, let window = self.window else { return }
        if numberOfRows > 0 && selectedRow < 0 {
            selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        if window.firstResponder !== self {
            isApplyingProgrammaticFocus = true
            defer { isApplyingProgrammaticFocus = false }
            _ = window.makeFirstResponder(self)
        }
        lastAppliedFocusToken = token
        pendingFocusToken = nil
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result {
            selectionHighlightStyle = .regular
            needsDisplay = true
            if !isApplyingProgrammaticFocus {
                onFocusChanged?()
            }
        }
        return result
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "a" {
                onSelectAll?()
                return
            }
            if chars == "." {
                onToggleHidden?()
                return
            }
            if chars == "s" {
                onOpenQuickFilter?()
                return
            }
            if chars == "y" {
                onOpenQuickLook?()
                return
            }
        }

        switch event.keyCode {
        case 53: // Esc
            onClearQuickFilter?()
        case 99: // F3
            onOpenLister?()
        case 48: // Tab / Shift+Tab
            if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                onSwitchPanel?()
            } else {
                super.keyDown(with: event)
            }
        case 49: // Space / Shift+Space
            if flags.contains(.shift) {
                onOpenQuickLook?()
            } else {
                onToggleSelectAndMoveDown?()
            }
        case 114: // Insert
            onToggleSelectAndMoveDown?()
        case 36, 76: // Return / Enter
            onOpenSelectedRow?()
        case 51: // Backspace
            if flags.contains(.command) {
                onDelete?(false)
            } else {
                onGoUp?()
            }
        case 117: // Forward Delete
            onDelete?(flags.contains(.shift))
        case 96: // F5
            onCopy?()
        case 97: // F6
            if flags.contains(.shift) {
                onStartInlineRename?()
            } else {
                onMove?()
            }
        case 98: // F7
            onCreateDirectory?()
        case 100: // F8
            onDelete?(flags.contains(.shift))
        case 69: // NumPad +
            onRequestMaskSelect?(true)
        case 78: // NumPad -
            onRequestMaskSelect?(false)
        case 67: // NumPad *
            onInvertSelection?()
        default:
            if event.characters == "+" {
                onRequestMaskSelect?(true)
            } else if event.characters == "-" {
                onRequestMaskSelect?(false)
            } else if event.characters == "*" {
                onInvertSelection?()
            } else if !flags.contains(.command), !flags.contains(.control), !flags.contains(.option),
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
