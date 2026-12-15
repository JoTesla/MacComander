import AppKit
import CoreModels
import UniformTypeIdentifiers

/// Кэш системных иконок для плавного скролла больших списков файлов.
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()

    private var byExtension: [String: NSImage] = [:]
    private var byAppPath: [String: NSImage] = [:]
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
            if url.path.hasPrefix("/Volumes/") {
                base = NSWorkspace.shared.icon(for: .applicationBundle)
            } else if let cached = byAppPath[url.path] {
                base = cached
            } else {
                let image = NSWorkspace.shared.icon(forFile: url.path)
                byAppPath[url.path] = image
                base = image
            }
        } else if item.isSymlink {
            if let cached = symlinkBadgeIcon {
                base = cached
            } else {
                let image = NSWorkspace.shared.icon(for: .symbolicLink)
                symlinkBadgeIcon = image
                base = image
            }
        } else {
            let extKey = item.fileExtension.isEmpty ? "__plain__" : item.fileExtension.lowercased()
            if let cached = byExtension[extKey] {
                base = cached
            } else {
                let image: NSImage
                if !item.fileExtension.isEmpty, let utType = UTType(filenameExtension: item.fileExtension) {
                    image = NSWorkspace.shared.icon(for: utType)
                } else {
                    image = NSWorkspace.shared.icon(for: .data)
                }
                byExtension[extKey] = image
                base = image
            }
        }

        let copy = base.copy() as? NSImage ?? base
        copy.size = NSSize(width: size, height: size)
        return copy
    }
}

/// Кастомный `NSTableView` с двухпанельными горячими клавишами.
final class CommanderTableView: NSTableView {
    var rightClickMode: RightClickMode = .contextMenu
    var navigationShortcuts: NavigationShortcuts = .defaults
    var onSwitchPanel: (() -> Void)?
    var onToggleSelectCurrent: (() -> Void)?
    var onToggleSelectAndMoveDown: (() -> Void)?
    var onShiftSelectToRow: ((Int) -> Void)?
    var onCmdClickRow: ((Int) -> Void)?
    var onClearShiftAnchor: (() -> Void)?
    var onRightClickSelectRow: ((Int, Bool?) -> Bool?)?
    var contextMenuProvider: ((Int?) -> NSMenu?)?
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

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if !handleMouseDown(event) { super.mouseDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        handleContextMenu(for: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        if !handleRightMouseDown(event) { super.rightMouseDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, handleNavigationKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClearQuickFilter?()
    }

    override func keyDown(with event: NSEvent) {
        if !handleTableKeyDown(event) { super.keyDown(with: event) }
    }
}
