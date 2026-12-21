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

    public var body: some View {
        let _ = settings.localizationRevision
        let theme = settings.activeTheme
        ZStack {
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
            }
            .padding(12)
        }
        .frame(minWidth: 820, minHeight: 540)
        .foregroundStyle(theme.resolvedPrimaryText)
        .applyMacComanderTheme(theme, applyWindowBackground: false)
        .confirmationDialog(
            L10n.f("analyzer.confirm_trash", "Удалить «%@» в Корзину?", viewModel.pendingTrashNode?.name ?? ""),
            isPresented: Binding(
                get: { viewModel.pendingTrashNode != nil },
                set: { if !$0 { viewModel.pendingTrashNode = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.t("analyzer.trash", "Удалить в Корзину"), role: .destructive) {
                if let node = viewModel.pendingTrashNode {
                    viewModel.trashNode(node)
                }
            }
            Button(L10n.t("analyzer.cancel", "Отмена"), role: .cancel) {
                viewModel.pendingTrashNode = nil
            }
        }
        .onDisappear {
            viewModel.cancelScan()
        }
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
                rootOptions.append((vol.name, std))
            }
        }
        if !rootOptions.contains(where: { $0.1 == viewModel.scanRootURL.standardizedFileURL }) {
            let cur = viewModel.scanRootURL.standardizedFileURL
            rootOptions.append((cur.lastPathComponent.isEmpty ? cur.path : cur.lastPathComponent, cur))
        }

        return HStack(spacing: 8) {
            Picker("Область", selection: scopeBinding) {
                ForEach(rootOptions, id: \.1) { option in
                    Text(option.0).tag(option.1)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 280)

            Button {
                viewModel.navigateUp()
            } label: {
                Label(L10n.t("analyzer.up", "Наверх"), systemImage: "arrow.up")
            }
            .disabled(!viewModel.canNavigateUp)

            Spacer()

            if viewModel.isScanning {
                ProgressView().controlSize(.small)
                Text("\(viewModel.scannedFilesCount) ф. • \(ByteCountFormatter.string(fromByteCount: viewModel.scannedBytes, countStyle: .file))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
            }

            Button {
                let target = viewModel.selectedNode.map { $0.isDirectory ? $0.url : $0.url.deletingLastPathComponent() } ?? viewModel.currentURL
                workspace.navigateActivePane(to: target)
            } label: {
                Label(L10n.t("analyzer.reveal", "Показать в панели"), systemImage: "sidebar.left")
            }

            Button {
                viewModel.refresh()
            } label: {
                Label(L10n.t("analyzer.refresh", "Обновить"), systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.isScanning)

            Button(role: .destructive) {
                viewModel.pendingTrashNode = viewModel.selectedNode
            } label: {
                Label(L10n.t("analyzer.trash", "Удалить в Корзину"), systemImage: "trash")
            }
            .disabled(viewModel.selectedNode == nil)
        }
    }

    private func pathAndBreadcrumbsBar(theme: AppColorTheme) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(viewModel.currentURL.path)
                .font(.caption.monospaced())
                .foregroundStyle(theme.resolvedSecondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let crumbs = viewModel.breadcrumbs
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { idx, crumb in
                        let title = crumb.path == "/" ? "/" : (crumb.lastPathComponent.isEmpty ? crumb.path : crumb.lastPathComponent)
                        Button(title) {
                            viewModel.navigateBreadcrumb(to: crumb)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(idx == crumbs.count - 1 ? .semibold : .regular))
                        .foregroundStyle(idx == crumbs.count - 1 ? theme.resolvedAccentColor : theme.resolvedPrimaryText)
                        if idx < crumbs.count - 1 {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(theme.resolvedSecondaryText)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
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
            Button(L10n.t("analyzer.hide_error", "Скрыть")) { viewModel.errorMessage = nil }.controlSize(.small)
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
        return List {
            ForEach(Array(children.enumerated()), id: \.element.id) { idx, child in
                let fraction = min(1.0, Double(child.sizeBytes) / Double(total))
                let isSelected = viewModel.selectedNodeID == child.id
                let isHovered = viewModel.hoveredNodeID == child.id
                let barColor = SunburstLayoutBuilder.paletteColor(index: idx, ring: 0)

                ZStack(alignment: .leading) {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(barColor.opacity(isHovered ? 0.34 : 0.2))
                            .frame(width: max(2, geo.size.width * fraction))
                    }
                    HStack(spacing: 8) {
                        Image(systemName: child.isDirectory ? "folder.fill" : "doc.fill")
                            .foregroundStyle(child.isDirectory ? theme.resolvedAccentColor : theme.resolvedSecondaryText)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(child.name).lineLimit(1).font(.callout.weight(isSelected ? .semibold : .regular))
                            Text(child.isDirectory ? L10n.f("analyzer.items_count", "%d эл.", child.itemCount) : L10n.t("analyzer.file_label", "Файл"))
                                .font(.caption2)
                                .foregroundStyle(theme.resolvedSecondaryText)
                        }
                        Spacer()
                        Text(String(format: "%.1f%%", fraction * 100))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.resolvedSecondaryText)
                        Text(ByteCountFormatter.string(fromByteCount: child.sizeBytes, countStyle: .file))
                            .font(.callout.monospacedDigit().weight(.medium))
                            .frame(minWidth: 72, alignment: .trailing)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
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
                    Button(L10n.t("analyzer.reveal", "Показать в панели")) {
                        workspace.navigateActivePane(to: child.isDirectory ? child.url : child.url.deletingLastPathComponent())
                    }
                    Button(L10n.t("analyzer.trash", "Удалить в Корзину"), role: .destructive) {
                        viewModel.pendingTrashNode = child
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.03) : theme.cardBackground.swiftUIColor)
        )
    }

    private func chartPanel(theme: AppColorTheme) -> some View {
        Group {
            if let node = viewModel.currentNode {
                SunburstChartView(
                    root: node,
                    hoveredNodeID: $viewModel.hoveredNodeID,
                    canNavigateUp: viewModel.canNavigateUp,
                    theme: theme,
                    onSelectSegment: { selected in
                        viewModel.selectedNodeID = selected.id
                        if selected.isDirectory { viewModel.drillDown(to: selected) }
                    },
                    onNavigateUp: { viewModel.navigateUp() }
                )
                .padding(12)
            } else {
                ProgressView(L10n.t("analyzer.loading", "Анализ каталога…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.03) : theme.cardBackground.swiftUIColor)
        )
    }
}
