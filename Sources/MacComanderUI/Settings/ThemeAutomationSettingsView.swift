import CoreModels
import SwiftUI

/// Подвкладка настроек автоматического переключения и ротации цветовых схем.
struct ThemeAutomationSettingsView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject private var systemAppearance = SystemAppearanceObserver.shared

    var body: some View {
        let theme = settings.activeTheme
        let systemModeLabel = systemAppearance.isSystemDark
            ? L10n.t("settings.themes.system_dark", "тёмный")
            : L10n.t("settings.themes.system_light", "светлый")

        Form {
            Section(L10n.t("settings.themes.system_section", "Системная тема macOS")) {
                Toggle(L10n.t("settings.themes.follow_system", "Следовать системной теме macOS"), isOn: $settings.followSystemAppearance)
                    .toggleStyle(.switch)

                Picker(L10n.t("settings.themes.light_theme", "Тема для светлого режима"), selection: $settings.lightAppearanceThemeID) {
                    ForEach(settings.allThemes) { item in
                        Text(item.name).tag(item.id)
                    }
                }

                Picker(L10n.t("settings.themes.dark_theme", "Тема для тёмного режима"), selection: $settings.darkAppearanceThemeID) {
                    ForEach(settings.allThemes) { item in
                        Text(item.name).tag(item.id)
                    }
                }

                Text(L10n.f("settings.themes.system_hint", "Сейчас в macOS активен %@ режим.", systemModeLabel))
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }

            Section(L10n.t("settings.themes.rotation_section", "Ротация тем при запуске")) {
                Toggle(L10n.t("settings.themes.rotation_toggle", "Менять тему при каждом запуске"), isOn: $settings.themeRotationOnLaunch)
                    .toggleStyle(.switch)

                Picker(L10n.t("settings.themes.rotation_mode", "Порядок выбора"), selection: $settings.themeRotationMode) {
                    ForEach(ThemeRotationMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!settings.themeRotationOnLaunch)

                if settings.allThemes.count <= 1 {
                    Text(L10n.t("settings.themes.rotation_need_two", "Для ротации установите минимум две темы."))
                        .font(.caption)
                        .foregroundStyle(theme.resolvedSecondaryText)
                } else {
                    Text(L10n.t("settings.themes.rotation_hint", "При каждом запуске включается следующая или случайная тема."))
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
