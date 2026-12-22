import AppKit
import CoreFileSystem
import CoreModels
import SwiftUI

private final class BreadcrumbHoverStore: ObservableObject {
    @Published var hoveredPath: String?
}

private final class PopoverToggleState: ObservableObject {
    @Published var isPresented: Bool = false
}

/// Строка пути анализатора диска (компактная с hover-подсветкой либо плотные чипсы) без стрелок `>`.
struct DiskAnalyzerBreadcrumbsView: View {
    let style: AnalyzerPathBarStyle
    let breadcrumbs: [URL]
    let rootVolumeName: String
    let currentPath: String
    let theme: AppColorTheme
    let onSelect: (URL) -> Void

    @StateObject private var hoverStore = BreadcrumbHoverStore()

    private var displayItems: [(url: URL, label: String, isSquare: Bool, help: String)] {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let homeIdx = breadcrumbs.firstIndex(where: { $0.standardizedFileURL.path == homePath })
        var items: [(url: URL, label: String, isSquare: Bool, help: String)] = []
        for (idx, crumb) in breadcrumbs.enumerated() {
            let stdPath = crumb.standardizedFileURL.path
            if stdPath == "/" {
                items.append((crumb, "/", true, rootVolumeName))
            } else if let homeIdx, idx < homeIdx {
                continue
            } else if let homeIdx, idx == homeIdx {
                items.append((crumb, "~", true, homePath))
            } else {
                let title = crumb.lastPathComponent.isEmpty ? stdPath : crumb.lastPathComponent
                items.append((crumb, title, false, stdPath))
            }
        }
        return items
    }

