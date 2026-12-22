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

    var body: some View {
        let ratio = totalBytes > 0 ? min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes))) : 0
        let barColor: Color = ratio > 0.95 ? .red : (ratio > 0.85 ? .orange : theme.resolvedAccentColor)

        HStack(spacing: 10) {
            if totalBytes > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive")
                        .font(.caption)
                        .foregroundStyle(theme.resolvedSecondaryText)
                    if !volumeName.isEmpty {
                        Text(volumeName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.resolvedPrimaryText)
                            .lineLimit(1)
                    }
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(theme.resolvedPrimaryText.opacity(0.12))
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(2, 110 * CGFloat(ratio)))
                    }
                    .frame(width: 110, height: 6)
                }
            }

            if deletingCount > 0 {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(L10n.f("analyzer.deleting_count", "Удаление (%d)…", deletingCount))
                        .font(.caption)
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
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.resolvedSecondaryText)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.05) : theme.cardBackground.swiftUIColor)
        )
    }
}
