import AppKit
import CoreModels
import SwiftUI

@MainActor
private final class DiskAccessState: ObservableObject {
    @Published var status: FullDiskAccessStatus = FullDiskAccessService.checkStatus()

    func refresh() {
        status = FullDiskAccessService.checkStatus()
    }
}

/// Секция настроек для выдачи MacComander полного доступа к диску без системных запросов macOS.
struct DiskAccessSettingsSection: View {
    let theme: AppColorTheme
    @StateObject private var state = DiskAccessState()

    var body: some View {
        Section("Доступ к диску (macOS)") {
            HStack {
                Text("Полный доступ к диску")
                Spacer()
                Label(
                    state.status == .granted ? "Предоставлен" : "Не предоставлен",
                    systemImage: state.status == .granted ? "checkmark.shield.fill" : "exclamationmark.shield"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(state.status == .granted ? Color.green : Color.orange)
            }

            HStack(spacing: 8) {
                Button("Открыть «Полный доступ к диску»") {
                    FullDiskAccessService.openSystemSettings()
                }
                .buttonStyle(.borderedProminent)

                Button("Показать в Finder") {
                    FullDiskAccessService.revealAppInFinder()
                }
                .buttonStyle(.bordered)

                Button("Проверить") {
                    state.refresh()
                }
                .buttonStyle(.bordered)
            }

            Text("Выдайте доступ приложению MacComander.app в Системных настройках, чтобы при подсчёте размеров и сканировании ~/Desktop, ~/Documents или /Users не появлялись системные запросы доступа.")
                .font(.caption)
                .foregroundStyle(theme.resolvedSecondaryText)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    state.refresh()
                }
        }
    }
}
