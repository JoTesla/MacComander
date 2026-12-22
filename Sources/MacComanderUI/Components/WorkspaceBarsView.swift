import CoreFileSystem
import CoreModels
import SwiftUI

/// Верхняя панель инструментов MacComander.
public struct TopToolbarView: View {
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var toolbarConfig: ToolbarConfigurationStore
    @Binding var interfaceScale: InterfaceScale
    let bottomPanel: BottomPanelCoordinator?
    let showToolbarButtonLabels: Bool
    let handlers: ToolbarActionHandlers
    let onCustomizeToolbar: () -> Void
    @StateObject private var deckZState = DeckExpandZIndexState()

    public init(
        workspace: WorkspaceViewModel,
        bottomPanel: BottomPanelCoordinator? = nil,
        interfaceScale: Binding<InterfaceScale>,
        showToolbarButtonLabels: Bool = true,
        toolbarConfig: ToolbarConfigurationStore? = nil,
        onMultiRename: @escaping () -> Void = {},
        onCompare: @escaping () -> Void = {},
        onSyncDirs: @escaping () -> Void = {},
        onChecksums: @escaping () -> Void = {},
        onDiskAnalyzer: @escaping () -> Void = {},
        onRemoteConnections: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onToggleTerminal: (() -> Void)? = nil,
        onCustomizeToolbar: @escaping () -> Void = {}
    ) {
        self.workspace = workspace
        self.bottomPanel = bottomPanel
        self.toolbarConfig = toolbarConfig ?? ToolbarConfigurationStore.ephemeralDefault
        self._interfaceScale = interfaceScale
        self.showToolbarButtonLabels = showToolbarButtonLabels
        self.handlers = ToolbarActionHandlers(
            onMultiRename: onMultiRename,
            onCompare: onCompare,
            onSyncDirs: onSyncDirs,
            onChecksums: onChecksums,
            onDiskAnalyzer: onDiskAnalyzer,
            onRemoteConnections: onRemoteConnections,
            onOpenSettings: onOpenSettings,
            onToggleTerminal: onToggleTerminal
        )
        self.onCustomizeToolbar = onCustomizeToolbar
    }

