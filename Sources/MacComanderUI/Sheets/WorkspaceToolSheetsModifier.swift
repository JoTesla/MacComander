import SwiftUI

/// Централизованный модификатор листов инструментов (`Lister`, `Search`, `MultiRename`, операции).
struct WorkspaceToolSheetsModifier: ViewModifier {
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var tools: ToolsCoordinator
    @ObservedObject var operations: OperationsCoordinator

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $workspace.isSearchPresented) {
                AdvancedSearchSheetView(targetPane: workspace.activePane)
            }
            .sheet(isPresented: $tools.isListerPresented) {
                ListerContentView(
                    targetURL: tools.listerTargetURL,
                    isStandaloneSheet: true,
                    onClose: { tools.closeLister() }
                )
            }
            .sheet(isPresented: $tools.isMultiRenamePresented) {
                MultiRenameSheetView(
                    items: tools.multiRenameItems,
                    tools: tools,
                    onReload: {
                        workspace.activePane.reload(preservingSelection: false)
                    }
                )
            }
            .sheet(isPresented: $tools.isComparePresented) {
                if let pair = tools.comparePair {
                    CompareFilesSheetView(leftURL: pair.left, rightURL: pair.right)
                }
            }
            .sheet(isPresented: $tools.isSyncPresented) {
                if let roots = tools.syncRoots {
                    SyncDirsSheetView(
                        leftRoot: roots.left,
                        rightRoot: roots.right,
                        onReloadBoth: {
                            workspace.leftPane.reload(preservingSelection: true)
                            workspace.rightPane.reload(preservingSelection: true)
                        }
                    )
                }
            }
            .sheet(isPresented: $tools.isChecksumPresented) {
                if let payload = tools.checksumPayload {
                    ChecksumSheetView(urls: payload.urls, baseDirectory: payload.baseDirectory)
                }
            }
            .sheet(isPresented: $tools.isRemoteConnectionsPresented) {
                RemoteConnectionsSheetView(
                    targetPane: workspace.activePane,
                    onVolumesChanged: { workspace.refreshVolumes() },
                    onClose: { tools.closeRemoteConnections() }
                )
            }
            .sheet(
                isPresented: Binding(
                    get: { operations.activeDialog != nil },
                    set: { if !$0 { operations.dismissDialog() } }
                )
            ) {
                if let dialog = operations.activeDialog {
                    OperationDialogsView(coordinator: operations, dialog: dialog)
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { operations.activeConflict != nil },
                    set: { if !$0 { operations.cancelConflict() } }
                )
            ) {
                if let conflict = operations.activeConflict {
                    ConflictResolutionSheet(coordinator: operations, conflict: conflict)
                }
            }
    }
}

extension View {
    func workspaceToolSheets(
        workspace: WorkspaceViewModel,
        tools: ToolsCoordinator,
        operations: OperationsCoordinator
    ) -> some View {
        modifier(WorkspaceToolSheetsModifier(workspace: workspace, tools: tools, operations: operations))
    }
}