    var body: some View {
        let items = displayItems
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: style == .chips ? 3 : 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, entry in
                        let isLast = idx == items.count - 1
                        let isHovered = hoverStore.hoveredPath == entry.url.path

                        if style == .compact && idx > 0 {
                            if items[idx - 1].isSquare {
                                Spacer().frame(width: 2)
                            } else {
                                Text("/")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(theme.resolvedSecondaryText.opacity(0.6))
                                    .padding(.horizontal, 1)
                            }
                        }

                        segmentButton(entry: entry, isLast: isLast, isHovered: isHovered)
                    }
                }
                .padding(.vertical, 1)
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(currentPath, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
            .buttonStyle(.borderless)
            .help(L10n.t("analyzer.copy_path", "Копировать путь"))
        }
    }

    private func segmentButton(
        entry: (url: URL, label: String, isSquare: Bool, help: String),
        isLast: Bool,
        isHovered: Bool
    ) -> some View {
        let side: CGFloat = style == .chips ? 24 : 22
        return Button {
            onSelect(entry.url)
        } label: {
            Group {
                if entry.isSquare {
                    Text(entry.label)
                        .font(.caption.monospaced().weight(.bold))
                        .frame(width: side, height: side)
                } else {
                    Text(entry.label)
                        .font(.caption.weight(isLast ? .semibold : .medium))
                        .lineLimit(1)
                        .padding(.horizontal, style == .chips ? 6 : 5)
                        .padding(.vertical, 3)
                }
            }
            .foregroundStyle(chipForeground(isLast: isLast, isHovered: isHovered))
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(chipFill(isSquare: entry.isSquare, isLast: isLast, isHovered: isHovered))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(chipBorder(isSquare: entry.isSquare, isLast: isLast, isHovered: isHovered), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .help(entry.help)
        .onHover { hovering in
            if hovering {
                hoverStore.hoveredPath = entry.url.path
            } else if hoverStore.hoveredPath == entry.url.path {
                hoverStore.hoveredPath = nil
            }
        }
    }

    private func chipForeground(isLast: Bool, isHovered: Bool) -> Color {
        if isHovered || isLast { return theme.resolvedAccentColor }
        return theme.resolvedPrimaryText
    }

    private func chipFill(isSquare: Bool, isLast: Bool, isHovered: Bool) -> Color {
        if isHovered { return theme.resolvedAccentColor.opacity(0.26) }
        if style == .chips {
            return isLast ? theme.resolvedAccentColor.opacity(0.18) : theme.resolvedPrimaryText.opacity(0.07)
        }
        return isSquare ? theme.resolvedPrimaryText.opacity(0.08) : Color.clear
    }

    private func chipBorder(isSquare: Bool, isLast: Bool, isHovered: Bool) -> Color {
        if isHovered { return theme.resolvedAccentColor.opacity(0.75) }
        if style == .chips {
            return isLast ? theme.resolvedAccentColor.opacity(0.5) : theme.resolvedPrimaryText.opacity(0.16)
        }
        return isSquare ? theme.resolvedPrimaryText.opacity(0.16) : Color.clear
    }
}

/// Кнопка-поповер фильтрации внешних и сетевых примонтированных томов (по умолчанию выключены).
struct ExternalVolumesFilterButton: View {
    let volumes: [MountedExternalVolume]
    let includedPaths: Set<String>
    let theme: AppColorTheme
    let onToggle: (String) -> Void

    @StateObject private var popoverState = PopoverToggleState()

    var body: some View {
        let includedCount = volumes.filter { includedPaths.contains($0.id) }.count
        Button {
            popoverState.isPresented.toggle()
        } label: {
            Label(
                L10n.f("analyzer.external_volumes", "Внешние диски (%d/%d)", includedCount, volumes.count),
                systemImage: "externaldrive.connected.to.line.below"
            )
        }
        .popover(isPresented: $popoverState.isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("analyzer.external_volumes_title"))
                    .font(.headline)
                    .foregroundStyle(theme.resolvedPrimaryText)

                ForEach(volumes) { volume in
                    let binding = Binding<Bool>(
                        get: { includedPaths.contains(volume.id) },
                        set: { _ in onToggle(volume.id) }
                    )
                    Toggle(isOn: binding) {
                        HStack(spacing: 8) {
                            Image(systemName: volume.isNetwork ? "network" : "externaldrive")
                                .foregroundStyle(theme.resolvedAccentColor)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(volume.name)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(theme.resolvedPrimaryText)
                                Text(L10n.t(volume.isNetwork ? "analyzer.network_volume" : "analyzer.external_volume"))
                                    .font(.caption2)
                                    .foregroundStyle(theme.resolvedSecondaryText)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                }

                Text(L10n.t("analyzer.external_volumes_hint"))
                    .font(.caption2)
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(minWidth: 260, maxWidth: 320)
        }
    }
}

/// Строка элемента в левом списке анализатора диска с фоновым прогресс-баром и пометкой `.app`/sparse.
struct DiskAnalyzerRowView: View {
    let item: FolderSizeNode
    let fraction: Double
    let barColor: Color
    let isSelected: Bool
    let isHovered: Bool
    let theme: AppColorTheme

    private var isAppBundle: Bool {
        item.isDirectory && item.name.lowercased().hasSuffix(".app")
    }

    var body: some View {
        ZStack(alignment: .leading) {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(barColor.opacity(isHovered ? 0.34 : 0.2))
                    .frame(width: max(2, geo.size.width * fraction))
            }
            HStack(spacing: 8) {
                Image(systemName: isAppBundle ? "app.fill" : (item.isDirectory ? "folder.fill" : "doc.fill"))
                    .foregroundStyle(item.isDirectory ? theme.resolvedAccentColor : theme.resolvedSecondaryText)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .lineLimit(1)
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                    subtitleView
                }
                Spacer()
                Text(String(format: "%.1f%%", fraction * 100))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
                Text(L10n.formatBytes(item.sizeBytes))
                    .font(.callout.monospacedDigit().weight(.medium))
                    .frame(minWidth: 72, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var subtitleView: some View {
        if isAppBundle {
            Text("\(L10n.t("analyzer.app_bundle_label", "Приложение")) · \(L10n.f("analyzer.items_count", "%d эл.", item.itemCount))")
                .font(.caption2)
                .foregroundStyle(theme.resolvedSecondaryText)
        } else if item.isDirectory {
            Text(L10n.f("analyzer.items_count", "%d эл.", item.itemCount))
                .font(.caption2)
                .foregroundStyle(theme.resolvedSecondaryText)
        } else if item.isSparse {
            let logical = L10n.formatBytes(item.logicalSizeBytes)
            HStack(spacing: 6) {
                Text(L10n.t("analyzer.file_label"))
                Text(L10n.f("analyzer.sparse_badge", "* макс. %@", logical))
                    .foregroundStyle(theme.resolvedAccentColor.opacity(0.9))
            }
            .font(.caption2)
            .foregroundStyle(theme.resolvedSecondaryText)
        } else {
            Text(L10n.t("analyzer.file_label"))
                .font(.caption2)
                .foregroundStyle(theme.resolvedSecondaryText)
        }
    }
}
