import CoreFileSystem
import CoreModels
import SwiftUI

/// Верхняя панель инструментов MacComander.
public struct TopToolbarView: View {
    @ObservedObject var workspace: WorkspaceViewModel
    @Binding var interfaceScale: InterfaceScale
    let showToolbarButtonLabels: Bool
    let onMultiRename: () -> Void
    let onCompare: () -> Void
    let onSyncDirs: () -> Void
    let onChecksums: () -> Void
    let onRemoteConnections: () -> Void
    let onOpenSettings: () -> Void
    @StateObject private var deckZState = DeckExpandZIndexState()

    public init(
        workspace: WorkspaceViewModel,
        interfaceScale: Binding<InterfaceScale>,
        showToolbarButtonLabels: Bool = true,
        onMultiRename: @escaping () -> Void = {},
        onCompare: @escaping () -> Void = {},
        onSyncDirs: @escaping () -> Void = {},
        onChecksums: @escaping () -> Void = {},
        onRemoteConnections: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.workspace = workspace
        self._interfaceScale = interfaceScale
        self.showToolbarButtonLabels = showToolbarButtonLabels
        self.onMultiRename = onMultiRename
        self.onCompare = onCompare
        self.onSyncDirs = onSyncDirs
        self.onChecksums = onChecksums
        self.onRemoteConnections = onRemoteConnections
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        let controlH = ToolbarMetrics.scaleControlHeight(showLabel: showToolbarButtonLabels)
        GeometryReader { proxy in
            let rightMode = resolveRightMode(innerWidth: proxy.size.width)
            HStack(spacing: ToolbarMetrics.sectionSpacing) {
                ToolbarVolumesSection(
                    volumes: workspace.volumes,
                    interfaceScale: interfaceScale,
                    showLabel: showToolbarButtonLabels,
                    onUnmountVolume: { workspace.unmountVolume($0) },
                    onConnectNetworkDrive: onRemoteConnections
                ) { url in
                    workspace.navigateActivePane(to: url)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .layoutPriority(0)

                actionsRow
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
                    .zIndex(1)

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
        let compactVolumesW = CGFloat(items.count) * ToolbarVolumesLayoutPlanner.compactItemWidth + spacing
        let actionsW = ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(showLabel: showToolbarButtonLabels)
        return ToolbarAdaptiveLayoutPlanner.mode(
            innerWidth: innerWidth,
            fullVolumesWidth: fullVolumesW,
            compactVolumesWidth: compactVolumesW,
            actionsWidth: actionsW,
            showLabel: showToolbarButtonLabels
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
                            tooltip: "Масштаб: \($0.displayName) (Cmd + / Cmd - / Cmd 0)"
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

    private var actionsRow: some View {
        HStack(spacing: 2) {
            ToolbarActionButton(
                title: "Скрытые",
                systemImage: workspace.activePane.showHiddenFiles ? "eye.fill" : "eye.slash",
                tooltip: "Скрытые файлы (Cmd+.)",
                showLabel: showToolbarButtonLabels,
                isActive: workspace.activePane.showHiddenFiles
            ) { workspace.toggleHiddenFiles() }

            ToolbarActionButton(
                title: "Уравнять",
                systemImage: "equal.square",
                tooltip: "Уравнять панели (Cmd+E)",
                showLabel: showToolbarButtonLabels
            ) { workspace.equalizePanels() }

            ToolbarActionButton(
                title: "Размеры",
                systemImage: "chart.bar.xaxis",
                tooltip: "Подсчитать размеры всех папок (Alt+Shift+Enter)",
                showLabel: showToolbarButtonLabels
            ) { workspace.activePane.calculateSizesForAllDirectories() }

            ToolbarActionButton(
                title: "Имена",
                systemImage: "pencil.and.outline",
                tooltip: "Групповое переименование (Cmd+M)",
                showLabel: showToolbarButtonLabels,
                action: onMultiRename
            )

            ToolbarActionButton(
                title: "Сравнить",
                systemImage: "rectangle.split.2x1",
                tooltip: "Сравнить каталоги (Shift+F2) или 2 файла по содержимому",
                showLabel: showToolbarButtonLabels,
                action: onCompare
            )

            ToolbarActionButton(
                title: "Синхр.",
                systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard",
                tooltip: "Синхронизация каталогов",
                showLabel: showToolbarButtonLabels,
                action: onSyncDirs
            )

            ToolbarActionButton(
                title: "Хэши",
                systemImage: "checkmark.shield",
                tooltip: "Контрольные суммы (SHA256 / MD5 / CRC32)",
                showLabel: showToolbarButtonLabels,
                action: onChecksums
            )

            ToolbarActionButton(
                title: "Сеть",
                systemImage: "network",
                tooltip: "Удалённые подключения (Cmd+K)",
                showLabel: showToolbarButtonLabels,
                action: onRemoteConnections
            )

            ToolbarActionButton(
                title: "Поиск",
                systemImage: "magnifyingglass",
                tooltip: "Расширенный поиск (Cmd+F / Alt+F7)",
                showLabel: showToolbarButtonLabels,
                isActive: workspace.isSearchPresented
            ) { workspace.openSearch() }

            ToolbarActionButton(
                title: "Терминал",
                systemImage: "terminal",
                tooltip: "Терминал (Ctrl+O / F9)",
                showLabel: showToolbarButtonLabels,
                isActive: workspace.showTerminal
            ) { workspace.toggleTerminal() }

            ToolbarActionButton(
                title: "Настройки",
                systemImage: "gearshape",
                tooltip: "Настройки (⌘,)",
                showLabel: showToolbarButtonLabels,
                action: onOpenSettings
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
            let selectedSize = ByteCountFormatter.string(fromByteCount: pane.selectedBytes, countStyle: .file)
            Text("Выбрано \(pane.selectedCount) из \(pane.totalFileCount) файлов (\(selectedSize))")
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
            let free = ByteCountFormatter.string(fromByteCount: pane.diskSpace.availableBytes, countStyle: .file)
            let total = ByteCountFormatter.string(fromByteCount: pane.diskSpace.totalBytes, countStyle: .file)
            Text("Свободно: \(free) из \(total)")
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
