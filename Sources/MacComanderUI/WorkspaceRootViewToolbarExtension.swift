import CoreModels
import SwiftUI

extension WorkspaceRootView {
    func topToolbarView() -> some View {
        TopToolbarView(
            workspace: workspace,
            interfaceScale: $interfaceScale,
            showToolbarButtonLabels: settings.showToolbarButtonLabels,
            toolbarConfig: settings.toolbarConfig,
            onMultiRename: {
                tools.openMultiRename(items: selectedOrCursorItems(in: workspace.activePane))
            },
            onCompare: {
                if let message = tools.openCompare(
                    activePane: workspace.activePane,
                    leftPane: workspace.leftPane,
                    rightPane: workspace.rightPane
                ) {
                    workspace.postNotification(message)
                }
            },
            onSyncDirs: {
                tools.openSyncDirs(
                    leftURL: workspace.leftPane.currentURL,
                    rightURL: workspace.rightPane.currentURL
                )
            },
            onChecksums: {
                tools.openChecksums(
                    items: selectedOrCursorItems(in: workspace.activePane),
                    directory: workspace.activePane.currentURL
                )
            },
            onDiskAnalyzer: {
                tools.openDiskAnalyzer(rootURL: workspace.activePane.currentURL)
                openWindow(id: DiskAnalyzerViewModel.windowID)
            },
            onRemoteConnections: {
                tools.openRemoteConnections()
            },
            onOpenSettings: {
                openWindow(id: SettingsWindowPersistence.windowID)
            },
            onCustomizeToolbar: {
                settings.pendingSettingsTabSelection = "toolbar"
                openWindow(id: SettingsWindowPersistence.windowID)
            }
        )
    }
}
