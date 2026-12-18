import AppKit
import CoreModels
import UniformTypeIdentifiers

/// Кэш системных иконок с готовым размером без клонирования на каждый кадр таблицы.
@MainActor
final class FileIconCache {
    private struct ScaledKey: Hashable {
        let category: String
        let pixelSize: Int
    }

    static let shared = FileIconCache()

    private var byExtension: [String: NSImage] = [:]
    private var byAppPath: [String: NSImage] = [:]
    private var scaledCache: [ScaledKey: NSImage] = [:]
    private var folderIcon: NSImage?
    private var symlinkBadgeIcon: NSImage?

    func icon(for item: FileItem, size: CGFloat) -> NSImage {
        let pixelSize = max(1, Int(size.rounded()))
        let category: String
        if item.isParentEntry || (item.isDirectory && item.fileExtension != "app") {
            category = "__folder__"
        } else if item.fileExtension == "app", case .local(let url) = item.location {
            category = url.path.hasPrefix("/Volumes/") ? "__app_volume__" : "app:\(url.path)"
        } else if item.isSymlink {
            category = "__symlink__"
        } else {
            let ext = item.fileExtension.isEmpty ? "__plain__" : item.fileExtension.lowercased()
            category = "ext:\(ext)"
        }

        let key = ScaledKey(category: category, pixelSize: pixelSize)
        if let cachedScaled = scaledCache[key] {
            return cachedScaled
        }

        let base = resolveBaseImage(for: item)
        let scaled = base.copy() as? NSImage ?? base
        scaled.size = NSSize(width: size, height: size)
        if scaledCache.count >= 512 {
            scaledCache.removeAll(keepingCapacity: true)
        }
        scaledCache[key] = scaled
        return scaled
    }

    private func resolveBaseImage(for item: FileItem) -> NSImage {
        if item.isParentEntry || (item.isDirectory && item.fileExtension != "app") {
            if let cached = folderIcon { return cached }
            let image = NSWorkspace.shared.icon(for: .folder)
            folderIcon = image
            return image
        }
        if item.fileExtension == "app", case .local(let url) = item.location {
            if url.path.hasPrefix("/Volumes/") {
                return NSWorkspace.shared.icon(for: .applicationBundle)
            }
            if let cached = byAppPath[url.path] { return cached }
            let image = NSWorkspace.shared.icon(forFile: url.path)
            if byAppPath.count >= 256 {
                byAppPath.removeAll(keepingCapacity: true)
            }
            byAppPath[url.path] = image
            return image
        }
        if item.isSymlink {
            if let cached = symlinkBadgeIcon { return cached }
            let image = NSWorkspace.shared.icon(for: .symbolicLink)
            symlinkBadgeIcon = image
            return image
        }
        let extKey = item.fileExtension.isEmpty ? "__plain__" : item.fileExtension.lowercased()
        if let cached = byExtension[extKey] { return cached }
        let image: NSImage
        if !item.fileExtension.isEmpty, let utType = UTType(filenameExtension: item.fileExtension) {
            image = NSWorkspace.shared.icon(for: utType)
        } else {
            image = NSWorkspace.shared.icon(for: .data)
        }
        if byExtension.count >= 256 {
            byExtension.removeAll(keepingCapacity: true)
        }
        byExtension[extKey] = image
        return image
    }
}

/// Кастомный `NSTableView` с двухпанельными горячими клавишами.
final class CommanderTableView: NSTableView {
    var rightClickMode: RightClickMode = .contextMenu
    var navigationShortcuts: NavigationShortcuts = .defaults
    var onSwitchPanel: (() -> Void)?
    var onCycleTab: ((Int) -> Void)?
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
