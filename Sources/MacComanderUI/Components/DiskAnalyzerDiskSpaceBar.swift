import CoreModels
import SwiftUI

/// Компактная нижняя панель с занятым, свободным и общим объёмом диска и статусом очереди удаления.
struct DiskAnalyzerDiskSpaceBar: View {
    let volumeName: String
    let usedBytes: Int64
    let availableBytes: Int64
    let totalBytes: Int64
    let deletingCount: Int
    let theme: AppColorTheme
    var scale: InterfaceScale = .standard
    var isCompact: Bool = false

    var body: some View {
        let ratio = totalBytes > 0 ? min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes))) : 0
        let barColor: Color = ratio > 0.95 ? .red : (ratio > 0.85 ? .orange : theme.resolvedAccentColor)
        let fontSize = isCompact ? max(9.5, scale.captionFontSize - 1) : scale.captionFontSize
        let barWidth: CGFloat = isCompact ? 76 : round(110 * scale.scaleFactor)

        HStack(spacing: isCompact ? 6 : 10) {
            if totalBytes > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: fontSize))
                        .foregroundStyle(theme.resolvedSecondaryText)
                    if !volumeName.isEmpty {
                        Text(volumeName)
                            .font(.system(size: fontSize, weight: .medium))
                            .foregroundStyle(theme.resolvedPrimaryText)
                            .lineLimit(1)
                    }
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(theme.resolvedPrimaryText.opacity(0.12))
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(2, barWidth * CGFloat(ratio)))
                    }
                    .frame(width: barWidth, height: isCompact ? 5 : 6)
                }
            }

            if deletingCount > 0 {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(L10n.f("analyzer.deleting_count", "Удаление (%d)…", deletingCount))
                        .font(.system(size: fontSize))
                        .foregroundStyle(theme.resolvedSecondaryText)
                }
            }

            Spacer()

            if totalBytes > 0 {
                Text(
                    L10n.f(
                        "analyzer.disk_space_summary",
                        "Занято: %@ · Свободно: %@ · Всего: %@",
                        L10n.formatBytes(usedBytes),
                        L10n.formatBytes(availableBytes),
                        L10n.formatBytes(totalBytes)
                    )
                )
                .font(.system(size: fontSize).monospacedDigit())
                .foregroundStyle(theme.resolvedSecondaryText)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, isCompact ? 8 : 10)
        .padding(.vertical, isCompact ? 3 : 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.05) : theme.cardBackground.swiftUIColor)
        )
    }
}

/// Компактная легенда диаграммы Sunburst: штриховка — папка, сплошная заливка — файл.
struct SunburstLegendView: View {
    let theme: AppColorTheme

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size)
                    let path = Path(roundedRect: rect, cornerRadius: 2.5)
                    context.fill(path, with: .color(theme.resolvedAccentColor.opacity(0.62)))
                    context.drawLayer { layer in
                        layer.clip(to: path)
                        var hatch = Path()
                        hatch.move(to: CGPoint(x: 0, y: size.height))
                        hatch.addLine(to: CGPoint(x: size.width, y: 0))
                        hatch.move(to: CGPoint(x: -4, y: size.height - 2))
                        hatch.addLine(to: CGPoint(x: size.width - 4, y: -2))
                        hatch.move(to: CGPoint(x: 4, y: size.height + 2))
                        hatch.addLine(to: CGPoint(x: size.width + 4, y: 2))
                        layer.stroke(hatch, with: .color(Color.white.opacity(0.55)), lineWidth: 1.0)
                    }
                    context.stroke(path, with: .color(Color.black.opacity(0.25)), lineWidth: 0.7)
                }
                .frame(width: 11, height: 11)
                Text(L10n.t("analyzer.folder_label"))
                    .font(.system(size: 10))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }

            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(theme.resolvedAccentColor.opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: 2.5).strokeBorder(Color.white.opacity(0.5), lineWidth: 0.9))
                    .frame(width: 11, height: 11)
                Text(L10n.t("analyzer.file_label"))
                    .font(.system(size: 10))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
        }
    }
}
