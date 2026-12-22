import AppKit
import CoreModels

/// Набор действий файловой панели для контекстного меню и клавиатурных команд.
public struct FilePaneActionCallbacks {
    public let onOpenLister: () -> Void
    public let onEditFile: () -> Void
    public let onOpenQuickLook: () -> Void
    public let onCopy: () -> Void
    public let onMove: () -> Void
    public let onCreateDirectory: () -> Void
    public let onDelete: (Bool) -> Void
    public let onStartInlineRename: (() -> Void)?

    public init(
        onOpenLister: @escaping () -> Void,
        onEditFile: @escaping () -> Void,
        onOpenQuickLook: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onMove: @escaping () -> Void,
        onCreateDirectory: @escaping () -> Void,
        onDelete: @escaping (Bool) -> Void,
        onStartInlineRename: (() -> Void)? = nil
    ) {
        self.onOpenLister = onOpenLister
        self.onEditFile = onEditFile
        self.onOpenQuickLook = onOpenQuickLook
        self.onCopy = onCopy
        self.onMove = onMove
        self.onCreateDirectory = onCreateDirectory
        self.onDelete = onDelete
        self.onStartInlineRename = onStartInlineRename
    }
}

@MainActor
private final class FileContextMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(handleSelection), keyEquivalent: keyEquivalent)
        self.target = self
    }

    convenience init(title: String, actionBlock: @escaping () -> Void) {
        self.init(title: title, keyEquivalent: "", handler: actionBlock)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleSelection() {
        handler()
    }
}

/// Строитель контекстного меню файлов и папок в панелях MacComander.
@MainActor
public enum FileContextMenuBuilder {
    public static func makeMenu(
        pane: FilePaneViewModel,
        targetRow: Int?,
        callbacks: FilePaneActionCallbacks
    ) -> NSMenu {
        let menu = NSMenu()
        if let row = targetRow,
           pane.visibleItems.indices.contains(row),
           !pane.visibleItems[row].isParentEntry {
            let item = pane.visibleItems[row]
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.open", "Открыть")) { pane.openItem(item) })
            if item.isDirectory, case .local(let url) = item.location, pane.isPackageChecker(url) {
                menu.addItem(FileContextMenuItem(title: L10n.t("ctx.show_package", "Показать содержимое пакета")) {
                    _ = pane.navigate(to: url)
                })
            }
            if !item.isDirectory {
                menu.addItem(FileContextMenuItem(title: L10n.t("ctx.view", "Просмотр (F3)")) {
                    pane.cursorID = item.id
                    callbacks.onOpenLister()
                })
                if case .local = item.location {
                    menu.addItem(FileContextMenuItem(title: L10n.t("ctx.edit", "Правка (F4)")) {
                        pane.cursorID = item.id
                        callbacks.onEditFile()
                    })
                }
            }
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.quick_look", "Быстрый просмотр (Quick Look)"), actionBlock: callbacks.onOpenQuickLook))
            menu.addItem(.separator())
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.copy", "Копировать (F5)"), actionBlock: callbacks.onCopy))
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.move", "Переместить (F6)"), actionBlock: callbacks.onMove))
            if let rename = callbacks.onStartInlineRename {
                menu.addItem(FileContextMenuItem(title: L10n.t("ctx.rename", "Переименовать (Shift+F6)"), actionBlock: rename))
            }
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.delete_trash", "Удалить в корзину (F8)")) { callbacks.onDelete(false) })
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.delete_permanent", "Удалить безвозвратно (Shift+F8)")) { callbacks.onDelete(true) })
            menu.addItem(.separator())
            let isSelected = pane.selectedIDs.contains(item.id)
            menu.addItem(FileContextMenuItem(title: isSelected ? L10n.t("ctx.deselect", "Снять выделение") : L10n.t("ctx.select", "Выделить")) {
                pane.toggleSelection(for: item)
            })
            if case .local(let url) = item.location {
                menu.addItem(FileContextMenuItem(title: L10n.t("ctx.reveal_finder", "Показать в Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                })
                menu.addItem(FileContextMenuItem(title: L10n.t("ctx.copy_path", "Копировать путь")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path, forType: .string)
                })
            }
        } else {
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.new_folder", "Новая папка (F7)"), actionBlock: callbacks.onCreateDirectory))
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.select_all", "Выделить всё (Cmd+A)")) { pane.selectAll() })
            menu.addItem(.separator())
            menu.addItem(FileContextMenuItem(title: L10n.t("ctx.reveal_finder", "Показать в Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([pane.currentURL])
            })
        }
        return menu
    }
}

/// Обработчик правой кнопки мыши в режиме выделения (короткий клик/протяжка — выделение, удержание — меню).
@MainActor
public enum RightClickSelectionTracker {
    public static func trackSelection(
        in view: NSView,
        initialEvent: NSEvent,
        startIndex: Int,
        indexAtWindowPoint: (NSPoint) -> Int?,
        applySelection: (Int, Bool?) -> Bool?,
        contextMenuForIndex: (Int?) -> NSMenu?
    ) {
        guard let window = view.window else { return }
        guard let paintedState = applySelection(startIndex, nil) else {
            if let menu = contextMenuForIndex(startIndex) {
                NSMenu.popUpContextMenu(menu, with: initialEvent, for: view)
            }
            return
        }

        let longPressDeadline = Date().addingTimeInterval(0.40)
        var lastIndex = startIndex
        var hasDragged = false

        while true {
            let untilDate = hasDragged ? Date.distantFuture : longPressDeadline
            guard let nextEvent = window.nextEvent(
                matching: [.rightMouseDragged, .rightMouseUp],
                until: untilDate,
                inMode: .eventTracking,
                dequeue: true
            ) else {
                _ = applySelection(startIndex, !paintedState)
                if let menu = contextMenuForIndex(startIndex) {
                    NSMenu.popUpContextMenu(menu, with: initialEvent, for: view)
                }
                return
            }

            switch nextEvent.type {
            case .rightMouseDragged:
                if let currentIndex = indexAtWindowPoint(nextEvent.locationInWindow), currentIndex != lastIndex {
                    hasDragged = true
                    let range = lastIndex <= currentIndex ? (lastIndex...currentIndex) : (currentIndex...lastIndex)
                    for idx in range {
                        _ = applySelection(idx, paintedState)
                    }
                    lastIndex = currentIndex
                }
            case .rightMouseUp:
                return
            default:
                break
            }
        }
    }
}
