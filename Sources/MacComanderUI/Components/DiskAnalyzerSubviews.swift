import CoreFileSystem
import CoreModels
import SwiftUI

private final class BreadcrumbHoverStore: ObservableObject {
    @Published var hoveredPath: String?
}

private final class PopoverToggleState: ObservableObject {
    @Published var isPresented: Bool = false
}

/// Кликабельные чипсы хлебных крошек с подсветкой при наведении и широким корнем диска.
struct DiskAnalyzerBreadcrumbsView: View {
    let breadcrumbs: [URL]
    let rootVolumeName: String
    let theme: AppColorTheme
    let onSelect: (URL) -> Void

    @StateObject private var hoverStore = BreadcrumbHoverStore()

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                    let isRoot = crumb.path == "/"
                    let isLast = idx == breadcrumbs.count - 1
                    let isHovered = hoverStore.hoveredPath == crumb.path
                    let title = isRoot
                        ? rootVolumeName
                        : (crumb.lastPathComponent.isEmpty ? crumb.path : crumb.lastPathComponent)

                    Button {
                        onSelect(crumb)
                    } label: {
                        HStack(spacing: 5) {
                            if isRoot {
                                Image(systemName: "internaldrive")
                                    .font(.caption.weight(.medium))
                            }
                            Text(title)
                                .font(.caption.weight(isLast ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, isRoot ? 10 : 8)
                        .padding(.vertical, 5)
                        .foregroundStyle(chipForeground(isLast: isLast, isHovered: isHovered))
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(chipFill(isLast: isLast, isHovered: isHovered))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(chipBorder(isLast: isLast, isHovered: isHovered), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .onHover { hovering in
                        if hovering {
                            hoverStore.hoveredPath = crumb.path
                        } else if hoverStore.hoveredPath == crumb.path {
                            hoverStore.hoveredPath = nil
                        }
                    }

                    if !isLast {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.resolvedSecondaryText.opacity(0.7))
                            .padding(.horizontal, 1)
                    }
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func chipForeground(isLast: Bool, isHovered: Bool) -> Color {
        if isHovered || isLast {
            return theme.resolvedAccentColor
        }
        return theme.resolvedPrimaryText
    }

    private func chipFill(isLast: Bool, isHovered: Bool) -> Color {
        if isHovered {
            return theme.resolvedAccentColor.opacity(0.26)
        }
        if isLast {
            return theme.resolvedAccentColor.opacity(0.18)
        }
        return theme.resolvedPrimaryText.opacity(0.07)
    }

    private func chipBorder(isLast: Bool, isHovered: Bool) -> Color {
        if isHovered {
            return theme.resolvedAccentColor.opacity(0.75)
        }
        if isLast {
            return theme.resolvedAccentColor.opacity(0.5)
        }
        return theme.resolvedPrimaryText.opacity(0.16)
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

/// Строка элемента в левом списке анализатора диска с фоновым прогресс-баром и пометкой sparse-файлов.
struct DiskAnalyzerRowView: View {
    let item: FolderSizeNode
    let fraction: Double
    let barColor: Color
    let isSelected: Bool
    let isHovered: Bool
    let theme: AppColorTheme

    var body: some View {
        ZStack(alignment: .leading) {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(barColor.opacity(isHovered ? 0.34 : 0.2))
                    .frame(width: max(2, geo.size.width * fraction))
            }
            HStack(spacing: 8) {
                Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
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
                Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                    .font(.callout.monospacedDigit().weight(.medium))
                    .frame(minWidth: 72, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var subtitleView: some View {
        if item.isDirectory {
            Text(L10n.f("analyzer.items_count", "%d эл.", item.itemCount))
                .font(.caption2)
                .foregroundStyle(theme.resolvedSecondaryText)
        } else if item.isSparse {
            let logical = ByteCountFormatter.string(fromByteCount: item.logicalSizeBytes, countStyle: .file)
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
