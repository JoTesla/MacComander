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
    public let onToggleTerminal: (() -> Void)?

    public init(
        onMultiRename: @escaping () -> Void = {},
        onCompare: @escaping () -> Void = {},
        onSyncDirs: @escaping () -> Void = {},
        onChecksums: @escaping () -> Void = {},
        onDiskAnalyzer: @escaping () -> Void = {},
        onRemoteConnections: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onToggleTerminal: (() -> Void)? = nil
    ) {
        self.onMultiRename = onMultiRename
        self.onCompare = onCompare
        self.onSyncDirs = onSyncDirs
        self.onChecksums = onChecksums
        self.onDiskAnalyzer = onDiskAnalyzer
        self.onRemoteConnections = onRemoteConnections
        self.onOpenSettings = onOpenSettings
        self.onToggleTerminal = onToggleTerminal
    }
}

/// Реактивная обёртка над `ToolbarActionsStripView`, отслеживающая активные вкладки нижней панели.
struct ToolbarActionsReactiveHost: View {
    @ObservedObject var workspace: WorkspaceViewModel
    let bottomPanel: BottomPanelCoordinator?
    let items: [ToolbarItemID]
    let showLabel: Bool
    let handlers: ToolbarActionHandlers

    var body: some View {
        if let bottomPanel {
            ObservedBottomPanelToolbarActions(
                workspace: workspace,
                bottomPanel: bottomPanel,
                items: items,
                showLabel: showLabel,
                handlers: handlers
            )
        } else {
            ToolbarActionsStripView(
                workspace: workspace,
                bottomPanel: nil,
                items: items,
                showLabel: showLabel,
                handlers: handlers
            )
        }
    }
}

private struct ObservedBottomPanelToolbarActions: View {
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var bottomPanel: BottomPanelCoordinator
    let items: [ToolbarItemID]
    let showLabel: Bool
    let handlers: ToolbarActionHandlers

    var body: some View {
        ToolbarActionsStripView(
            workspace: workspace,
            bottomPanel: bottomPanel,
            items: items,
            showLabel: showLabel,
            handlers: handlers
        )
    }
}

/// Единый фабричный компонент рендера кнопок тулбара строго по массиву `ToolbarItemID`.
public struct ToolbarActionsStripView: View {
    @ObservedObject var workspace: WorkspaceViewModel
    let bottomPanel: BottomPanelCoordinator?
    let items: [ToolbarItemID]
    let showLabel: Bool
    let handlers: ToolbarActionHandlers

    public init(
        workspace: WorkspaceViewModel,
        bottomPanel: BottomPanelCoordinator? = nil,
        items: [ToolbarItemID],
        showLabel: Bool,
        handlers: ToolbarActionHandlers
    ) {
        self.workspace = workspace
        self.bottomPanel = bottomPanel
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
            if let bottomPanel { return bottomPanel.isVisible && bottomPanel.isTerminalTabActive }
            return workspace.showTerminal
        case .diskAnalyzer:
            if let bottomPanel { return bottomPanel.isVisible && bottomPanel.isDiskAnalyzerTabActive }
            return false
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
            if let onToggleTerminal = handlers.onToggleTerminal {
                onToggleTerminal()
            } else {
                workspace.toggleTerminal()
            }
        case .settings:
            handlers.onOpenSettings()
        }
    }
}
