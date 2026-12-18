import AppKit
import CoreModels
import SwiftUI

@MainActor
private final class DiskAccessState: ObservableObject {
    @Published var status: FullDiskAccessStatus = FullDiskAccessService.checkStatus()
    @Published var hintMessage: String?

    func refresh() {
        status = FullDiskAccessService.checkStatus()
        if status == .granted {
            UserDefaults.standard.set(true, forKey: FullDiskAccessService.previouslyGrantedKey)
            hintMessage = nil
        }
    }

    func resetAndOpenSettings() {
        let resetSucceeded = FullDiskAccessService.resetSystemPermissionEntry()
        FullDiskAccessService.openSystemSettings()
        refresh()
        if resetSucceeded {
            hintMessage = "Запись доступа сброшена. Добавьте MacComander.app кнопкой «+» в открывшемся окне и перезапустите приложение."
        } else {
            hintMessage = "Не удалось автоматически сбросить запись доступа. Удалите MacComander.app кнопкой «−» в списке, добавьте заново через «+» и перезапустите приложение."
        }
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

                if state.status == .notGranted {
                    Button("Сбросить запись") {
                        state.resetAndOpenSettings()
                    }
                    .buttonStyle(.bordered)
                }
            }

            Text("Выдайте доступ приложению MacComander.app в Системных настройках, чтобы при подсчёте размеров и сканировании ~/Desktop, ~/Documents или /Users не появлялись системные запросы доступа.")
                .font(.caption)
                .foregroundStyle(theme.resolvedSecondaryText)

            if state.status == .notGranted {
                Text(
                    state.hintMessage
                        ?? "Если MacComander.app уже включён в списке, но статус остаётся «Не предоставлен» (например, после обновления версии приложения), нажмите «Сбросить запись», заново добавьте MacComander.app в список и перезапустите приложение."
                )
                .font(.caption)
                .foregroundStyle(Color.orange)
            }
        }
        .onAppear {
            state.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refresh()
        }
    }
}
