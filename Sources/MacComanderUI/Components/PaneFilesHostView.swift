import CoreModels
import SwiftUI

/// Переключает представление файлов вкладки между Таблицей (`.table`), Списком (`.brief`) и Папками (`.icons`).
struct PaneFilesHostView: View {
    @ObservedObject var pane: FilePaneViewModel
    let scale: InterfaceScale
    let isActivePanel: Bool
    let focusToken: UInt64
    let theme: AppColorTheme
    let rightClickMode: RightClickMode
    var navigationShortcuts: NavigationShortcuts = .defaults
    var goUpOnBackspace: Bool = false
    let iconsViewSize: Int
    let briefColumnWidth: Int
    let onSwitchPanel: () -> Void
    let onActivatePanel: () -> Void
    let onSyncFirstResponder: () -> Void
    let onToggleHidden: () -> Void
    let onRequestMaskDialog: (Bool) -> Void
    let onCopy: () -> Void
    let onMove: () -> Void
    let onCreateDirectory: () -> Void
    let onDelete: (Bool) -> Void
    let onRenameItem: (FileItem, String) -> Bool
    let onDropURLs: ([URL], URL, Bool) -> Void
    let onOpenLister: () -> Void
    let onEditFile: () -> Void
    let onOpenQuickLook: () -> Void
    let onCursorChanged: (FileItem?) -> Void

    var body: some View {
        Group {
            if pane.activeViewMode == .table {
                FileTableViewRepresentable(
                    pane: pane,
                    scale: scale,
                    isActivePanel: isActivePanel,
                    focusToken: focusToken,
                    theme: theme,
                    rightClickMode: rightClickMode,
                    navigationShortcuts: navigationShortcuts,
                    goUpOnBackspace: goUpOnBackspace,
                    onSwitchPanel: onSwitchPanel,
                    onActivatePanel: onSyncFirstResponder,
                    onToggleHidden: onToggleHidden,
                    onRequestMaskDialog: onRequestMaskDialog,
                    onCopy: onCopy,
                    onMove: onMove,
                    onCreateDirectory: onCreateDirectory,
                    onDelete: onDelete,
                    onRenameItem: onRenameItem,
                    onDropURLs: onDropURLs,
                    onOpenLister: onOpenLister,
                    onEditFile: onEditFile,
                    onOpenQuickLook: onOpenQuickLook,
                    onCursorChanged: onCursorChanged
                )
            } else {
                FileCollectionViewRepresentable(
                    pane: pane,
                    viewMode: pane.activeViewMode,
                    scale: scale,
                    iconsSize: iconsViewSize,
                    briefColumnWidth: briefColumnWidth,
                    isActivePanel: isActivePanel,
                    focusToken: focusToken,
                    theme: theme,
                    rightClickMode: rightClickMode,
                    navigationShortcuts: navigationShortcuts,
                    goUpOnBackspace: goUpOnBackspace,
                    onSwitchPanel: onSwitchPanel,
                    onActivatePanel: onActivatePanel,
                    onSyncFirstResponder: onSyncFirstResponder,
                    onToggleHidden: onToggleHidden,
                    onRequestMaskDialog: onRequestMaskDialog,
                    onCopy: onCopy,
                    onMove: onMove,
                    onCreateDirectory: onCreateDirectory,
                    onDelete: onDelete,
                    onOpenLister: onOpenLister,
                    onEditFile: onEditFile,
                    onOpenQuickLook: onOpenQuickLook,
                    onDropURLs: onDropURLs,
                    onCursorChanged: onCursorChanged
                )
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            PaneLoadingOverlayView(pane: pane)
        }
    }
}
