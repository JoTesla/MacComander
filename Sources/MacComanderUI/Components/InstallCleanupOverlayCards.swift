import CoreModels
import SwiftUI

struct MoveToApplicationsCard<Background: View>: View {
    let theme: AppColorTheme
    let cardBackground: Background
    let onMove: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.right.square.fill")
                .font(.system(size: 19))
                .foregroundStyle(theme.resolvedAccentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("cleanup.move_apps.title", "Переместить MacComander в «Программы»?"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.resolvedPrimaryText)
                Text(L10n.t("cleanup.move_apps.body", "Приложение запущено из образа диска. Переместите его в «Программы», чтобы стабильно сохранять настройки и обновления."))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(2)
            }
            .frame(maxWidth: 300, alignment: .leading)

            Button(L10n.t("cleanup.move_apps.action", "Переместить"), action: onMove)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            Button(L10n.t("common.later", "Позже"), action: onDismiss)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
    }
}

struct DMGCleanupCard<Background: View>: View {
    let image: MountedInstallerImage
    let theme: AppColorTheme
    let cardBackground: Background
    let onEjectAndTrash: () -> Void
    let onEjectOnly: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.minus")
                .font(.system(size: 19))
                .foregroundStyle(theme.resolvedAccentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.f("cleanup.dmg.title", "Удалить установщик %@?", image.imagePath.lastPathComponent))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.resolvedPrimaryText)
                Text(L10n.t("cleanup.dmg.body", "Приложение установлено в «Программы». Извлечь образ и переместить установщик в Корзину?"))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(2)
            }
            .frame(maxWidth: 300, alignment: .leading)

            Button(L10n.t("cleanup.dmg.eject_trash", "Извлечь и в Корзину"), action: onEjectAndTrash)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            Button(L10n.t("cleanup.dmg.eject_only", "Только извлечь"), action: onEjectOnly)
                .buttonStyle(.bordered)
                .controlSize(.small)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
            .buttonStyle(.plain)
            .help(L10n.t("cleanup.dmg.keep", "Оставить"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
    }
}

struct InstallCleanupErrorCard<Background: View>: View {
    let message: String
    let theme: AppColorTheme
    let cardBackground: Background
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.red)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.resolvedPrimaryText)
                .lineLimit(2)
                .frame(maxWidth: 320, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(cardBackground)
    }
}
