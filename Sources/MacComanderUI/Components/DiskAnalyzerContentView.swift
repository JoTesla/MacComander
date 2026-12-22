import CoreFileSystem
import CoreModels
import SwiftUI

/// Переиспользуемое содержимое анализатора диска (список + Sunburst) для окна и нижней панели.
public struct DiskAnalyzerContentView: View {
    @ObservedObject var viewModel: DiskAnalyzerViewModel
    @ObservedObject var workspace: WorkspaceViewModel
    @Environment(\.interfaceScale) private var interfaceScale
    @Environment(\.appTheme) private var theme
    let isEmbedded: Bool
    let pathBarStyle: AnalyzerPathBarStyle
    private let isHostActive: Bool

    public init(
        viewModel: DiskAnalyzerViewModel,
        workspace: WorkspaceViewModel,
        isEmbedded: Bool,
        pathBarStyle: AnalyzerPathBarStyle = .compact,
        isHostActive: Bool = true
    ) {
        self.viewModel = viewModel; self.workspace = workspace; self.isEmbedded = isEmbedded
        self.pathBarStyle = pathBarStyle; self.isHostActive = isHostActive
    }

    private var rootVolumeName: String {
        workspace.volumes.first(where: { $0.url.standardizedFileURL.path == "/" })?.displayName ?? "Macintosh HD"
    }

    /// Вычисляет равную ширину левой и правой половин анализатора (строго 50/50 с учётом разделителя).
    public static func splitHalfWidth(totalWidth: CGFloat) -> CGFloat {
        max(160, floor((max(0, totalWidth) - 1) / 2))
    }