    public var body: some View {
        let controlH = ToolbarMetrics.scaleControlHeight(showLabel: showToolbarButtonLabels, scale: interfaceScale)
        GeometryReader { proxy in
            let rightMode = resolveRightMode(innerWidth: proxy.size.width)
            HStack(spacing: ToolbarMetrics.sectionSpacing) {
                ToolbarVolumesSection(
                    volumes: workspace.volumes,
                    interfaceScale: interfaceScale,
                    showLabel: showToolbarButtonLabels,
                    onUnmountVolume: { workspace.unmountVolume($0) },
                    onConnectNetworkDrive: handlers.onRemoteConnections
                ) { url in
                    workspace.navigateActivePane(to: url)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .layoutPriority(0)

                if !toolbarConfig.enabledItems.isEmpty {
                    ToolbarActionsReactiveHost(
                        workspace: workspace,
                        bottomPanel: bottomPanel,
                        items: toolbarConfig.enabledItems,
                        showLabel: showToolbarButtonLabels,
                        handlers: handlers
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
                    .zIndex(1)
                }

                rightControls(for: rightMode)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
                    .zIndex(20)
            }
            .frame(width: proxy.size.width, height: controlH, alignment: .center)
        }
        .frame(height: controlH)
        .padding(.horizontal, ToolbarMetrics.toolbarHorizontalPadding)
        .padding(.vertical, showToolbarButtonLabels ? 6 : 7)
        .surfaceCard(isActive: false)
        .contextMenu {
            Button(L10n.t("toolbar.customize", "Настроить тулбар…"), action: onCustomizeToolbar)
        }
    }

    private func resolveRightMode(innerWidth: CGFloat) -> ToolbarRightControlsMode {
        let items = ToolbarVolumeItem.buildItems(volumes: workspace.volumes, includeConnectDrive: true)
        let textFont = max(11, CGFloat(interfaceScale.fontSize - 1))
        let spacing = CGFloat(max(0, items.count - 1)) * ToolbarVolumesLayoutPlanner.itemSpacing
        let fullVolumesW = items.reduce(CGFloat(0)) { total, item in
            total + ToolbarVolumesLayoutPlanner.estimatedFullWidth(
                title: item.title, hasInlineEject: item.hasInlineEject, textFontSize: textFont
            )
        } + spacing
        let m = ToolbarMetrics(scale: interfaceScale)
        let compactVolumesW = CGFloat(items.count) * m.compactVolumeWidth + spacing
        let actionsW = ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(
            items: toolbarConfig.enabledItems,
            showLabel: showToolbarButtonLabels,
            scale: interfaceScale
        )
        return ToolbarAdaptiveLayoutPlanner.mode(
            innerWidth: innerWidth,
            fullVolumesWidth: fullVolumesW,
            compactVolumesWidth: compactVolumesW,
            actionsWidth: actionsW,
            showLabel: showToolbarButtonLabels,
            scale: interfaceScale
        )
    }

    @ViewBuilder
    private func rightControls(for mode: ToolbarRightControlsMode) -> some View {
        switch mode {
        case .expanded:
            HStack(spacing: ToolbarMetrics.sectionSpacing) {
                ActivePaneViewModeToolbarHost(pane: workspace.activePane, showLabel: showToolbarButtonLabels)
                ToolbarScaleControl(interfaceScale: $interfaceScale, showLabel: showToolbarButtonLabels)
            }
        case .deck:
            HStack(spacing: ToolbarMetrics.sectionSpacing) {
                ActivePaneViewModeDeckHost(
                    pane: workspace.activePane,
                    showLabel: showToolbarButtonLabels,
                    onExpandedChange: { deckZState.isViewModeExpanded = $0 }
                )
                .zIndex(deckZState.isViewModeExpanded ? 30 : 10)

                ToolbarDeckFanControl(
                    items: InterfaceScale.allCases.map {
                        ToolbarDeckItem(
                            value: $0,
                            title: $0.compactLabel,
                            shortSymbol: $0.shortSymbol,
                            systemImage: nil,
                            tooltip: L10n.f("scale.tooltip", "Масштаб: %@ (Cmd + / Cmd - / Cmd 0)", $0.displayName)
                        )
                    },
                    selectedValue: interfaceScale,
                    showLabel: showToolbarButtonLabels,
                    onExpandedChange: { deckZState.isScaleExpanded = $0 },
                    onSelect: { interfaceScale = $0 }
                )
                .zIndex(deckZState.isScaleExpanded ? 30 : 5)
            }
        case .toolboxMenu:
            ActivePaneToolboxMenuHost(
                pane: workspace.activePane,
                interfaceScale: $interfaceScale,
                showLabel: showToolbarButtonLabels
            )
        }
    }
}

/// Подписчик на активную панель для реактивного обновления состояния кнопок вида.
@MainActor
private final class DeckExpandZIndexState: ObservableObject {
    @Published var isViewModeExpanded = false
    @Published var isScaleExpanded = false
}

/// Строка состояния панели со счётчиком выделения и свободным местом на диске.
public struct PaneStatusBarView: View {
    @ObservedObject var pane: FilePaneViewModel
    let scale: InterfaceScale
    @Environment(\.appTheme) private var appTheme

    public var body: some View {
        HStack(spacing: 8) {
            let selectedSize = L10n.formatBytes(pane.selectedBytes)
            Text(L10n.f("status_bar.selected", "Выбрано %d из %d файлов (%@)", pane.selectedCount, pane.totalFileCount, selectedSize))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 0, alignment: .leading)
            Spacer(minLength: 4)
            if !pane.statusMessage.isEmpty {
                Text(pane.statusMessage)
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 0)
                Spacer(minLength: 4)
            }
            let free = L10n.formatBytes(pane.diskSpace.availableBytes)
            let total = L10n.formatBytes(pane.diskSpace.totalBytes)
            Text(L10n.f("status_bar.free", "Свободно: %@ из %@", free, total))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 0, alignment: .trailing)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .font(.system(size: max(10, scale.fontSize - 2)).monospacedDigit())
        .foregroundStyle(appTheme.resolvedSecondaryText)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
