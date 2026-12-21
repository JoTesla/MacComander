import AppKit
import CoreModels
import SwiftUI

@MainActor
private final class ShortcutRecordingState: ObservableObject {
    @Published var recordingAction: ShortcutAction?
    @Published var selectedTab: SettingsTab = .interface
    @Published var hoveredTab: SettingsTab?
    let windowPersistence = SettingsWindowPersistence()
}

/// Окно настроек MacComander (`Cmd+,`): Интерфейс, Горячие клавиши и Цветовые схемы.
public struct SettingsWindowView: View {
    @ObservedObject private var settings: AppSettingsStore
    @ObservedObject private var updater: AppUpdateCoordinator
    @StateObject private var recorder = ShortcutRecordingState()

    public init(settings: AppSettingsStore) {
        self.settings = settings
        self._updater = ObservedObject(wrappedValue: settings.updater)
    }

    public var body: some View {
        let theme = settings.activeTheme
        let initialSize = SettingsWindowPersistence.initialSize()
        VStack(spacing: 0) {
            settingsTabBar(theme: theme)
            Divider()
                .overlay(theme.isAdaptiveSystemDefault ? Color.clear : theme.borderColor.swiftUIColor)

            Group {
                switch recorder.selectedTab {
                case .interface:
                    tabsSection(theme: theme)
                case .toolbar:
                    ToolbarSettingsSectionView(settings: settings, toolbarConfig: settings.toolbarConfig)
                case .shortcuts:
                    shortcutsSection(theme: theme)
                case .themes:
                    ThemeSettingsSectionView(settings: settings)
                case .updates:
                    UpdateSettingsSectionView(settings: settings, updater: updater)
                case .permissions:
                    PermissionsSettingsSectionView(settings: settings, updater: updater)
                case .about:
                    AboutSettingsSectionView(updater: updater, theme: theme)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(
            minWidth: SettingsWindowPersistence.minSize.width,
            idealWidth: initialSize.width,
            maxWidth: .infinity,
            minHeight: SettingsWindowPersistence.minSize.height,
            idealHeight: initialSize.height,
            maxHeight: .infinity
        )
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.windowBackground.swiftUIColor)
        .foregroundStyle(theme.resolvedPrimaryText)
        .background(SettingsWindowBridge(persistence: recorder.windowPersistence))
        .applyMacComanderTheme(theme, applyWindowBackground: true)
        .onAppear {
            recorder.windowPersistence.prepareForReappear()
            applyPendingTabSelection(settings.pendingSettingsTabSelection)
        }
        .onReceive(settings.$pendingSettingsTabSelection) { requested in
            applyPendingTabSelection(requested)
        }
        .onDisappear { settings.cancelThemePreview() }
    }

    private func applyPendingTabSelection(_ requested: String?) {
        if requested == "toolbar" { recorder.selectedTab = .toolbar; settings.pendingSettingsTabSelection = nil }
        else if requested == "updates" { recorder.selectedTab = .updates; settings.pendingSettingsTabSelection = nil }
        else if requested == "permissions" { recorder.selectedTab = .permissions; settings.pendingSettingsTabSelection = nil }
        else if requested == "about" { recorder.selectedTab = .about; settings.pendingSettingsTabSelection = nil }
    }

    private func settingsTabBar(theme: AppColorTheme) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                let isSelected = recorder.selectedTab == tab
                let isHovered = recorder.hoveredTab == tab
                let tabShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                Button {
                    recorder.selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 16, weight: .medium))
                            if tab == .updates && updater.hasAvailableUpdate {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 5, y: -2)
                            } else if tab == .permissions && (updater.isFullDiskAccessResetBannerVisible || updater.isNotificationResetBannerVisible) {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 5, y: -2)
                            }
                        }
                        Text(tab.rawValue)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(isSelected ? theme.resolvedAccentColor : (isHovered ? theme.resolvedPrimaryText : theme.resolvedSecondaryText))
                    .background(
                        tabShape.fill(tabBackgroundColor(isSelected: isSelected, isHovered: isHovered, theme: theme))
                    )
                    .overlay(
                        tabShape.strokeBorder(
                            isSelected ? theme.resolvedAccentColor.opacity(0.45) : Color.clear,
                            lineWidth: 1
                        )
                    )
                    .contentShape(tabShape)
                }
                .buttonStyle(.plain)
                .contentShape(tabShape)
                .onHover { hovered in
                    recorder.hoveredTab = hovered ? tab : (recorder.hoveredTab == tab ? nil : recorder.hoveredTab)
                }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.elevatedBackground.swiftUIColor.opacity(0.8))
    }

    private func tabBackgroundColor(isSelected: Bool, isHovered: Bool, theme: AppColorTheme) -> Color {
        if isSelected {
            return theme.isAdaptiveSystemDefault ? Color.accentColor.opacity(0.14) : theme.cardBackground.swiftUIColor
        }
        if isHovered {
            return theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.06) : theme.cardBackground.swiftUIColor.opacity(0.55)
        }
        return .clear
    }

    private func tabsSection(theme: AppColorTheme) -> some View {
        Form {
            Section("Панель инструментов и подсказки") {
                Toggle("Показывать маленькие подписи под кнопками тулбара", isOn: $settings.showToolbarButtonLabels)
                Picker("Задержка всплывающих подсказок", selection: $settings.fastTooltipDelayMs) {
                    Text("150 мс (мгновенно)").tag(150)
                    Text("250 мс (быстро)").tag(250)
                    Text("500 мс (умеренно)").tag(500)
                }
            }
            Section("Режимы отображения файлов (Таблица / Список / Папки)") {
                Picker("Вид для новых вкладок", selection: $settings.defaultPaneViewMode) {
                    ForEach(PaneViewMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Размер значков в виде «Папки»: \(settings.iconsViewSize) pt")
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
                    Text("Ширина колонки в виде «Список»: \(settings.briefColumnWidth) pt")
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
            Section("Поведение вкладок") {
                Toggle("Показывать путь и источник в заголовке вкладки", isOn: $settings.showPathInTabTitle)
                Toggle("Показывать кнопку закрытия (×) на вкладках", isOn: $settings.showTabCloseButtons)
                Toggle("Закрывать вкладку средней кнопкой мыши", isOn: $settings.closeTabOnMiddleClick)
                Toggle("Восстанавливать открытые вкладки при запуске", isOn: $settings.restoreTabsOnLaunch)
            }
            Section("Скрытые файлы") {
                Toggle("Не показывать служебные файлы .DS_Store при отображении скрытых", isOn: $settings.hideDSStoreFiles)
            }
            Section("Навигация клавиатурой") {
                Toggle("Переходить на уровень вверх по Backspace", isOn: $settings.goUpOnBackspace)
                Text("При активном быстром фильтре Backspace всегда стирает последний символ, не выходя из папки.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
            Section("Управление мышью") {
                Picker("Правая кнопка мыши", selection: $settings.rightClickMode) {
                    ForEach(RightClickMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text("В режиме выделения короткий правый клик и перетаскивание выделяют файлы, а удержание (~0,4 с) или Ctrl+ПКМ открывает контекстное меню.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
            Section("Примечание") {
                Text("Закреплённые (Locked) и единственная вкладка панели не закрываются средней кнопкой мыши.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
    }

    private func shortcutsSection(theme: AppColorTheme) -> some View {
        let conflicts = settings.shortcutConflicts()
        return VStack(alignment: .leading, spacing: 12) {
            Form {
                ForEach(ShortcutCategory.allCases) { category in
                    Section(category.title) {
                        ForEach(ShortcutAction.actions(in: category)) { action in
                            HStack {
                                Text(action.title)
                                Spacer()
                                if recorder.recordingAction == action {
                                    ShortcutCaptureField(allowModifierlessSpecialKeys: action.allowsModifierlessSpecialKey) { spec in
                                        if let spec {
                                            settings.setShortcut(spec, for: action)
                                        }
                                        recorder.recordingAction = nil
                                    }
                                    .frame(width: 140, height: 24)
                                } else {
                                    Button(settings.shortcut(for: action).displayString) {
                                        recorder.recordingAction = action
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.system(.body, design: .monospaced))
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
            .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)

            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Обнаружены конфликты сочетаний:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    ForEach(Array(conflicts.enumerated()), id: \.offset) { _, pair in
                        Text("• \(pair.0.title) и \(pair.1.title) (\(settings.shortcut(for: pair.0).displayString))")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack {
                Text("Нажмите на сочетание, чтобы записать новое. Esc — отмена.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
                Spacer()
                Button("Сбросить") {
                    recorder.recordingAction = nil
                    settings.resetShortcuts()
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}