    public var body: some View {
        let pendingPermanent = viewModel.pendingTrashNode.map { viewModel.isItemInTrash($0) } ?? false
        let confirmTitle = pendingPermanent
            ? L10n.f("analyzer.confirm_delete_permanently", "Удалить «%@» безвозвратно? Это действие нельзя отменить.", viewModel.pendingTrashNode?.name ?? "")
            : L10n.f("analyzer.confirm_trash", "Удалить «%@» в Корзину?", viewModel.pendingTrashNode?.name ?? "")
        let confirmButton = pendingPermanent
            ? L10n.t("analyzer.delete_permanently", "Удалить навсегда")
            : L10n.t("analyzer.trash")

        GeometryReader { geo in
            let isCompact = isEmbedded && geo.size.height < 340
            let showLegend = !isCompact || geo.size.height >= 260
            let outerPad: CGFloat = isCompact ? 6 : 12
            let spacing: CGFloat = isCompact ? 5 : 10

            VStack(spacing: spacing) {
                headerBar(isCompact: isCompact)
                pathAndBreadcrumbsBar(isCompact: isCompact)
                if let error = viewModel.errorMessage, !error.isEmpty { errorBanner(error) }
                contentSplit(isCompact: isCompact, showLegend: showLegend, totalWidth: max(0, geo.size.width - outerPad * 2))
                if viewModel.volumeTotalBytes > 0 || !viewModel.deletingNodeIDs.isEmpty {
                    DiskAnalyzerDiskSpaceBar(
                        volumeName: viewModel.volumeName, usedBytes: viewModel.volumeUsedBytes,
                        availableBytes: viewModel.volumeAvailableBytes, totalBytes: viewModel.volumeTotalBytes,
                        deletingCount: viewModel.deletingNodeIDs.count, theme: theme,
                        scale: interfaceScale, isCompact: isCompact
                    )
                }
            }
            .padding(outerPad)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .foregroundStyle(theme.resolvedPrimaryText)
        .onAppear { viewModel.ensureLoadedIfIdle() }
        .confirmationDialog(
            confirmTitle,
            isPresented: Binding(
                get: { isHostActive && viewModel.pendingTrashNode != nil },
                set: { if !$0 && isHostActive { viewModel.pendingTrashNode = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(confirmButton, role: .destructive) { if let node = viewModel.pendingTrashNode { viewModel.trashNode(node) } }
            Button(L10n.t("analyzer.cancel"), role: .cancel) { viewModel.pendingTrashNode = nil }
        }
    }

    private func headerBar(isCompact: Bool) -> some View {
        let scopeBinding = Binding<URL>(
            get: { viewModel.scanRootURL },
            set: { viewModel.switchRoot(to: $0) }
        )
        let activeFolder = workspace.activePane.currentURL.standardizedFileURL
        let activeLabel = activeFolder.lastPathComponent.isEmpty ? activeFolder.path : activeFolder.lastPathComponent
        var rootOptions: [(String, URL)] = [(L10n.f("analyzer.current_folder", "Текущая папка: %@", activeLabel), activeFolder)]
        for vol in workspace.volumes where vol.kind != .network {
            let std = vol.url.standardizedFileURL
            if !rootOptions.contains(where: { $0.1 == std }) {
                rootOptions.append((vol.displayName, std))
            }
        }
        if !rootOptions.contains(where: { $0.1 == viewModel.scanRootURL.standardizedFileURL }) {
            let cur = viewModel.scanRootURL.standardizedFileURL
            rootOptions.append((cur.lastPathComponent.isEmpty ? cur.path : cur.lastPathComponent, cur))
        }

        let controlSize: ControlSize = isCompact ? .small : (interfaceScale == .compact ? .small : (interfaceScale == .extraLarge ? .large : .regular))

        return HStack(spacing: isCompact ? 5 : 8) {
            Picker(L10n.t("analyzer.scope"), selection: scopeBinding) {
                ForEach(rootOptions, id: \.1) { option in
                    Text(option.0).tag(option.1)
                }
            }
            .labelsHidden()
            .frame(maxWidth: isCompact ? 200 : round(260 * interfaceScale.scaleFactor))

            Button { viewModel.navigateUp() } label: {
                Label(L10n.t("analyzer.up"), systemImage: "arrow.up")
            }
            .disabled(!viewModel.canNavigateUp)

            Spacer(minLength: 4)

            if viewModel.isScanning {
                ProgressView().controlSize(.small)
                Text("\(L10n.f("analyzer.scanning_files_short", "%d ф.", viewModel.scannedFilesCount)) • \(L10n.formatBytes(viewModel.scannedBytes))")
                    .font(.system(size: interfaceScale.captionFontSize).monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(1)
            }

            if viewModel.isScanningSystemRoot && !viewModel.mountedExternalVolumes.isEmpty {
                ExternalVolumesFilterButton(
                    volumes: viewModel.mountedExternalVolumes,
                    includedPaths: viewModel.includedExternalVolumePaths,
                    theme: theme,
                    onToggle: { viewModel.toggleExternalVolume(path: $0) }
                )
            }

            Button { viewModel.openTrash() } label: {
                Label(L10n.t("analyzer.open_trash", "Корзина"), systemImage: "trash.circle")
            }

            Button {
                let target = viewModel.selectedNode.map { $0.isDirectory ? $0.url : $0.url.deletingLastPathComponent() } ?? viewModel.currentURL
                workspace.navigateActivePane(to: target)
            } label: {
                Label(L10n.t("analyzer.reveal"), systemImage: "sidebar.left")
            }

            Button { viewModel.refresh() } label: {
                Label(L10n.t("analyzer.refresh"), systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.isScanning)

            let selectedInTrash = viewModel.selectedNode.map { viewModel.isItemInTrash($0) } ?? false
            Button(role: .destructive) {
                viewModel.pendingTrashNode = viewModel.selectedNode
            } label: {
                Label(
                    selectedInTrash ? L10n.t("analyzer.delete_permanently", "Удалить навсегда") : L10n.t("analyzer.trash"),
                    systemImage: selectedInTrash ? "trash.slash" : "trash"
                )
            }
            .disabled(viewModel.selectedNode.map { viewModel.deletingNodeIDs.contains($0.id) } ?? true)
        }
        .controlSize(controlSize)
    }

    private func pathAndBreadcrumbsBar(isCompact: Bool) -> some View {
        DiskAnalyzerBreadcrumbsView(
            style: pathBarStyle,
            breadcrumbs: viewModel.breadcrumbs,
            rootVolumeName: rootVolumeName,
            currentPath: viewModel.currentURL.path,
            theme: theme,
            scale: interfaceScale,
            isCompact: isCompact,
            onSelect: { viewModel.navigateBreadcrumb(to: $0) }
        )
        .padding(.horizontal, isCompact ? 6 : 10)
        .padding(.vertical, isCompact ? 2 : 5)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.05) : theme.cardBackground.swiftUIColor)
        )
    }

    private func errorBanner(_ message: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.system(size: interfaceScale.captionFontSize)).lineLimit(2)
            Spacer()
            Button(L10n.t("analyzer.hide_error")) { viewModel.errorMessage = nil }.controlSize(.small)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.14)))
    }

    private func contentSplit(isCompact: Bool, showLegend: Bool, totalWidth: CGFloat) -> some View {
        let halfWidth = Self.splitHalfWidth(totalWidth: totalWidth)
        return HStack(spacing: 0) {
            entriesListPanel(isCompact: isCompact)
                .frame(width: halfWidth)
                .frame(maxHeight: .infinity, alignment: .topLeading)
            Divider()
            chartPanel(isCompact: isCompact, showLegend: showLegend)
                .frame(width: halfWidth)
                .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func entriesListPanel(isCompact: Bool) -> some View {
        let children = viewModel.currentNode?.children ?? []
        let total = max(Int64(1), viewModel.currentNode?.sizeBytes ?? 1)
        return VStack(spacing: 0) {
            List {
                ForEach(Array(children.enumerated()), id: \.element.id) { idx, child in
                    let fraction = min(1.0, Double(child.sizeBytes) / Double(total))
                    let isSelected = viewModel.selectedNodeID == child.id
                    let isHovered = viewModel.hoveredNodeID == child.id
                    let barColor = SunburstLayoutBuilder.paletteColor(index: idx, ring: 0)

                    DiskAnalyzerRowView(
                        item: child, fraction: fraction, barColor: barColor,
                        isSelected: isSelected, isHovered: isHovered,
                        theme: theme, scale: interfaceScale, isCompact: isCompact,
                        isScanning: viewModel.scanningPaths.contains(child.url.standardizedFileURL.path)
                    )
                    .listRowBackground(isSelected ? theme.selectionBackground.swiftUIColor.opacity(0.45) : Color.clear)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        viewModel.hoveredNodeID = hovering ? child.id : (viewModel.hoveredNodeID == child.id ? nil : viewModel.hoveredNodeID)
                    }
                    .onTapGesture {
                        viewModel.selectedNodeID = child.id
                        if child.isDirectory { viewModel.drillDown(to: child) }
                    }
                    .contextMenu {
                        Button(L10n.t("analyzer.reveal")) {
                            workspace.navigateActivePane(to: child.isDirectory ? child.url : child.url.deletingLastPathComponent())
                        }
                        Button(
                            viewModel.isItemInTrash(child) ? L10n.t("analyzer.delete_permanently", "Удалить навсегда") : L10n.t("analyzer.trash"),
                            role: .destructive
                        ) {
                            viewModel.pendingTrashNode = child
                        }
                        .disabled(viewModel.deletingNodeIDs.contains(child.id))
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)

            if !isCompact, let selected = viewModel.selectedNode, selected.isSparse {
                let actual = L10n.formatBytes(selected.sizeBytes)
                let logical = L10n.formatBytes(selected.logicalSizeBytes)
                Text(L10n.f("analyzer.sparse_detail", "* Разрежённый файл: на диске %@, лимит %@", actual, logical))
                    .font(.system(size: max(9, interfaceScale.captionFontSize - 1)))
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.resolvedAccentColor.opacity(0.08))
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.03) : theme.cardBackground.swiftUIColor))
    }

    private func chartPanel(isCompact: Bool, showLegend: Bool) -> some View {
        Group {
            if let node = viewModel.currentNode {
                VStack(spacing: 2) {
                    SunburstChartView(
                        root: node, hoveredNodeID: $viewModel.hoveredNodeID,
                        canNavigateUp: viewModel.canNavigateUp, parentFolderName: viewModel.parentFolderName,
                        theme: theme, scale: interfaceScale,
                        onSelectSegment: { viewModel.handleChartSelection($0) },
                        onNavigateUp: { viewModel.navigateUp() }
                    )
                    .padding(isCompact ? 4 : 12)
                    if showLegend { SunburstLegendView(theme: theme).padding(.bottom, isCompact ? 3 : 8) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.isScanning {
                ProgressView(L10n.t("analyzer.loading")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    Text(viewModel.errorMessage ?? L10n.t("analyzer.no_data", "Нет данных для отображения"))
                        .font(.system(size: interfaceScale.captionFontSize)).foregroundStyle(theme.resolvedSecondaryText).multilineTextAlignment(.center)
                    Button(L10n.t("analyzer.refresh")) { viewModel.refresh() }.controlSize(.small)
                }
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.03) : theme.cardBackground.swiftUIColor))
    }
}
