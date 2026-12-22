import AppKit
import CoreModels
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class LanguageSectionState: ObservableObject {
    @Published var statusMessage = ""
    @Published var isError = false
}

/// Секция «Интерфейс» окна настроек (включая выбор и управление внешними языковыми файлами `.lang`).
struct InterfaceSettingsSectionView: View {
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.interfaceScale) private var interfaceScale
    @StateObject private var langState = LanguageSectionState()

    var body: some View {
        let _ = settings.localizationRevision
        let theme = settings.activeTheme
        let languages = LocalizationManager.shared.availableLanguages

        Form {
            Section(L10n.t("settings.lang.section", "Язык интерфейса")) {
                Picker(L10n.t("settings.lang.picker", "Язык"), selection: $settings.appLanguageCode) {
                    ForEach(languages) { pack in
                        let suffix = pack.isUserProvided ? " (\(L10n.t("settings.lang.user_badge", "пользовательский")))" : ""
                        Text("\(pack.displayName)\(suffix)").tag(pack.code)
                    }
                }

                HStack(spacing: 8) {
                    Button(L10n.t("settings.lang.import", "Импорт (.lang)…")) {
                        importLanguageFile()
                    }
                    Button(L10n.t("settings.lang.export", "Экспорт шаблона…")) {
                        exportLanguageTemplate()
                    }
                    Button(L10n.t("settings.lang.open_folder", "Папка языков")) {
                        openUserLanguagesFolder()
                    }
                    Button(L10n.t("settings.lang.reload", "Обновить")) {
                        settings.reloadLocalizationPacks()
                        langState.isError = false
                        langState.statusMessage = L10n.f(
                            "settings.lang.reloaded",
                            "Список языков обновлён (%d)",
                            LocalizationManager.shared.availableLanguages.count
                        )
                    }
                }

                if !langState.statusMessage.isEmpty {
                    Text(langState.statusMessage)
                        .font(.system(size: interfaceScale.captionFontSize))
                        .foregroundStyle(langState.isError ? Color.red : theme.resolvedSecondaryText)
                }

                Text(L10n.t("settings.lang.hint", "Переводы хранятся в текстовых файлах .lang (key = value)."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }

            Section(L10n.t("settings.interface.toolbar_section", "Верхний тулбар и подсказки")) {
                Toggle(L10n.t("settings.interface.show_toolbar_labels", "Показывать подписи на кнопках и переключателях"), isOn: $settings.showToolbarButtonLabels)
                Picker(L10n.f("settings.interface.tooltip_delay", "Задержка всплывающих подсказок: %d мс", settings.fastTooltipDelayMs), selection: $settings.fastTooltipDelayMs) {
                    Text("150 ms").tag(150)
                    Text("250 ms").tag(250)
                    Text("500 ms").tag(500)
                }
            }

            Section(L10n.t("settings.interface.view_section", "Режимы отображения")) {
                Picker(L10n.t("settings.interface.default_view", "Режим по умолчанию для новых вкладок"), selection: $settings.defaultPaneViewMode) {
                    ForEach(PaneViewMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.f("settings.interface.icons_size", "Размер иконок (Папки): %d pt", settings.iconsViewSize))
                    Slider(
                        value: Binding(
                            get: { Double(settings.iconsViewSize) },
                            set: { settings.iconsViewSize = Int($0.rounded()) }
                        ),
                        in: 48...128,
                        step: 8
                    )
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.f("settings.interface.brief_width", "Ширина колонки (Список): %d pt", settings.briefColumnWidth))
                    Slider(
                        value: Binding(
                            get: { Double(settings.briefColumnWidth) },
                            set: { settings.briefColumnWidth = Int($0.rounded()) }
                        ),
                        in: 140...300,
                        step: 10
                    )
                }
            }

            Section(L10n.t("settings.interface.tabs_section", "Вкладки")) {
                Toggle(L10n.t("settings.interface.show_path_in_title", "Показывать путь к папке в заголовке вкладки"), isOn: $settings.showPathInTabTitle)
                Toggle(L10n.t("settings.interface.show_tab_close", "Показывать кнопку закрытия на вкладках"), isOn: $settings.showTabCloseButtons)
                Toggle(L10n.t("settings.interface.close_middle_click", "Закрывать вкладку нажатием колёсика мыши"), isOn: $settings.closeTabOnMiddleClick)
                Toggle(L10n.t("settings.interface.restore_tabs", "Восстанавливать открытые вкладки при запуске"), isOn: $settings.restoreTabsOnLaunch)
            }

            Section(L10n.t("settings.interface.hidden_section", "Скрытые файлы")) {
                Toggle(L10n.t("settings.interface.hide_ds_store", "Не показывать служебные файлы .DS_Store при отображении скрытых"), isOn: $settings.hideDSStoreFiles)
                Toggle(L10n.t("settings.interface.folders_always_on_top", "Показывать папки всегда сверху"), isOn: $settings.foldersAlwaysOnTop)
                Text(L10n.t("settings.interface.folders_always_on_top_hint", "При выключении папки и файлы сортируются в общем списке."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }

            Section(L10n.t("settings.interface.keyboard_section", "Навигация клавиатурой")) {
                Toggle(L10n.t("settings.interface.go_up_backspace", "Переходить на уровень вверх по Backspace"), isOn: $settings.goUpOnBackspace)
            }

            Section(L10n.t("settings.interface.mouse_section", "Мышь и выделение")) {
                Picker(L10n.t("settings.interface.right_click", "Действие правой кнопки мыши"), selection: $settings.rightClickMode) {
                    ForEach(RightClickMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text(L10n.t("settings.interface.right_click_hint", "В режиме выделения короткий правый клик выделяет файлы."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }

            Section(L10n.t("settings.interface.analyzer_section", "Анализатор диска")) {
                Picker(L10n.t("settings.interface.analyzer_display_mode", "Открывать анализатор диска"), selection: $settings.diskAnalyzerDisplayMode) {
                    ForEach(DiskAnalyzerDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Text(L10n.t("settings.interface.analyzer_mode_hint", "В режиме нижней панели анализатор открывается одной вкладкой рядом с терминалами."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
                Picker(L10n.t("settings.interface.analyzer_path_style", "Стиль строки пути"), selection: $settings.analyzerPathBarStyle) {
                    ForEach(AnalyzerPathBarStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
            }

            Section(L10n.t("settings.interface.note_section", "Примечание")) {
                Text(L10n.t("settings.interface.note_text", "Изменения настроек применяются мгновенно и сохраняются автоматически."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
    }

    private func importLanguageFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "lang") ?? .plainText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try LocalizationManager.shared.importLanguageFile(from: url)
            settings.reloadLocalizationPacks()
            settings.appLanguageCode = imported.code
            langState.isError = false
            langState.statusMessage = L10n.f("settings.lang.imported", "Импортирован язык: %@", imported.displayName)
        } catch {
            langState.isError = true
            langState.statusMessage = error.localizedDescription
        }
    }

    private func exportLanguageTemplate() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(settings.appLanguageCode).lang"
        panel.allowedContentTypes = [UTType(filenameExtension: "lang") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LocalizationManager.shared.exportTemplate(languageCode: settings.appLanguageCode, to: url)
            langState.isError = false
            langState.statusMessage = L10n.f("settings.lang.exported", "Шаблон сохранён: %@", url.lastPathComponent)
        } catch {
            langState.isError = true
            langState.statusMessage = error.localizedDescription
        }
    }

    private func openUserLanguagesFolder() {
        let dir = LocalizationManager.shared.userLanguagesDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
