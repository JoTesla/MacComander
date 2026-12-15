import CoreModels
import SwiftUI

/// Централизованный модификатор листов инструментов (`Lister`, `Search`, `MultiRename`, операции).
struct WorkspaceToolSheetsModifier: ViewModifier {
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var tools: ToolsCoordinator
    @ObservedObject var operations: OperationsCoordinator
    let activeTheme: AppColorTheme

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $workspace.isSearchPresented) {
                AdvancedSearchSheetView(targetPane: workspace.activePane)
                    .macComanderSheetStyle(activeTheme)
            }
            .sheet(isPresented: $tools.isListerPresented) {
                ListerContentView(
                    targetURL: tools.listerTargetURL,
                    isStandaloneSheet: true,
                    onClose: { tools.closeLister() }
                )
                .macComanderSheetStyle(activeTheme)
            }
            .sheet(isPresented: $tools.isMultiRenamePresented) {
                MultiRenameSheetView(
                    items: tools.multiRenameItems,
                    tools: tools,
                    onReload: {
                        workspace.activePane.reload(preservingSelection: false)
                    }
                )
                .macComanderSheetStyle(activeTheme)
            }
            .sheet(isPresented: $tools.isComparePresented) {
                if let pair = tools.comparePair {
                    CompareFilesSheetView(leftURL: pair.left, rightURL: pair.right)
                        .macComanderSheetStyle(activeTheme)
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
                    .macComanderSheetStyle(activeTheme)
                }
            }
            .sheet(isPresented: $tools.isChecksumPresented) {
                if let payload = tools.checksumPayload {
                    ChecksumSheetView(urls: payload.urls, baseDirectory: payload.baseDirectory)
                        .macComanderSheetStyle(activeTheme)
                }
            }
            .sheet(isPresented: $tools.isRemoteConnectionsPresented) {
                RemoteConnectionsSheetView(
                    targetPane: workspace.activePane,
                    onVolumesChanged: { workspace.refreshVolumes() },
                    onClose: { tools.closeRemoteConnections() }
                )
                .macComanderSheetStyle(activeTheme)
            }
            .sheet(
                isPresented: Binding(
                    get: { operations.activeDialog != nil },
                    set: { if !$0 { operations.dismissDialog() } }
                )
            ) {
                if let dialog = operations.activeDialog {
                    OperationDialogsView(coordinator: operations, dialog: dialog)
                        .macComanderSheetStyle(activeTheme)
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
                        .macComanderSheetStyle(activeTheme)
                }
            }
    }
}

extension View {
    func workspaceToolSheets(
        workspace: WorkspaceViewModel,
        tools: ToolsCoordinator,
        operations: OperationsCoordinator,
        activeTheme: AppColorTheme
    ) -> some View {
        modifier(
            WorkspaceToolSheetsModifier(
                workspace: workspace,
                tools: tools,
                operations: operations,
                activeTheme: activeTheme
            )
        )
    }
}
