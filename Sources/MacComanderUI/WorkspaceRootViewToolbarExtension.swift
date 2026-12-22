import CoreModels
import SwiftUI

extension WorkspaceRootView {
    func topToolbarView() -> some View {
        TopToolbarView(
            workspace: workspace,
            bottomPanel: tools.bottomPanel,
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
                if settings.diskAnalyzerDisplayMode == .bottomPanel {
                    tools.diskAnalyzer.isSeparateWindowPresented = false
                    dismissWindow(id: DiskAnalyzerViewModel.windowID)
                    tools.bottomPanel.openOrToggleDiskAnalyzer(
                        syncURL: workspace.activePane.currentURL,
                        currentScanRoot: tools.diskAnalyzer.scanRootURL,
                        hasLoadedContent: tools.diskAnalyzer.currentNode != nil || tools.diskAnalyzer.isScanning
                    ) { url in
                        tools.openDiskAnalyzer(rootURL: url)
                    }
                    workspace.showTerminal = tools.bottomPanel.isVisible
                } else {
                    tools.bottomPanel.closeDiskAnalyzerTab()
                    workspace.showTerminal = tools.bottomPanel.isVisible
                    tools.openDiskAnalyzer(rootURL: workspace.activePane.currentURL)
                    openWindow(id: DiskAnalyzerViewModel.windowID)
                }
            },
            onRemoteConnections: {
                tools.openRemoteConnections()
            },
            onOpenSettings: {
                openWindow(id: SettingsWindowPersistence.windowID)
            },
            onToggleTerminal: {
                tools.bottomPanel.toggleTerminal(syncURL: workspace.activePane.currentURL)
                workspace.showTerminal = tools.bottomPanel.isVisible
            },
            onCustomizeToolbar: {
                settings.pendingSettingsTabSelection = "toolbar"
                openWindow(id: SettingsWindowPersistence.windowID)
            }
        )
    }

    func dismissSeparateAnalyzerIfEmbedded() {
        guard settings.diskAnalyzerDisplayMode == .bottomPanel else { return }
        tools.diskAnalyzer.isSeparateWindowPresented = false
        dismissWindow(id: DiskAnalyzerViewModel.windowID)
    }

    func handleDiskAnalyzerDisplayModeChange(_ newMode: DiskAnalyzerDisplayMode) {
        let transition = DiskAnalyzerViewModel.transitionForDisplayModeChange(
            to: newMode,
            isSeparateWindowPresented: tools.diskAnalyzer.isSeparateWindowPresented,
            isBottomTabOpen: tools.bottomPanel.isDiskAnalyzerOpen
        )
        if transition.dismissSeparateWindow {
            tools.diskAnalyzer.isSeparateWindowPresented = false
            dismissWindow(id: DiskAnalyzerViewModel.windowID)
        }
        if transition.closeBottomTab {
            tools.bottomPanel.closeDiskAnalyzerTab()
            workspace.showTerminal = tools.bottomPanel.isVisible
        }
        if transition.openBottomTab {
            tools.bottomPanel.openDiskAnalyzerTab(
                syncURL: tools.diskAnalyzer.scanRootURL,
                hasLoadedContent: tools.diskAnalyzer.currentNode != nil || tools.diskAnalyzer.isScanning
            ) { url in
                tools.openDiskAnalyzer(rootURL: url)
            }
            workspace.showTerminal = tools.bottomPanel.isVisible
            tools.diskAnalyzer.ensureLoadedIfIdle()
        }
        if transition.openSeparateWindow {
            if tools.diskAnalyzer.currentNode == nil && !tools.diskAnalyzer.isScanning {
                tools.openDiskAnalyzer(rootURL: workspace.activePane.currentURL)
            }
            openWindow(id: DiskAnalyzerViewModel.windowID)
        }
    }
}
