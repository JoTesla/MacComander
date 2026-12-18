import CoreModels
import SwiftUI

/// Подвкладка настроек автоматического переключения и ротации цветовых схем.
struct ThemeAutomationSettingsView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject private var systemAppearance = SystemAppearanceObserver.shared

    var body: some View {
        let theme = settings.activeTheme
        let systemModeLabel = systemAppearance.isSystemDark ? "тёмный" : "светлый"

        Form {
            Section("Системная тема macOS") {
                Toggle("Следовать системной теме macOS", isOn: $settings.followSystemAppearance)
                    .toggleStyle(.switch)

                Picker("Тема для светлого режима", selection: $settings.lightAppearanceThemeID) {
                    ForEach(settings.allThemes) { item in
                        Text(item.name).tag(item.id)
                    }
                }

                Picker("Тема для тёмного режима", selection: $settings.darkAppearanceThemeID) {
                    ForEach(settings.allThemes) { item in
                        Text(item.name).tag(item.id)
                    }
                }

                Text("Сейчас в macOS активен \(systemModeLabel) режим. Для каждого режима можно выбрать любую установленную тему; при смене оформления системы MacComander переключится автоматически.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }

            Section("Ротация тем при запуске") {
                Toggle("Менять тему при каждом запуске", isOn: $settings.themeRotationOnLaunch)
                    .toggleStyle(.switch)

                Picker("Порядок выбора", selection: $settings.themeRotationMode) {
                    ForEach(ThemeRotationMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!settings.themeRotationOnLaunch)

                if settings.allThemes.count <= 1 {
                    Text("Для ротации установите или оставьте минимум две темы в разделе «Темы и каталог».")
                        .font(.caption)
                        .foregroundStyle(theme.resolvedSecondaryText)
                } else {
                    Text("При каждом запуске приложения включается следующая по списку или случайная тема из установленных. Включение ротации отключает следование системной теме.")
                        .font(.caption)
                        .foregroundStyle(theme.resolvedSecondaryText)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
