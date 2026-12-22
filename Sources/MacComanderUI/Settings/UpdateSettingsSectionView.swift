import CoreModels
import SwiftUI

/// Форматирует заметки о релизе GitHub Releases для компактного показа пользователю.
public enum ReleaseNotesFormatter {
    public static func cleanedLines(from rawNotes: String) -> [String] {
        rawNotes
            .components(separatedBy: .newlines)
            .compactMap { rawLine in
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
                for prefix in ["- ", "* ", "• "] where trimmed.hasPrefix(prefix) {
                    let body = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    return body.isEmpty ? nil : body
                }
                return trimmed
            }
    }

    public static func alertMessage(for release: AppReleaseInfo) -> String {
        let lines = cleanedLines(from: release.notes)
        let version = release.version.description
        guard !lines.isEmpty else {
            return L10n.f("settings.updates.alert_no_notes", "Обнаружено новое обновление MacComander v%@. Хотите установить его сейчас?", version)
        }
        let bulletList = lines.prefix(8).map { "• \($0)" }.joined(separator: "\n")
        return L10n.f("settings.updates.alert_with_notes", "Что нового в MacComander v%@:\n%@\n\nУстановить обновление сейчас?", version, bulletList)
    }
}

struct ReleaseNotesListView: View {
    let notes: String
    let theme: AppColorTheme
    var maxHeight: CGFloat = 180
    var fontSize: CGFloat = 12
    var selectable: Bool = true

    var body: some View {
        let lines = ReleaseNotesFormatter.cleanedLines(from: notes)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("settings.updates.whats_new", "Что нового"))
                    .font(.system(size: max(11, fontSize - 0.5), weight: .semibold))
                    .foregroundStyle(theme.resolvedPrimaryText)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            bulletText(line)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: maxHeight)
            }
        }
    }

    @ViewBuilder
    private func bulletText(_ line: String) -> some View {
        let base = Text("• \(line)")
            .font(.system(size: fontSize))
            .foregroundStyle(theme.resolvedSecondaryText)
            .fixedSize(horizontal: false, vertical: true)
        if selectable {
            base.textSelection(.enabled)
        } else {
            base
        }
    }
}

/// Вкладка настроек проверки, скачивания и режима установки обновлений MacComander.
public struct UpdateSettingsSectionView: View {
    @ObservedObject private var settings: AppSettingsStore
    @ObservedObject private var updater: AppUpdateCoordinator
    @Environment(\.interfaceScale) private var interfaceScale

    public init(settings: AppSettingsStore, updater: AppUpdateCoordinator) {
        self.settings = settings
        self.updater = updater
    }

