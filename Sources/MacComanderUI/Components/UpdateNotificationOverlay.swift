import CoreModels
import SwiftUI

/// Оверлей уведомления об обновлении, индикатора загрузки и диалога подтверждения автообновления.
struct WorkspaceUpdateOverlayModifier: ViewModifier {
    @ObservedObject var updater: AppUpdateCoordinator
    let onOpenSettings: () -> Void
    @Environment(\.appTheme) private var appTheme

    func body(content: Content) -> some View {
        let promptBinding = Binding<Bool>(
            get: { updater.isAutoInstallPromptVisible },
            set: { newValue in if !newValue { updater.deferAutoInstallPrompt() } }
        )

        return content
            .onAppear {
                updater.startSchedulerIfNeeded()
            }
            .overlay(alignment: .bottomTrailing) {
                VStack(alignment: .trailing, spacing: 8) {
                    if let cleanupError = updater.installCleanupErrorMessage {
                        InstallCleanupErrorCard(
                            message: cleanupError,
                            theme: appTheme,
                            cardBackground: cardBackground
                        ) { updater.dismissInstallCleanupError() }
                    }
                    if updater.isMoveToApplicationsPromptVisible {
                        MoveToApplicationsCard(
                            theme: appTheme,
                            cardBackground: cardBackground,
                            onMove: { Task { await updater.confirmMoveToApplications() } },
                            onDismiss: { updater.dismissMoveToApplicationsPrompt() }
                        )
                    } else if let dmgImage = updater.pendingDMGCleanupImage {
                        DMGCleanupCard(
                            image: dmgImage,
                            theme: appTheme,
                            cardBackground: cardBackground,
                            onEjectAndTrash: { Task { await updater.ejectAndTrashInstallerDMG(trashFile: true) } },
                            onEjectOnly: { Task { await updater.ejectAndTrashInstallerDMG(trashFile: false) } },
                            onDismiss: { updater.dismissDMGCleanupPrompt() }
                        )
                    }
                    if updater.isFullDiskAccessResetBannerVisible {
                        fdaResetCard
                    }
                    if updater.isNotificationResetBannerVisible {
                        notificationResetCard
                    }
                    if updater.state.isInstallingOrDownloading {
                        progressCard
                    } else if updater.isBannerVisible, let release = updater.availableRelease {
                        bannerCard(release: release)
                    }
                }
                .padding(.bottom, 52)
                .padding(.trailing, 14)
            }
            .alert(L10n.t("update.overlay.alert_title", "Обнаружено новое обновление"), isPresented: promptBinding) {
                Button(L10n.t("update.overlay.install_now", "Установить сейчас")) {
                    updater.installAvailableUpdate()
                }
                Button(L10n.t("common.later", "Позже"), role: .cancel) {
                    updater.deferAutoInstallPrompt()
                }
            } message: {
                if let release = updater.availableRelease {
                    Text(ReleaseNotesFormatter.alertMessage(for: release))
                } else {
                    Text(L10n.t("update.overlay.alert_generic", "Обнаружено новое обновление MacComander. Хотите установить его сейчас?"))
                }
            }
    }

