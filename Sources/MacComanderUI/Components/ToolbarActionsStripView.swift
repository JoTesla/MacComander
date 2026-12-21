import CoreModels
import SwiftUI

/// Набор обработчиков внешних действий кнопок верхнего тулбара.
public struct ToolbarActionHandlers {
    public let onMultiRename: () -> Void
    public let onCompare: () -> Void
    public let onSyncDirs: () -> Void
    public let onChecksums: () -> Void
    public let onDiskAnalyzer: () -> Void
    public let onRemoteConnections: () -> Void
    public let onOpenSettings: () -> Void

    public init(
        onMultiRename: @escaping () -> Void = {},
        onCompare: @escaping () -> Void = {},
        onSyncDirs: @escaping () -> Void = {},
        onChecksums: @escaping () -> Void = {},
        onDiskAnalyzer: @escaping () -> Void = {},
        onRemoteConnections: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.onMultiRename = onMultiRename
        self.onCompare = onCompare
        self.onSyncDirs = onSyncDirs
        self.onChecksums = onChecksums
        self.onDiskAnalyzer = onDiskAnalyzer
        self.onRemoteConnections = onRemoteConnections
        self.onOpenSettings = onOpenSettings
    }
}

/// Единый фабричный компонент рендера кнопок тулбара строго по массиву `ToolbarItemID`.
public struct ToolbarActionsStripView: View {
    @ObservedObject var workspace: WorkspaceViewModel
    let items: [ToolbarItemID]
    let showLabel: Bool
    let handlers: ToolbarActionHandlers

    public init(
        workspace: WorkspaceViewModel,
        items: [ToolbarItemID],
        showLabel: Bool,
        handlers: ToolbarActionHandlers
    ) {
        self.workspace = workspace
        self.items = items
        self.showLabel = showLabel
        self.handlers = handlers
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let active = isItemActive(item)
                ToolbarActionButton(
                    title: item.title,
                    systemImage: active ? item.activeSymbolName : item.symbolName,
                    tooltip: item.tooltip,
                    showLabel: showLabel,
                    isActive: active
                ) {
                    performAction(for: item)
                }
            }
        }
    }

    private func isItemActive(_ item: ToolbarItemID) -> Bool {
        switch item {
        case .showHidden:
            return workspace.activePane.showHiddenFiles
        case .autoFolderSizes:
            return workspace.autoCalculateFolderSizes
        case .search:
            return workspace.isSearchPresented
        case .terminal:
            return workspace.showTerminal
        default:
            return false
        }
    }

    private func performAction(for item: ToolbarItemID) {
        switch item {
        case .showHidden:
            workspace.toggleHiddenFiles()
        case .syncPanels:
            workspace.equalizePanels()
        case .folderSizes:
            workspace.activePane.calculateSizesForAllDirectories()
        case .autoFolderSizes:
            workspace.toggleAutoFolderSizes()
        case .multiRename:
            handlers.onMultiRename()
        case .compareFiles:
            handlers.onCompare()
        case .syncDirs:
            handlers.onSyncDirs()
        case .checksums:
            handlers.onChecksums()
        case .diskAnalyzer:
            handlers.onDiskAnalyzer()
        case .network:
            handlers.onRemoteConnections()
        case .search:
            workspace.openSearch()
        case .terminal:
            workspace.toggleTerminal()
        case .settings:
            handlers.onOpenSettings()
        }
    }
}
