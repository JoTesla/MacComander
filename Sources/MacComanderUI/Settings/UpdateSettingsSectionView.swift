import CoreModels
import SwiftUI

/// Вкладка настроек проверки, скачивания и режима установки обновлений MacComander.
public struct UpdateSettingsSectionView: View {
    @ObservedObject private var settings: AppSettingsStore
    @ObservedObject private var updater: AppUpdateCoordinator

    public init(settings: AppSettingsStore, updater: AppUpdateCoordinator) {
        self.settings = settings
        self.updater = updater
    }

    public var body: some View {
        let theme = settings.activeTheme
        Form {
            Section("Состояние и текущая версия") {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("MacComander v\(updater.currentVersion.description)")
                                .font(.headline)
                            if let release = updater.availableRelease {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 7, height: 7)
                                    Text("Доступно обновление v\(release.version.description)")
                                        .font(.caption.weight(.semibold))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.orange.opacity(0.18)))
                                .foregroundStyle(Color.orange)
                            }
                        }
                        Text(statusDescription)
                            .font(.caption)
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
                            Link("Открыть релиз v\(release.version.description) на GitHub", destination: release.htmlURL)
                                .font(.caption)
                            Spacer()
                            if release.dmgSize > 0 {
                                Text(ByteCountFormatter.string(fromByteCount: release.dmgSize, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(theme.resolvedSecondaryText)
                            }
                        }
                        if !release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(release.notes.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.caption)
                                .foregroundStyle(theme.resolvedSecondaryText)
                                .lineLimit(5)
                        }
                    }
                    .padding(.top, 2)
                }
            }

            Section("Параметры автообновления") {
                Picker("Частота проверки", selection: $settings.updateCheckInterval) {
                    ForEach(UpdateCheckInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                Picker("Режим установки", selection: $settings.updateInstallMode) {
                    ForEach(UpdateInstallMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text(modeHelpText)
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)

                Toggle("Показывать уведомления о новых обновлениях", isOn: $settings.showUpdateNotifications)
                    .disabled(settings.updateInstallMode == .automatic)
                Text("Если уведомления отключены в ручном режиме, о новом обновлении сообщит только значок на вкладке «Обновления» в настройках.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)

                Picker("Способ уведомления", selection: $settings.updateNotificationDelivery) {
                    ForEach(UpdateNotificationDelivery.allCases) { delivery in
                        Text(delivery.title).tag(delivery)
                    }
                }
                .disabled(settings.updateInstallMode == .manual && !settings.showUpdateNotifications)

                Text(settings.updateNotificationDelivery.description)
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)

                if settings.updateNotificationDelivery == .systemPush {
                    systemPushStatusRow(theme: theme)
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
            Button("Отменить") { updater.cancelUpdate() }
                .buttonStyle(.bordered)
        case .checking, .verifying, .installing, .relaunching:
            ProgressView()
                .controlSize(.small)
        default:
            HStack(spacing: 8) {
                Button("Проверить сейчас") {
                    Task { await updater.checkForUpdates(userInitiated: true) }
                }
                .buttonStyle(.bordered)

                if let release = updater.availableRelease {
                    Button("Установить v\(release.version.description)") {
                        updater.installAvailableUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    @ViewBuilder
    private func systemPushStatusRow(theme: AppColorTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(permissionStatusTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(permissionStatusColor(theme: theme))
                Spacer()
                if updater.notificationPermissionStatus == .notDetermined {
                    Button("Разрешить уведомления") {
                        Task { await updater.requestSystemNotificationPermissionAgain() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                if updater.notificationPermissionStatus == .authorized {
                    Button("Проверить пуш") {
                        Task { await updater.sendTestPushNotification() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("Настройки macOS") {
                    updater.openSystemNotificationSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if let message = updater.testPushStatusMessage {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
        }
        .padding(.top, 2)
    }

    private var permissionStatusTitle: String {
        switch updater.notificationPermissionStatus {
        case .authorized:
            return "Разрешение macOS: включено"
        case .notDetermined:
            return "Разрешение macOS: требуется подтверждение"
        case .denied:
            return "Разрешение macOS: отключено"
        case .unavailable:
            return "Системные пуши доступны в собранном MacComander.app"
        }
    }

    private func permissionStatusColor(theme: AppColorTheme) -> Color {
        switch updater.notificationPermissionStatus {
        case .authorized:
            return .green
        case .notDetermined:
            return .orange
        case .denied:
            return .red
        case .unavailable:
            return theme.resolvedSecondaryText
        }
    }

    private var statusDescription: String {
        switch updater.state {
        case .idle:
            return formattedLastChecked ?? "Проверка обновлений ещё не выполнялась"
        case .checking:
            return "Проверка обновлений на GitHub Releases..."
        case .upToDate(let checkedAt):
            return "Установлена актуальная версия (\(Self.dateFormatter.string(from: checkedAt)))"
        case .available(let release):
            return "Готов к загрузке релиз \(release.tagName)" + (formattedLastChecked.map { " • \($0)" } ?? "")
        case .downloading(_, let progress):
            return "Загрузка обновления: \(Int((progress * 100).rounded()))%"
        case .verifying:
            return "Проверка контрольной суммы SHA-256 и подписи..."
        case .installing:
            return "Подготовка замены приложения..."
        case .relaunching:
            return "Перезапуск MacComander..."
        case .failed(let message):
            return "Ошибка: \(message)"
        }
    }

    private var formattedLastChecked: String? {
        guard let date = updater.lastCheckedAt else { return nil }
        return "Последняя проверка: \(Self.dateFormatter.string(from: date))"
    }

    private var modeHelpText: String {
        switch settings.updateInstallMode {
        case .manual:
            return "При ручном режиме приложение покажет уведомление (если разрешено) или только значок в настройках."
        case .automatic:
            return "При обнаружении новой версии сразу появится запрос «Обнаружено новое обновление. Хотите установить его сейчас?»."
        }
    }

    private func statusColor(theme: AppColorTheme) -> Color {
        if case .failed = updater.state { return .red }
        return theme.resolvedSecondaryText
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "ru_RU")
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()
}
