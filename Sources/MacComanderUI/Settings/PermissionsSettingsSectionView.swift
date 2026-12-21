import AppKit
import CoreModels
import SwiftUI

/// Единая вкладка системных разрешений macOS с нативными тумблерами.
struct PermissionsSettingsSectionView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject var updater: AppUpdateCoordinator

    var body: some View {
        let theme = settings.activeTheme
        let notificationToggle = Binding<Bool>(
            get: { updater.notificationPermissionStatus == .authorized },
            set: { isOn in
                if isOn {
                    Task { await updater.requestSystemNotificationPermissionAgain() }
                } else {
                    updater.openSystemNotificationSettings()
                }
            }
        )

        Form {
            DiskAccessSettingsSection(theme: theme)

            Section(L10n.t("settings.permissions.notifications_section", "Системные уведомления (macOS)")) {
                Toggle(L10n.t("settings.permissions.notifications_toggle", "Системные уведомления"), isOn: notificationToggle)
                    .toggleStyle(.switch)

                Text(L10n.t("settings.permissions.notifications_hint", "При включении запрашивается разрешение macOS."))
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
        .onAppear {
            Task { await updater.refreshNotificationPermissionStatus() }
            updater.refreshFullDiskAccessStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await updater.refreshNotificationPermissionStatus() }
            updater.refreshFullDiskAccessStatus()
        }
    }
}
