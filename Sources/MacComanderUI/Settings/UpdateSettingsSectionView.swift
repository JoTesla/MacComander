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
            return "Обнаружено новое обновление MacComander v\(version). Хотите установить его сейчас?"
        }
        let bulletList = lines.prefix(8).map { "• \($0)" }.joined(separator: "\n")
        return "Что нового в MacComander v\(version):\n\(bulletList)\n\nУстановить обновление сейчас?"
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
                Text("Что нового")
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
                        ReleaseNotesListView(
                            notes: release.notes,
                            theme: theme,
                            maxHeight: 180,
                            fontSize: 12,
                            selectable: true
                        )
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

                if settings.updateNotificationDelivery == .systemPush && updater.notificationPermissionStatus != .authorized {
                    HStack {
                        Text("Системные пуши требуют разрешения macOS.")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                        Spacer()
                        Button("Настроить в «Доступах»") {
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
