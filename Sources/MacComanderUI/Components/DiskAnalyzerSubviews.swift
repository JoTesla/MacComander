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
    var scale: InterfaceScale = .standard
    var isCompact: Bool = false
    var isScanning: Bool = false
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
        let side: CGFloat = isCompact ? 19 : (style == .chips ? max(24, CGFloat(scale.rowHeight)) : max(22, CGFloat(scale.rowHeight) - 2))
        let crumbFont: CGFloat = isCompact ? 10 : scale.captionFontSize
        return Button {
            onSelect(entry.url)
        } label: {
            Group {
                if entry.isSquare {
                    Text(entry.label)
                        .font(.system(size: crumbFont, weight: .bold, design: .monospaced))
                        .frame(width: side, height: side)
                } else {
                    Text(entry.label)
                        .font(.system(size: crumbFont, weight: isLast ? .semibold : .medium))
                        .lineLimit(1)
                        .padding(.horizontal, style == .chips ? 6 : 5)
                        .padding(.vertical, isCompact ? 2 : 3)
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
    var scale: InterfaceScale = .standard
    var isCompact: Bool = false
    var isScanning: Bool = false

    private var isAppBundle: Bool {
        item.isDirectory && item.name.lowercased().hasSuffix(".app")
    }

    var body: some View {
        let primaryFont = isCompact ? max(10.5, scale.captionFontSize) : scale.fontSize
        let metaFont = isCompact ? max(9.5, scale.captionFontSize - 1) : scale.captionFontSize
        let iconW = isCompact ? 14 : CGFloat(scale.iconSize)
        ZStack(alignment: .leading) {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(barColor.opacity(isHovered ? 0.34 : 0.2))
                    .frame(width: max(2, geo.size.width * fraction))
            }
            HStack(spacing: isCompact ? 6 : 8) {
                Image(systemName: isAppBundle ? "app.fill" : (item.isDirectory ? "folder.fill" : "doc.fill"))
                    .font(.system(size: iconW * 0.85))
                    .foregroundStyle(item.isDirectory ? theme.resolvedAccentColor : theme.resolvedSecondaryText)
                    .frame(width: iconW)
                if isCompact {
                    Text(item.name)
                        .lineLimit(1)
                        .font(.system(size: primaryFont, weight: isSelected ? .semibold : .regular))
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .lineLimit(1)
                            .font(.system(size: primaryFont, weight: isSelected ? .semibold : .regular))
                        subtitleView
                    }
                }
                Spacer(minLength: 4)
                if isScanning {
                    ProgressView().controlSize(.mini)
                }
                Text(String(format: "%.1f%%", fraction * 100))
                    .font(.system(size: metaFont).monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
                Text(isScanning && item.sizeBytes == 0 ? L10n.t("analyzer.item_scanning", "Считается…") : L10n.formatBytes(item.sizeBytes))
                    .font(.system(size: primaryFont, weight: .medium).monospacedDigit())
                    .frame(minWidth: isCompact ? 62 : round(72 * scale.scaleFactor), alignment: .trailing)
            }
            .padding(.horizontal, isCompact ? 5 : 6)
            .padding(.vertical, isCompact ? 2 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
