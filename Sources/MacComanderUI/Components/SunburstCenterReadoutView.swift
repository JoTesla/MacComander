import CoreFileSystem
import CoreModels
import SwiftUI

/// Центральная подпись диаграммы Sunburst с защитой от наложения на кольца при малой высоте.
struct SunburstCenterReadoutView: View {
    let root: FolderSizeNode
    let hovered: SunburstSegment?
    let isCenterHovered: Bool
    let canNavigateUp: Bool
    let parentFolderName: String?
    let innerRadius: CGFloat
    let scale: InterfaceScale
    let theme: AppColorTheme

    private var isUltraCompact: Bool { innerRadius < 42 }
    private var maxWidth: CGFloat { max(44, innerRadius * 1.65) }

    var body: some View {
        Group {
            if let hovered {
                hoveredContent(hovered)
            } else if isCenterHovered && canNavigateUp {
                upContent
            } else {
                rootContent
            }
        }
        .frame(width: maxWidth)
    }

    @ViewBuilder
    private func hoveredContent(_ hovered: SunburstSegment) -> some View {
        let sizeText = L10n.formatBytes(hovered.node.sizeBytes)
        if isUltraCompact {
            VStack(spacing: 1) {
                Text(sizeText)
                    .font(.system(size: max(8.5, min(11, innerRadius * 0.3)), weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.resolvedPrimaryText)
                    .lineLimit(1)
                Text(hovered.node.name)
                    .font(.system(size: max(7.5, min(9.5, innerRadius * 0.24))))
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(1)
            }
        } else {
            let relPath = SunburstLayoutBuilder.relativePath(for: hovered.node.id, in: root)
            let isAppBundle = hovered.node.isDirectory && hovered.node.name.lowercased().hasSuffix(".app")
            let badgeKey = isAppBundle ? "analyzer.app_bundle_label" : (hovered.node.isDirectory ? "analyzer.folder_label" : "analyzer.file_label")
            VStack(spacing: 2) {
                Text(L10n.t(badgeKey))
                    .font(.system(size: max(8, 9 * scale.scaleFactor), weight: .semibold))
                    .foregroundStyle(theme.resolvedAccentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(theme.resolvedAccentColor.opacity(0.16)))
                Text(sizeText)
                    .font(.system(size: max(11, min(20 * scale.scaleFactor, innerRadius * 0.24)), weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.resolvedPrimaryText)
                    .lineLimit(1)
                Text(hovered.node.name)
                    .font(.system(size: scale.captionFontSize, weight: .medium))
                    .foregroundStyle(theme.resolvedPrimaryText.opacity(0.92))
                    .lineLimit(1)
                Text(String(format: "%.1f%%", hovered.share * 100))
                    .font(.system(size: max(9, scale.captionFontSize - 1)).monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
                if let relPath {
                    Text(relPath)
                        .font(.system(size: max(8, 9 * scale.scaleFactor)))
                        .foregroundStyle(theme.resolvedSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                if hovered.node.isSparse {
                    let logical = L10n.formatBytes(hovered.node.logicalSizeBytes)
                    Text(L10n.f("analyzer.sparse_badge", "* макс. %@", logical))
                        .font(.system(size: max(8, 9 * scale.scaleFactor)))
                        .foregroundStyle(theme.resolvedSecondaryText)
                        .lineLimit(1)
                }
            }
        }
    }

    private var upContent: some View {
        VStack(spacing: isUltraCompact ? 1 : 4) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: max(14, min(28 * scale.scaleFactor, innerRadius * 0.36))))
                .foregroundStyle(theme.resolvedAccentColor)
            if !isUltraCompact {
                Text(L10n.t("analyzer.up"))
                    .font(.system(size: scale.captionFontSize, weight: .semibold))
                    .foregroundStyle(theme.resolvedPrimaryText)
                if let parentName = parentFolderName {
                    Text(L10n.f("analyzer.up_to_folder", "В «%@»", parentName))
                        .font(.system(size: max(9, scale.captionFontSize - 1)))
                        .foregroundStyle(theme.resolvedSecondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        let sizeText = L10n.formatBytes(root.sizeBytes)
        if isUltraCompact {
            VStack(spacing: 1) {
                Text(sizeText)
                    .font(.system(size: max(8.5, min(11, innerRadius * 0.3)), weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.resolvedPrimaryText)
                    .lineLimit(1)
                Text(root.name)
                    .font(.system(size: max(7.5, min(9.5, innerRadius * 0.24))))
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(1)
            }
        } else {
            VStack(spacing: 3) {
                Text(sizeText)
                    .font(.system(size: max(11, min(21 * scale.scaleFactor, innerRadius * 0.25)), weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.resolvedPrimaryText)
                    .lineLimit(1)
                Text(root.name)
                    .font(.system(size: scale.captionFontSize, weight: .medium))
                    .foregroundStyle(theme.resolvedPrimaryText.opacity(0.9))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(L10n.f("analyzer.items_count", "%d эл.", root.itemCount))
                    .font(.system(size: max(9, scale.captionFontSize - 1)))
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(1)
            }
        }
    }
}
