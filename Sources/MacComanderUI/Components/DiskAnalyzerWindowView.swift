import CoreFileSystem
import CoreModels
import SwiftUI

/// Отдельное полупрозрачное окно анализатора дискового пространства (список + Sunburst).
public struct DiskAnalyzerWindowView: View {
    @ObservedObject var viewModel: DiskAnalyzerViewModel
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var settings: AppSettingsStore

    public init(viewModel: DiskAnalyzerViewModel, workspace: WorkspaceViewModel, settings: AppSettingsStore) {
        self.viewModel = viewModel
        self.workspace = workspace
        self.settings = settings
    }

    private var rootVolumeName: String {
        workspace.volumes.first(where: { $0.url.standardizedFileURL.path == "/" })?.displayName ?? "Macintosh HD"
    }

    public var body: some View {
        let _ = settings.localizationRevision
        let windowTitle = L10n.t("analyzer.window_title", "Анализатор диска — MacComander")
        let theme = settings.activeTheme
        let pendingPermanent = viewModel.pendingTrashNode.map { viewModel.isItemInTrash($0) } ?? false
        let confirmTitle = pendingPermanent
            ? L10n.f("analyzer.confirm_delete_permanently", "Удалить «%@» безвозвратно? Это действие нельзя отменить.", viewModel.pendingTrashNode?.name ?? "")
            : L10n.f("analyzer.confirm_trash", "Удалить «%@» в Корзину?", viewModel.pendingTrashNode?.name ?? "")
        let confirmButton = pendingPermanent
            ? L10n.t("analyzer.delete_permanently", "Удалить навсегда")
            : L10n.t("analyzer.trash")
        return ZStack {
            if theme.isAdaptiveSystemDefault {
                VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                    .ignoresSafeArea()
            } else {
                theme.windowBackground.swiftUIColor.ignoresSafeArea()
            }

            VStack(spacing: 10) {
                headerBar(theme: theme)
                pathAndBreadcrumbsBar(theme: theme)
                if let error = viewModel.errorMessage, !error.isEmpty {
                    errorBanner(error, theme: theme)
                }
                contentSplit(theme: theme)
                if viewModel.volumeTotalBytes > 0 || !viewModel.deletingNodeIDs.isEmpty {
                    DiskAnalyzerDiskSpaceBar(
                        volumeName: viewModel.volumeName,
                        usedBytes: viewModel.volumeUsedBytes,
                        availableBytes: viewModel.volumeAvailableBytes,
                        totalBytes: viewModel.volumeTotalBytes,
                        deletingCount: viewModel.deletingNodeIDs.count,
                        theme: theme
                    )
                }
            }
            .padding(12)
        }
        .frame(minWidth: 820, minHeight: 540)
        .foregroundStyle(theme.resolvedPrimaryText)
        .applyMacComanderTheme(theme, applyWindowBackground: false)
        .navigationTitle(windowTitle)
        .syncWindowTitle(windowTitle)
        .confirmationDialog(
            confirmTitle,
            isPresented: Binding(
                get: { viewModel.pendingTrashNode != nil },
                set: { if !$0 { viewModel.pendingTrashNode = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(confirmButton, role: .destructive) {
                if let node = viewModel.pendingTrashNode { viewModel.trashNode(node) }
            }
            Button(L10n.t("analyzer.cancel"), role: .cancel) { viewModel.pendingTrashNode = nil }
        }
        .onDisappear { viewModel.cancelScan() }
    }

    private func headerBar(theme: AppColorTheme) -> some View {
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

        return HStack(spacing: 8) {
            Picker(L10n.t("analyzer.scope"), selection: scopeBinding) {
                ForEach(rootOptions, id: \.1) { option in
                    Text(option.0).tag(option.1)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 260)

            Button {
                viewModel.navigateUp()
            } label: {
                Label(L10n.t("analyzer.up"), systemImage: "arrow.up")
            }
            .disabled(!viewModel.canNavigateUp)

            Spacer()

            if viewModel.isScanning {
                ProgressView().controlSize(.small)
                Text("\(L10n.f("analyzer.scanning_files_short", "%d ф.", viewModel.scannedFilesCount)) • \(L10n.formatBytes(viewModel.scannedBytes))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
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
    }

    private func pathAndBreadcrumbsBar(theme: AppColorTheme) -> some View {
        DiskAnalyzerBreadcrumbsView(
            style: settings.analyzerPathBarStyle,
            breadcrumbs: viewModel.breadcrumbs,
            rootVolumeName: rootVolumeName,
            currentPath: viewModel.currentURL.path,
            theme: theme,
            onSelect: { viewModel.navigateBreadcrumb(to: $0) }
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.05) : theme.cardBackground.swiftUIColor)
        )
    }

    private func errorBanner(_ message: String, theme: AppColorTheme) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.caption).lineLimit(2)
            Spacer()
            Button(L10n.t("analyzer.hide_error")) { viewModel.errorMessage = nil }.controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.14)))
    }

    private func contentSplit(theme: AppColorTheme) -> some View {
        HSplitView {
            entriesListPanel(theme: theme)
                .frame(minWidth: 320, idealWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            chartPanel(theme: theme)
                .frame(minWidth: 320, idealWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func entriesListPanel(theme: AppColorTheme) -> some View {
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
                        item: child,
                        fraction: fraction,
                        barColor: barColor,
                        isSelected: isSelected,
                        isHovered: isHovered,
                        theme: theme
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

            if let selected = viewModel.selectedNode, selected.isSparse {
                let actual = L10n.formatBytes(selected.sizeBytes)
                let logical = L10n.formatBytes(selected.logicalSizeBytes)
                Text(L10n.f("analyzer.sparse_detail", "* Разрежённый файл: на диске %@, лимит %@", actual, logical))
                    .font(.caption2)
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.resolvedAccentColor.opacity(0.08))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.03) : theme.cardBackground.swiftUIColor)
        )
    }

    private func chartPanel(theme: AppColorTheme) -> some View {
        Group {
            if let node = viewModel.currentNode {
                VStack(spacing: 2) {
                    SunburstChartView(
                        root: node,
                        hoveredNodeID: $viewModel.hoveredNodeID,
                        canNavigateUp: viewModel.canNavigateUp,
                        parentFolderName: viewModel.parentFolderName,
                        theme: theme,
                        onSelectSegment: { viewModel.handleChartSelection($0) },
                        onNavigateUp: { viewModel.navigateUp() }
                    )
                    .padding([.horizontal, .top], 12)
                    SunburstLegendView(theme: theme)
                        .padding(.bottom, 8)
                }
            } else {
                ProgressView(L10n.t("analyzer.loading"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.03) : theme.cardBackground.swiftUIColor)
        )
    }
}