    public var body: some View {
        let theme = settings.activeTheme
        Form {
            Section(L10n.t("settings.updates.status_section", "Состояние и текущая версия")) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("MacComander v\(updater.currentVersion.description)")
                                .font(.system(size: interfaceScale.headlineFontSize, weight: .semibold))
                            if let release = updater.availableRelease {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 7, height: 7)
                                    Text(L10n.f("settings.updates.available_badge", "Доступно обновление v%@", release.version.description))
                                        .font(.system(size: interfaceScale.captionFontSize, weight: .semibold))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.orange.opacity(0.18)))
                                .foregroundStyle(Color.orange)
                            }
                        }
                        Text(statusDescription)
                            .font(.system(size: interfaceScale.captionFontSize))
                            .foregroundStyle(statusColor(theme: theme))
                    }
                    Spacer()
                    actionButtons
                }

                if case .downloading(_, let progress) = updater.state {
                    ProgressView(value: progress, total: 1.0)
                        .progressViewStyle(.linear)
                }

                if let release = updater.availableRelease {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Link(L10n.f("settings.updates.open_release", "Открыть релиз v%@ на GitHub", release.version.description), destination: release.htmlURL)
                                .font(.caption)
                            Spacer()
                            if release.dmgSize > 0 {
                                Text(L10n.formatBytes(release.dmgSize))
                                    .font(.caption)
                                    .foregroundStyle(theme.resolvedSecondaryText)
                            }
                        }
                        ReleaseNotesListView(
                            notes: release.notes,
                            theme: theme,
                            maxHeight: round(180 * interfaceScale.scaleFactor),
                            fontSize: round(12 * interfaceScale.scaleFactor),
                            selectable: true
                        )
                    }
                    .padding(.top, 2)
                }
            }

            Section(L10n.t("settings.updates.options_section", "Параметры автообновления")) {
                Picker(L10n.t("settings.updates.check_interval", "Частота проверки"), selection: $settings.updateCheckInterval) {
                    ForEach(UpdateCheckInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                Picker(L10n.t("settings.updates.install_mode", "Режим установки"), selection: $settings.updateInstallMode) {
                    ForEach(UpdateInstallMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text(modeHelpText)
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)

                Toggle(L10n.t("settings.updates.show_notifications", "Показывать уведомления о новых обновлениях"), isOn: $settings.showUpdateNotifications)
                    .disabled(settings.updateInstallMode == .automatic)
                Text(L10n.t("settings.updates.notifications_hint", "Если уведомления отключены в ручном режиме, о новом обновлении сообщит только значок на вкладке «Обновления» в настройках."))
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)

                Picker(L10n.t("settings.updates.delivery_picker", "Способ уведомления"), selection: $settings.updateNotificationDelivery) {
                    ForEach(UpdateNotificationDelivery.allCases) { delivery in
                        Text(delivery.title).tag(delivery)
                    }
                }
                .disabled(settings.updateInstallMode == .manual && !settings.showUpdateNotifications)

                Text(settings.updateNotificationDelivery.description)
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)

                if settings.updateNotificationDelivery == .systemPush && updater.notificationPermissionStatus != .authorized {
                    HStack {
                        Text(L10n.t("settings.updates.push_permission_required", "Системные пуши требуют разрешения macOS."))
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                        Spacer()
                        Button(L10n.t("settings.updates.open_permissions", "Настроить в «Доступах»")) {
                            settings.pendingSettingsTabSelection = "permissions"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
        .onAppear {
            Task { await updater.refreshNotificationPermissionStatus() }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch updater.state {
        case .downloading:
            Button(L10n.t("common.cancel", "Отменить")) { updater.cancelUpdate() }
                .buttonStyle(.bordered)
        case .checking, .verifying, .installing, .relaunching:
            ProgressView()
                .controlSize(.small)
        default:
            HStack(spacing: 8) {
                Button(L10n.t("settings.updates.check_now", "Проверить сейчас")) {
                    Task { await updater.checkForUpdates(userInitiated: true) }
                }
                .buttonStyle(.bordered)

                if let release = updater.availableRelease {
                    Button(L10n.f("settings.updates.install_version", "Установить v%@", release.version.description)) {
                        updater.installAvailableUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var statusDescription: String {
        switch updater.state {
        case .idle:
            return formattedLastChecked ?? L10n.t("settings.updates.status_never", "Проверка обновлений ещё не выполнялась")
        case .checking:
            return L10n.t("settings.updates.status_checking", "Проверка обновлений на GitHub Releases...")
        case .upToDate(let checkedAt):
            return L10n.f("settings.updates.status_up_to_date", "Установлена актуальная версия (%@)", Self.dateFormatter.string(from: checkedAt))
        case .available(let release):
            return L10n.f("settings.updates.status_available", "Готов к загрузке релиз %@", release.tagName) + (formattedLastChecked.map { " • \($0)" } ?? "")
        case .downloading(_, let progress):
            return L10n.f("settings.updates.status_downloading", "Загрузка обновления: %d%%", Int((progress * 100).rounded()))
        case .verifying:
            return L10n.t("settings.updates.status_verifying", "Проверка контрольной суммы SHA-256 и подписи...")
        case .installing:
            return L10n.t("settings.updates.status_installing", "Подготовка замены приложения...")
        case .relaunching:
            return L10n.t("settings.updates.status_relaunching", "Перезапуск MacComander...")
        case .failed(let message):
            return L10n.f("settings.updates.status_failed", "Ошибка: %@", message)
        }
    }

    private var formattedLastChecked: String? {
        guard let date = updater.lastCheckedAt else { return nil }
        return L10n.f("settings.updates.last_checked", "Последняя проверка: %@", Self.dateFormatter.string(from: date))
    }

    private var modeHelpText: String {
        switch settings.updateInstallMode {
        case .manual:
            return L10n.t("settings.updates.mode_manual_help", "При ручном режиме приложение покажет уведомление (если разрешено) или только значок в настройках.")
        case .automatic:
            return L10n.t("settings.updates.mode_auto_help", "При обнаружении новой версии сразу появится запрос на установку.")
        }
    }

    private func statusColor(theme: AppColorTheme) -> Color {
        if case .failed = updater.state { return .red }
        return theme.resolvedSecondaryText
    }

    private static var dateFormatter: DateFormatter {
        let df = DateFormatter()
        let code = LocalizationManager.shared.currentLanguageCode
        df.locale = Locale(identifier: code == "ru" ? "ru_RU" : code)
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }
}
