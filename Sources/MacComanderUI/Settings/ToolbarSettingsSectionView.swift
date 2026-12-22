import CoreModels
import SwiftUI

/// Состояние фильтрации и поиска в разделе «Кнопки тулбара».
@MainActor
private final class ToolbarSettingsViewState: ObservableObject {
    @Published var searchQuery = ""
    @Published var selectedCategory: ToolbarItemCategory? = nil
}

/// Раздел настроек для управления видимостью и порядком кнопок верхнего тулбара.
struct ToolbarSettingsSectionView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject var toolbarConfig: ToolbarConfigurationStore
    @Environment(\.interfaceScale) private var interfaceScale
    @StateObject private var vm = ToolbarSettingsViewState()

    private var isFiltering: Bool {
        !vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.selectedCategory != nil
    }

    private var filteredItems: [ToolbarItemID] {
        let query = vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return toolbarConfig.orderedItems.filter { item in
            if let category = vm.selectedCategory, item.category != category {
                return false
            }
            guard !query.isEmpty else { return true }
            return item.title.lowercased().contains(query)
                || item.tooltip.lowercased().contains(query)
                || item.category.title.lowercased().contains(query)
        }
    }

    var body: some View {
        let theme = settings.activeTheme
        VStack(alignment: .leading, spacing: 10) {
            filterHeader(theme: theme)
            listContent(theme: theme)
            footerBar(theme: theme)
        }
        .frame(maxWidth: round(620 * interfaceScale.scaleFactor), maxHeight: .infinity)
        .foregroundStyle(theme.resolvedPrimaryText)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func filterHeader(theme: AppColorTheme) -> some View {
        HStack(spacing: 8) {
            TextField(L10n.t("settings.toolbar.search_placeholder", "Поиск кнопки…"), text: $vm.searchQuery)
                .textFieldStyle(.roundedBorder)

            Picker(L10n.t("settings.toolbar.category_all", "Категория"), selection: $vm.selectedCategory) {
                Text(L10n.t("settings.toolbar.category_all", "Все")).tag(Optional<ToolbarItemCategory>.none)
                ForEach(ToolbarItemCategory.allCases) { category in
                    Text(category.title).tag(Optional<ToolbarItemCategory>.some(category))
                }
            }
            .labelsHidden()
            .frame(width: round(140 * interfaceScale.scaleFactor))

            Button(L10n.t("settings.toolbar.reset", "Сбросить по умолчанию")) {
                toolbarConfig.resetToDefaults()
            }
            .buttonStyle(.bordered)
        }
    }

    private func listContent(theme: AppColorTheme) -> some View {
        let items = filteredItems
        return Group {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(theme.resolvedSecondaryText)
                    Text(L10n.t("settings.toolbar.empty", "Кнопки по запросу не найдены"))
                        .foregroundStyle(theme.resolvedSecondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.08) : theme.borderColor.swiftUIColor.opacity(0.6),
                            lineWidth: 1
                        )
                )
            } else {
                List {
                    ForEach(items) { item in
                        row(for: item, theme: theme, allowReorder: !isFiltering)
                    }
                    .onMove { source, destination in
                        guard !isFiltering else { return }
                        toolbarConfig.moveItems(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.08) : theme.borderColor.swiftUIColor.opacity(0.6),
                            lineWidth: 1
                        )
                )
            }
        }
    }

    private func row(for item: ToolbarItemID, theme: AppColorTheme, allowReorder: Bool) -> some View {
        let enabledBinding = Binding<Bool>(
            get: { toolbarConfig.isEnabled(item) },
            set: { toolbarConfig.setEnabled(item, $0) }
        )
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(theme.resolvedSecondaryText.opacity(allowReorder ? 0.85 : 0.25))
                .frame(width: 14)

            Toggle("", isOn: enabledBinding)
                .toggleStyle(.checkbox)
                .labelsHidden()

            Image(systemName: item.symbolName)
                .font(.system(size: round(14 * interfaceScale.scaleFactor), weight: .medium))
                .foregroundStyle(toolbarConfig.isEnabled(item) ? theme.resolvedAccentColor : theme.resolvedSecondaryText)
                .frame(width: round(22 * interfaceScale.scaleFactor))

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: interfaceScale.fontSize, weight: .medium))
                    .lineLimit(1)
                Text(item.tooltip)
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(1)
            }

            Spacer()

            Text(item.category.title)
                .font(.system(size: max(9, interfaceScale.captionFontSize - 1), weight: .medium))
                .foregroundStyle(theme.resolvedSecondaryText)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.06) : theme.elevatedBackground.swiftUIColor)
                )
        }
        .padding(.vertical, 2)
        .listRowBackground(Color.clear)
    }

    private func footerBar(theme: AppColorTheme) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(L10n.f("settings.toolbar.active_count", "Активно кнопок: %d из %d", toolbarConfig.enabledItems.count, ToolbarItemID.allCases.count))
                    .font(.system(size: interfaceScale.captionFontSize).monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
                Spacer()
                if isFiltering {
                    Text(L10n.t("settings.toolbar.filter_hint", "Очистите поиск и фильтр, чтобы менять порядок перетаскиванием."))
                        .font(.system(size: interfaceScale.captionFontSize))
                        .foregroundStyle(theme.resolvedSecondaryText)
                } else {
                    Text(L10n.t("settings.toolbar.drag_hint", "Перетаскивайте строки, чтобы изменить порядок кнопок."))
                        .font(.system(size: interfaceScale.captionFontSize))
                        .foregroundStyle(theme.resolvedSecondaryText)
                }
            }
            Text(L10n.t("settings.toolbar.shortcut_note", "Окно настроек всегда доступно по ⌘, и через меню приложения, даже если скрыть кнопку «Настройки»."))
                .font(.system(size: max(9, interfaceScale.captionFontSize - 1)))
                .foregroundStyle(theme.resolvedSecondaryText.opacity(0.85))
        }
    }
}
