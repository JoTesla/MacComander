import CoreModels
import CoreOperations
import SwiftUI

/// Состояние диалога выделения по маске (`Num +` / `Num -`).
@MainActor
private final class MaskDialogState: ObservableObject {
    @Published var isPresented = false
    @Published var isSelectMode = true
    @Published var pattern = "*"
}

/// Корневое представление рабочего пространства MacComander.
public struct WorkspaceRootView: View {
    @Environment(\.openWindow) private var openWindow
    @Binding private var interfaceScale: InterfaceScale
    @ObservedObject private var workspace: WorkspaceViewModel
    @ObservedObject private var tools: ToolsCoordinator
    @ObservedObject private var settings: AppSettingsStore
    @StateObject private var operations = OperationsCoordinator()
    @StateObject private var maskDialog = MaskDialogState()
    @StateObject private var driveAnchors = PanelDriveMenuAnchors()

    public init(
        interfaceScale: Binding<InterfaceScale>,
        workspace: WorkspaceViewModel,
        tools: ToolsCoordinator = ToolsCoordinator(),
        settings: AppSettingsStore = AppSettingsStore()
    ) {
        self._interfaceScale = interfaceScale
        self.workspace = workspace
        self.tools = tools
        self.settings = settings
    }

    public var body: some View {
        ZStack {
            if settings.activeTheme.isAdaptiveSystemDefault {
                VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                    .ignoresSafeArea()
            } else {
                settings.activeTheme.windowBackground.swiftUIColor
                    .ignoresSafeArea()
            }

            VStack(spacing: interfaceScale.padding) {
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
                .zIndex(20)

                HSplitView {
                    panelCard(side: .left, pane: workspace.leftPane)
                        .background(PanelDriveAnchorView(side: .left, anchors: driveAnchors))
                        .frame(minWidth: 280, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                    panelCard(side: .right, pane: workspace.rightPane)
                        .background(PanelDriveAnchorView(side: .right, anchors: driveAnchors))
                        .frame(minWidth: 280, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                }

                OperationProgressBannerView(store: operations.progressStore, scale: interfaceScale, onCancel: { operations.cancelOperation(id: $0) })

                if workspace.showTerminal {
                    EmbeddedTerminalView(
                        syncURL: workspace.terminalSyncURL,
                        scale: interfaceScale,
                        isRemotePanelActive: workspace.activePane.isRemoteLocation,
                        onClose: { if workspace.showTerminal { workspace.toggleTerminal() } }
                    )
                }

                WorkspaceFunctionKeyBar(
                    scale: interfaceScale,
                    onLister: { tools.openLister(for: currentCursorItem(in: workspace.activePane)) },
                    onEdit: triggerExternalEditor,
                    onCopy: { operations.requestCopy() },
                    onMove: { operations.requestMove() },
                    onCreateDirectory: { operations.requestCreateDirectory() },
                    onDelete: { operations.requestDelete(permanent: false) },
                    onToggleTerminal: { workspace.toggleTerminal() }
                )
            }
            .padding(interfaceScale.padding + 2)
        }
        .background(WorkspaceFunctionKeyMonitor(
            onEditFile: triggerExternalEditor,
            onToggleTerminal: { workspace.toggleTerminal() },
            onCompareDirectories: triggerCompareDirectories,
            leftDriveShortcut: settings.selectLeftDriveShortcut,
            rightDriveShortcut: settings.selectRightDriveShortcut,
            onSelectDrive: { PanelDrivePickerPresenter.present(for: $0, workspace: workspace, tools: tools, anchors: driveAnchors) },
            onCycleTab: { delta in
                delta >= 0 ? workspace.activePane.selectNextTab() : workspace.activePane.selectPreviousTab()
            }
        ))
        .overlay(alignment: .bottom) {
            WorkspaceNotificationBanner(
                message: workspace.lastNotification,
                token: workspace.notificationToken
            )
            .padding(.bottom, 54)
        }
        .environment(\.interfaceScale, interfaceScale)
        .applyMacComanderTheme(settings.activeTheme, applyWindowBackground: false)
        .environment(\.fastTooltipDelayMs, settings.fastTooltipDelayMs)
        .onAppear { operations.attach(workspace: workspace); workspace.setHideDSStoreFiles(settings.hideDSStoreFiles) }
        .onChange(of: settings.hideDSStoreFiles) { _, hide in workspace.setHideDSStoreFiles(hide) }
        .sheet(isPresented: $maskDialog.isPresented) {
            MaskSelectionSheetView(
                isSelecting: maskDialog.isSelectMode,
                pattern: $maskDialog.pattern,
                onCancel: { maskDialog.isPresented = false },
                onApply: applyMaskDialog
            )
            .macComanderSheetStyle(settings.activeTheme)
        }
        .workspaceToolSheets(
            workspace: workspace,
            tools: tools,
            operations: operations,
            activeTheme: settings.activeTheme
        )
        .workspaceUpdateOverlay(updater: settings.updater, onOpenSettings: { openWindow(id: SettingsWindowPersistence.windowID) })
    }

    private func panelCard(side: PanelSide, pane: FilePaneViewModel) -> some View {
        let isActive = workspace.activePanel == side
        if tools.quickViewSide == side {
            let item = tools.quickViewTargetItem
            let url: URL? = {
                if let item, case .local(let u) = item.location { return u }
                return nil
            }()
            return AnyView(
                ListerContentView(
                    targetURL: url,
                    directoryItem: item?.isDirectory == true ? item : nil,
                    isStandaloneSheet: false,
                    onClose: { tools.closeQuickView() }
                )
                .surfaceCard(isActive: isActive)
            )
        }
        return AnyView(VStack(spacing: 0) {
            TabBarView(
                pane: pane, scale: interfaceScale,
                showCloseButtons: settings.showTabCloseButtons, showPathInTabTitle: settings.showPathInTabTitle,
                remoteProfileNames: tools.remoteProfileNames, closeOnMiddleClick: settings.closeTabOnMiddleClick,
                defaultNewTabViewMode: settings.defaultPaneViewMode, onActivatePanel: { workspace.activatePanel(side) }
            )
            Divider()
            BreadcrumbsBarView(pane: pane, scale: interfaceScale)
            Divider()
            PaneFilesHostView(
                pane: pane,
                scale: interfaceScale,
                isActivePanel: isActive,
                focusToken: workspace.panelFocusToken,
                theme: settings.activeTheme,
                rightClickMode: settings.rightClickMode,
                navigationShortcuts: settings.navigationShortcuts,
                goUpOnBackspace: settings.goUpOnBackspace,
                iconsViewSize: settings.iconsViewSize,
                briefColumnWidth: settings.briefColumnWidth,
                onSwitchPanel: { workspace.switchActivePanel() },
                onActivatePanel: { workspace.activatePanel(side) },
                onSyncFirstResponder: { workspace.syncActivePanelFromFirstResponder(side) },
                onToggleHidden: { workspace.toggleHiddenFiles() },
                onRequestMaskDialog: { isSelect in
                    workspace.activatePanel(side)
                    maskDialog.isSelectMode = isSelect
                    maskDialog.isPresented = true
                },
                onCopy: {
                    workspace.activatePanel(side)
                    operations.requestCopy()
                },
                onMove: {
                    workspace.activatePanel(side)
                    operations.requestMove()
                },
                onCreateDirectory: {
                    workspace.activatePanel(side)
                    operations.requestCreateDirectory()
                },
                onDelete: { permanent in
                    workspace.activatePanel(side)
                    operations.requestDelete(permanent: permanent)
                },
                onRenameItem: { item, newName in
                    workspace.activatePanel(side)
                    return operations.commitRename(item: item, newName: newName)
                },
                onDropURLs: { urls, destination, isCopy in
                    operations.handleDrop(urls: urls, to: destination, isCopy: isCopy)
                },
                onOpenLister: {
                    workspace.activatePanel(side)
                    tools.openLister(for: currentCursorItem(in: pane))
                },
                onEditFile: {
                    workspace.activatePanel(side)
                    triggerExternalEditor()
                },
                onOpenQuickLook: {
                    workspace.activatePanel(side)
                    let urls = selectedOrCursorURLs(in: pane)
                    tools.openQuickLook(urls: urls)
                },
                onCursorChanged: { item in
                    tools.updateQuickViewTarget(item: item, activeSide: side)
                }
            )
            Divider()
            QuickFilterBarView(pane: pane, scale: interfaceScale) {
                workspace.requestTableFocus(for: side)
            }
            PaneStatusBarView(pane: pane, scale: interfaceScale)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .surfaceCard(isActive: isActive)
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.activatePanel(side)
        })
    }

    private func currentCursorItem(in pane: FilePaneViewModel) -> FileItem? {
        guard let id = pane.cursorID else { return nil }
        return pane.visibleItems.first(where: { $0.id == id })
    }

    private func selectedOrCursorItems(in pane: FilePaneViewModel) -> [FileItem] {
        let selected = pane.visibleItems.filter { pane.selectedIDs.contains($0.id) && !$0.isParentEntry }
        return selected.isEmpty ? (currentCursorItem(in: pane).map { [$0] } ?? []) : selected
    }

    private func selectedOrCursorURLs(in pane: FilePaneViewModel) -> [URL] {
        selectedOrCursorItems(in: pane).compactMap { if case .local(let url) = $0.location, !$0.isParentEntry { return url }; return nil }
    }

    private func triggerExternalEditor() {
        let item = currentCursorItem(in: workspace.activePane)
        if !tools.openInExternalEditor(item: item) {
            workspace.postNotification("Выберите локальный файл для правки (F4)")
        }
    }

    private func triggerCompareDirectories() {
        let summary = tools.compareDirectories(leftPane: workspace.leftPane, rightPane: workspace.rightPane)
        workspace.postNotification(summary.statusMessage)
    }

    private func applyMaskDialog() {
        if maskDialog.isSelectMode {
            workspace.activePane.selectByMask(maskDialog.pattern)
        } else {
            workspace.activePane.deselectByMask(maskDialog.pattern)
        }
        maskDialog.isPresented = false
    }
}
