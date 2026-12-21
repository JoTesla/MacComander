import AppKit
import CoreModels
import SwiftUI

@MainActor
private final class DiskAccessState: ObservableObject {
    @Published var status: FullDiskAccessStatus = FullDiskAccessService.checkStatus()

    func refresh() {
        status = FullDiskAccessService.checkStatus()
        if status == .granted {
            UserDefaults.standard.set(true, forKey: FullDiskAccessService.previouslyGrantedKey)
        }
    }

    func handleToggleChanged(_ isOn: Bool) {
        if isOn && status != .granted {
            if UserDefaults.standard.bool(forKey: FullDiskAccessService.previouslyGrantedKey) {
                _ = FullDiskAccessService.resetSystemPermissionEntry()
            }
            FullDiskAccessService.openSystemSettings()
        } else if !isOn && status == .granted {
            FullDiskAccessService.openSystemSettings()
        }
        refresh()
    }
}

/// Секция настроек с единым тумблером «Полный доступ к диску» в стиле macOS.
struct DiskAccessSettingsSection: View {
    let theme: AppColorTheme
    @StateObject private var state = DiskAccessState()

    var body: some View {
        let toggleBinding = Binding<Bool>(
            get: { state.status == .granted },
            set: { state.handleToggleChanged($0) }
        )

        Section(L10n.t("settings.permissions.disk_section", "Доступ к диску (macOS)")) {
            Toggle(L10n.t("settings.permissions.disk_toggle", "Полный доступ к диску"), isOn: toggleBinding)
                .toggleStyle(.switch)

            Text(L10n.t("settings.permissions.disk_hint", "Включение открывает раздел «Полный доступ к диску» в Системных настройках."))
                .font(.caption)
                .foregroundStyle(theme.resolvedSecondaryText)
        }
        .onAppear {
            state.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refresh()
        }
    }
}