    private var fdaResetCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 19))
                .foregroundStyle(Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("update.overlay.fda_title", "Сброшен «Полный доступ к диску»"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(appTheme.resolvedPrimaryText)
                Text(L10n.t("update.overlay.fda_body", "После обновления macOS сбросила доступ к дискам. Разрешите MacComander.app в Системных настройках."))
                    .font(.system(size: 11))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                    .lineLimit(2)
            }
            .frame(maxWidth: 300, alignment: .leading)

            Button(L10n.t("update.overlay.open_settings", "Открыть настройки")) {
                updater.resetAndOpenFullDiskAccessSettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button(L10n.t("update.overlay.reveal_app", "Показать .app")) {
                updater.revealAppInFinderForFDA()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                updater.dismissFullDiskAccessResetBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
            .buttonStyle(.plain)
            .help(L10n.t("update.overlay.dismiss", "Скрыть уведомление"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
    }

    private var notificationResetCard: some View {
        let isDenied = updater.notificationPermissionStatus == .denied
        return HStack(spacing: 12) {
            Image(systemName: "bell.badge.fill")
                .font(.system(size: 19))
                .foregroundStyle(Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("update.overlay.notif_title", "Сброшено разрешение уведомлений"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(appTheme.resolvedPrimaryText)
                Text(
                    isDenied
                        ? L10n.t("update.overlay.notif_denied", "Уведомления для MacComander отключены в macOS. Откройте настройки, чтобы включить пуши снова.")
                        : L10n.t("update.overlay.notif_reset", "После обновления macOS сбросила разрешение на пуш-уведомления. Разрешите их снова или откройте настройки.")
                )
                .font(.system(size: 11))
                .foregroundStyle(appTheme.resolvedSecondaryText)
                .lineLimit(2)
            }
            .frame(maxWidth: 300, alignment: .leading)

            Button(isDenied ? L10n.t("update.overlay.macos_settings", "Настройки macOS") : L10n.t("update.overlay.allow", "Разрешить")) {
                Task { await updater.requestSystemNotificationPermissionAgain() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button(L10n.t("common.settings", "Настройки")) {
                if let openPermissions = updater.onRequestOpenPermissionsSettings {
                    openPermissions()
                } else {
                    onOpenSettings()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                updater.dismissNotificationResetBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
            .buttonStyle(.plain)
            .help(L10n.t("update.overlay.dismiss", "Скрыть уведомление"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
    }

    private func bannerCard(release: AppReleaseInfo) -> some View {
        let hasNotes = !ReleaseNotesFormatter.cleanedLines(from: release.notes).isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(appTheme.resolvedAccentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.f("settings.updates.available_badge", "Доступно обновление v%@", release.version.description))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(appTheme.resolvedPrimaryText)
                    Text(L10n.f("update.overlay.current_version", "Текущая версия: v%@", updater.currentVersion.description))
                        .font(.system(size: 11))
                        .foregroundStyle(appTheme.resolvedSecondaryText)
                }
                Spacer(minLength: 8)
                Button(L10n.t("settings.themes.install", "Установить")) {
                    updater.installAvailableUpdate()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(L10n.t("common.settings", "Настройки")) {
                    if let openUpdates = updater.onRequestOpenUpdatesSettings {
                        openUpdates()
                    } else {
                        onOpenSettings()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    updater.dismissBanner()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appTheme.resolvedSecondaryText)
                }
                .buttonStyle(.plain)
                .help(L10n.t("update.overlay.dismiss", "Скрыть уведомление"))
            }

            if hasNotes {
                Divider().opacity(0.35)
                ReleaseNotesListView(
                    notes: release.notes,
                    theme: appTheme,
                    maxHeight: 110,
                    fontSize: 11.5,
                    selectable: false
                )
            }
        }
        .frame(maxWidth: hasNotes ? 460 : nil, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(progressTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(appTheme.resolvedPrimaryText)
                Spacer(minLength: 8)
                if case .downloading = updater.state {
                    Button(L10n.t("common.cancel", "Отменить")) {
                        updater.cancelUpdate()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                }
            }
            if case .downloading(_, let progress) = updater.state {
                ProgressView(value: progress, total: 1.0)
                    .progressViewStyle(.linear)
            }
        }
        .frame(width: 280)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
    }

    private var progressTitle: String {
        switch updater.state {
        case .downloading(let rel, let progress):
            return L10n.f("update.overlay.downloading_ver", "Загрузка v%@: %d%%", rel.version.description, Int((progress * 100).rounded()))
        case .verifying:
            return L10n.t("update.overlay.verifying", "Проверка подписи и SHA-256...")
        case .installing:
            return L10n.t("update.overlay.installing", "Установка обновления...")
        case .relaunching:
            return L10n.t("update.overlay.relaunching", "Перезапуск приложения...")
        default:
            return L10n.t("update.overlay.updating", "Обновление...")
        }
    }

    private var cardBackground: some View {
        let fill = appTheme.isAdaptiveSystemDefault ? Color(nsColor: .windowBackgroundColor) : appTheme.elevatedBackground.swiftUIColor
        let border = appTheme.isAdaptiveSystemDefault ? Color.primary.opacity(0.16) : appTheme.borderColor.swiftUIColor
        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(fill)
            .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 4)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
    }
}

public extension View {
    /// Подключает оверлей автообновлений и планировщик проверок к корневому окну.
    func workspaceUpdateOverlay(updater: AppUpdateCoordinator, onOpenSettings: @escaping () -> Void) -> some View {
        modifier(WorkspaceUpdateOverlayModifier(updater: updater, onOpenSettings: onOpenSettings))
    }
}
