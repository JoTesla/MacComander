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

/// Корневое представление рабочего пространства MacCommander в стиле Pearcleaner.
public struct WorkspaceRootView: View {
    @Binding private var interfaceScale: InterfaceScale
    @ObservedObject private var workspace: WorkspaceViewModel
    @ObservedObject private var tools: ToolsCoordinator
    @ObservedObject private var settings: AppSettingsStore
    @StateObject private var operations = OperationsCoordinator()
    @StateObject private var maskDialog = MaskDialogState()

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
                    onMultiRename: {
                        tools.openMultiRename(items: selectedOrCursorItems(in: workspace.activePane))
                    },
                    onCompare: {
                        tools.openCompare(
                            activePane: workspace.activePane,
                            leftPane: workspace.leftPane,
                            rightPane: workspace.rightPane
                        )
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
                        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                    }
                )
                .zIndex(20)

                HSplitView {
                    panelCard(side: .left, pane: workspace.leftPane)
                        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                    panelCard(side: .right, pane: workspace.rightPane)
                        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                }

                OperationProgressBannerView(
                    store: operations.progressStore,
                    scale: interfaceScale,
                    onCancel: { operations.cancelOperation(id: $0) }
                )

                if workspace.showTerminal {
                    EmbeddedTerminalView(
                        syncURL: workspace.terminalSyncURL,
                        scale: interfaceScale,
                        onClose: { workspace.showTerminal = false }
                    )
                }

                functionKeyBar
            }
            .padding(interfaceScale.padding + 2)
        }
        .environment(\.interfaceScale, interfaceScale)
        .environment(\.appTheme, settings.activeTheme)
        .environment(\.fastTooltipDelayMs, settings.fastTooltipDelayMs)
        .onAppear {
            operations.attach(workspace: workspace)
        }
        .sheet(isPresented: $maskDialog.isPresented) {
            maskSelectionSheet
        }
        .workspaceToolSheets(workspace: workspace, tools: tools, operations: operations)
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
                .pearCard(isActive: isActive)
            )
        }
        return AnyView(VStack(spacing: 0) {
            TabBarView(
                pane: pane,
                scale: interfaceScale,
                showCloseButtons: settings.showTabCloseButtons,
                closeOnMiddleClick: settings.closeTabOnMiddleClick,
                defaultNewTabViewMode: settings.defaultPaneViewMode,
                onActivatePanel: { workspace.activatePanel(side) }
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
            if pane.isQuickFilterVisible || !pane.quickFilterText.isEmpty {
                QuickFilterBarView(pane: pane, scale: interfaceScale) {
                    workspace.requestTableFocus(for: side)
                }
                Divider()
            }
            PaneStatusBarView(pane: pane, scale: interfaceScale)
        }
        .pearCard(isActive: isActive)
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

    private var functionKeyBar: some View {
        let keys: [(String, String, () -> Void)] = [
            ("F3", "Просмотр", { tools.openLister(for: currentCursorItem(in: workspace.activePane)) }),
            ("F4", "Правка", {
                let item = currentCursorItem(in: workspace.activePane)
                if !tools.openInExternalEditor(item: item) {
                    workspace.lastNotification = "Выберите локальный файл для правки (F4)"
                }
            }),
            ("F5", "Копия", { operations.requestCopy() }),
            ("F6", "Перенос", { operations.requestMove() }),
            ("F7", "Папка", { operations.requestCreateDirectory() }),
            ("F8", "Удалить", { operations.requestDelete(permanent: false) }),
            ("F9", "Терминал", { workspace.toggleTerminal() })
        ]

        return HStack(spacing: 6) {
            ForEach(keys, id: \.0) { shortcut, title, action in
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(shortcut)
                            .font(.system(size: max(10, interfaceScale.fontSize - 1), weight: .bold))
                            .foregroundStyle(Color.accentColor)
                        Text(title)
                            .font(.system(size: max(10, interfaceScale.fontSize - 1)))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .pearCard(isActive: false)
    }

    private var maskSelectionSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(maskDialog.isSelectMode ? "Выделить по маске" : "Снять выделение по маске")
                .font(.headline)
            TextField("Например: *.txt; invoice_*", text: $maskDialog.pattern)
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
                .onSubmit(applyMaskDialog)
            HStack {
                Spacer()
                Button("Отмена") { maskDialog.isPresented = false }
                Button("Применить", action: applyMaskDialog)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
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
