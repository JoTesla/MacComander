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
    @Environment(\.interfaceScale) private var interfaceScale
    @StateObject private var recorder = ShortcutRecordingState()

    public init(settings: AppSettingsStore) {
        self.settings = settings
        self._updater = ObservedObject(wrappedValue: settings.updater)
    }

    public var body: some View {
        let _ = settings.localizationRevision
        let windowTitle = L10n.t("settings.window_title", "Настройки приложения «MacComander»")
        let theme = settings.activeTheme
        let initialSize = SettingsWindowPersistence.initialSize()
        let controlSize: ControlSize = interfaceScale == .compact ? .small : (interfaceScale == .extraLarge ? .large : .regular)
        VStack(spacing: 0) {
            settingsTabBar(theme: theme)
            Divider()
                .overlay(theme.isAdaptiveSystemDefault ? Color.clear : theme.borderColor.swiftUIColor)

            Group {
                switch recorder.selectedTab {
                case .interface:
                    InterfaceSettingsSectionView(settings: settings)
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
        .navigationTitle(windowTitle)
        .syncWindowTitle(windowTitle)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.windowBackground.swiftUIColor)
        .foregroundStyle(theme.resolvedPrimaryText)
        .background(SettingsWindowBridge(persistence: recorder.windowPersistence))
        .font(.system(size: interfaceScale.fontSize))
        .controlSize(controlSize)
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                tabButtons(theme: theme)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    tabButtons(theme: theme)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.elevatedBackground.swiftUIColor.opacity(0.8))
    }

    @ViewBuilder
    private func tabButtons(theme: AppColorTheme) -> some View {
        let f = interfaceScale.scaleFactor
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
                            .font(.system(size: round(16 * f), weight: .medium))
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
                    Text(tab.localizedTitle)
                        .font(.system(size: interfaceScale.captionFontSize, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, round(10 * f))
                .padding(.vertical, round(6 * f))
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

    private func tabBackgroundColor(isSelected: Bool, isHovered: Bool, theme: AppColorTheme) -> Color {
        if isSelected {
            return theme.isAdaptiveSystemDefault ? Color.accentColor.opacity(0.14) : theme.cardBackground.swiftUIColor
        }
        if isHovered {
            return theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.06) : theme.cardBackground.swiftUIColor.opacity(0.55)
        }
        return .clear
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
                                    .frame(width: round(140 * interfaceScale.scaleFactor), height: round(24 * interfaceScale.scaleFactor))
                                } else {
                                    Button(settings.shortcut(for: action).displayString) {
                                        recorder.recordingAction = action
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.system(size: interfaceScale.fontSize, design: .monospaced))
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
                    Text(L10n.t("settings.shortcuts.conflicts", "Обнаружены конфликты сочетаний:"))
                        .font(.system(size: interfaceScale.captionFontSize, weight: .semibold))
                        .foregroundStyle(.red)
                    ForEach(Array(conflicts.enumerated()), id: \.offset) { _, pair in
                        Text("• \(L10n.f("settings.shortcuts.conflict_pair", "%@ и %@", pair.0.title, pair.1.title)) (\(settings.shortcut(for: pair.0).displayString))")
                            .font(.system(size: interfaceScale.captionFontSize))
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack {
                Text(L10n.t("settings.shortcuts.hint", "Нажмите на сочетание, чтобы записать новое. Esc — отмена."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
                Spacer()
                Button(L10n.t("settings.shortcuts.reset", "Сбросить по умолчанию")) {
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
