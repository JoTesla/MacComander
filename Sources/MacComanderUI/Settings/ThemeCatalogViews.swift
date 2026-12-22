import CoreModels
import SwiftUI

/// Строка установленной темы с выбором, удалением и контекстным меню.
struct InstalledThemeRow: View {
    let item: AppColorTheme
    let activeTheme: AppColorTheme
    let isSelected: Bool
    let canDelete: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ThemeSwatchView(theme: item, borderColor: activeTheme.borderColor.swiftUIColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1)
                Text(item.source.rawValue)
                    .font(.caption2)
                    .foregroundStyle(activeTheme.resolvedSecondaryText)
            }
            Spacer()
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(activeTheme.resolvedAccentColor)
            }
            if canDelete {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(activeTheme.resolvedSecondaryText)
                }
                .buttonStyle(.borderless)
                .help(L10n.t("settings.themes.delete_help", "Удалить тему"))
            } else {
                Image(systemName: "lock")
                    .font(.caption2)
                    .foregroundStyle(activeTheme.resolvedSecondaryText.opacity(0.6))
                    .help(L10n.t("settings.themes.last_theme_help", "Нельзя удалить последнюю оставшуюся тему"))
            }
        }
        .listRowBackground(isSelected ? activeTheme.selectionBackground.swiftUIColor.opacity(0.45) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button(L10n.t("settings.themes.apply", "Применить"), action: onSelect)
            if canDelete {
                Button(L10n.t("settings.themes.delete_help", "Удалить тему"), role: .destructive, action: onDelete)
            }
        }
    }
}

/// Строка темы в списке онлайн-каталога с превью, установкой и контекстным меню.
struct ThemeCatalogItemRow: View {
    let item: ThemeCatalogItem
    let theme: AppColorTheme
    let cachedPreview: AppColorTheme?
    let isPreviewing: Bool
    let isLoadingPreview: Bool
    let isInstalling: Bool
    let isInstalled: Bool
    let hasAnyPreview: Bool
    let onPreview: () -> Void
    let onCancelPreview: () -> Void
    let onInstall: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let cachedPreview {
                ThemeSwatchView(theme: cachedPreview, borderColor: theme.borderColor.swiftUIColor)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.name).lineLimit(1)
                    if isPreviewing {
                        Image(systemName: "eye.fill")
                            .font(.caption2)
                            .foregroundStyle(theme.resolvedAccentColor)
                    }
                }
                Text(item.subtitle)
                    .font(.caption2)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
            Spacer()
            if isLoadingPreview {
                ProgressView().controlSize(.small)
            } else if isPreviewing {
                Button(L10n.t("common.reset", "Сбросить"), action: onCancelPreview)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if isInstalling {
                ProgressView().controlSize(.small)
            } else if isInstalled {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(theme.resolvedAccentColor)
                    Text(L10n.t("settings.themes.installed_badge", "Установлена"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.resolvedSecondaryText)
                }
            } else {
                Button(L10n.t("settings.themes.install", "Установить"), action: onInstall)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .listRowBackground(isPreviewing ? theme.selectionBackground.swiftUIColor.opacity(0.45) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onPreview)
        .contextMenu {
            Button(L10n.t("settings.themes.preview_action", "Предпросмотр темы"), action: onPreview)
            Button(isInstalled ? L10n.t("settings.themes.reinstall_apply", "Переустановить и применить") : L10n.t("settings.themes.install_apply", "Установить и применить"), action: onInstall)
            if hasAnyPreview {
                Divider()
                Button(L10n.t("settings.themes.reset_preview", "Сбросить предпросмотр"), action: onCancelPreview)
            }
        }
    }
}

/// Баннер активного предпросмотра темы над списком каталога.
struct ThemePreviewBannerView: View {
    let preview: AppColorTheme
    let activeTheme: AppColorTheme
    let onSave: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ThemeSwatchView(theme: preview, borderColor: activeTheme.borderColor.swiftUIColor)
            Text(L10n.f("settings.themes.status_preview", "Предпросмотр: «%@»", preview.name))
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Spacer()
            Button(L10n.t("common.save", "Сохранить"), action: onSave)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button(L10n.t("common.reset", "Сбросить"), action: onReset)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(activeTheme.isAdaptiveSystemDefault ? Color.accentColor.opacity(0.1) : activeTheme.elevatedBackground.swiftUIColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(activeTheme.resolvedAccentColor.opacity(0.55), lineWidth: 1)
        )
    }
}

/// Четырёхцветный мини-свотч цветовой схемы.
struct ThemeSwatchView: View {
    let theme: AppColorTheme
    let borderColor: Color

    var body: some View {
        HStack(spacing: 1) {
            theme.windowBackground.swiftUIColor
            theme.accentColor.swiftUIColor
            theme.syntax.keyword.swiftUIColor
            theme.syntax.string.swiftUIColor
        }
        .frame(width: 28, height: 14)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(borderColor.opacity(0.5), lineWidth: 0.5))
    }
}

/// Левая колонка установленных тем с импортом, выбором и восстановлением встроенных.
struct InstalledThemesColumnView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject var vm: ThemeCatalogViewState
    let onImport: () -> Void

    var body: some View {
        let theme = settings.activeTheme
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("settings.themes.installed", "Установленные темы")).font(.headline)
                Spacer()
                Button(L10n.t("settings.themes.import", "Импорт..."), action: onImport)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            List {
                ForEach(settings.allThemes) { item in
                    let isSelected = settings.previewTheme == nil && settings.activeThemeID == item.id
                    InstalledThemeRow(
                        item: item,
                        activeTheme: theme,
                        isSelected: isSelected,
                        canDelete: settings.canDeleteTheme(item),
                        onSelect: {
                            vm.activePreviewCatalogID = nil
                            settings.activeThemeID = item.id
                        },
                        onDelete: {
                            settings.removeTheme(id: item.id)
                            vm.isError = false
                            vm.statusMessage = L10n.f("settings.themes.deleted", "Удалена тема «%@»", item.name)
                        }
                    )
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
            )

            if !settings.hiddenBuiltinThemeIDs.isEmpty {
                Button(L10n.t("settings.themes.restore", "Восстановить базовые темы")) {
                    settings.restoreDefaultThemes()
                    vm.isError = false
                    vm.statusMessage = L10n.t("settings.themes.restored", "Базовые темы восстановлены")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !vm.statusMessage.isEmpty {
                Text(vm.statusMessage)
                    .font(.caption)
                    .foregroundStyle(vm.isError ? Color.red : theme.resolvedSecondaryText)
                    .lineLimit(2)
            }
        }
    }
}
