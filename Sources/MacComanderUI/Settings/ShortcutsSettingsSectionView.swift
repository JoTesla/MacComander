import CoreModels
import SwiftUI

@MainActor
private final class ShortcutsSectionState: ObservableObject {
    @Published var recordingAction: ShortcutAction?
    @Published var searchQuery = ""
}

/// Раздел «Горячие клавиши» настроек: настраиваемые команды и полный справочник встроенных сочетаний.
public struct ShortcutsSettingsSectionView: View {
    @ObservedObject private var settings: AppSettingsStore
    @Environment(\.interfaceScale) private var interfaceScale
    @StateObject private var state = ShortcutsSectionState()

    public init(settings: AppSettingsStore) {
        self.settings = settings
    }

    public var body: some View {
        let _ = settings.localizationRevision
        let theme = settings.activeTheme
        let conflicts = settings.shortcutConflicts()
        let query = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        VStack(alignment: .leading, spacing: 10) {
            searchBar(theme: theme)

            Form {
                ForEach(ShortcutCategory.allCases) { category in
                    let actions = filteredActions(in: category, query: query)
                    if !actions.isEmpty {
                        Section(category.title) {
                            ForEach(actions) { action in
                                customizableRow(action: action)
                            }
                        }
                    }
                }

                ForEach(BuiltInShortcutGroup.allGroups) { group in
                    let items = filteredBuiltInItems(in: group, query: query)
                    if !items.isEmpty {
                        Section(header: builtInSectionHeader(title: group.title, theme: theme)) {
                            ForEach(items) { item in
                                builtInRow(item: item, theme: theme)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
            .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)

            if !conflicts.isEmpty {
                conflictsBanner(conflicts: conflicts)
            }

            footerBar(theme: theme)
        }
    }

    private func searchBar(theme: AppColorTheme) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.resolvedSecondaryText)
            TextField(
                L10n.t("settings.shortcuts.search_placeholder", "Поиск по действию или сочетанию..."),
                text: $state.searchQuery
            )
            .textFieldStyle(.plain)
            if !state.searchQuery.isEmpty {
                Button {
                    state.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(theme.resolvedSecondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.05) : theme.cardBackground.swiftUIColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.1) : theme.borderColor.swiftUIColor, lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    private func customizableRow(action: ShortcutAction) -> some View {
        HStack {
            Text(action.title)
            Spacer()
            if state.recordingAction == action {
                ShortcutCaptureField(allowModifierlessSpecialKeys: action.allowsModifierlessSpecialKey) { spec in
                    if let spec {
                        settings.setShortcut(spec, for: action)
                    }
                    state.recordingAction = nil
                }
                .frame(width: round(140 * interfaceScale.scaleFactor), height: round(24 * interfaceScale.scaleFactor))
            } else {
                Button(settings.shortcut(for: action).displayString) {
                    state.recordingAction = action
                }
                .buttonStyle(.bordered)
                .font(.system(size: interfaceScale.fontSize, design: .monospaced))
            }
        }
    }

    private func builtInSectionHeader(title: String, theme: AppColorTheme) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Text(L10n.t("settings.shortcuts.builtin_badge", "Встроенные"))
                .font(.system(size: max(10, interfaceScale.captionFontSize - 1), weight: .medium))
                .foregroundStyle(theme.resolvedSecondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.08) : theme.elevatedBackground.swiftUIColor)
                )
        }
    }

    private func builtInRow(item: BuiltInShortcutItem, theme: AppColorTheme) -> some View {
        HStack {
            Text(item.title)
            Spacer()
            Text(item.shortcut)
                .font(.system(size: interfaceScale.fontSize, design: .monospaced))
                .foregroundStyle(theme.resolvedSecondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.isAdaptiveSystemDefault ? Color.primary.opacity(0.06) : theme.elevatedBackground.swiftUIColor)
                )
        }
    }

    private func conflictsBanner(conflicts: [(ShortcutAction, ShortcutAction)]) -> some View {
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

    private func footerBar(theme: AppColorTheme) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("settings.shortcuts.hint", "Нажмите на сочетание, чтобы записать новое. Esc — отмена."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)
                Text(L10n.t("settings.shortcuts.builtin_hint", "Встроенные клавиши показаны для справки и не переназначаются."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText.opacity(0.85))
            }
            Spacer()
            Button(L10n.t("settings.shortcuts.reset", "Сбросить по умолчанию")) {
                state.recordingAction = nil
                settings.resetShortcuts()
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func filteredActions(in category: ShortcutCategory, query: String) -> [ShortcutAction] {
        let actions = ShortcutAction.actions(in: category)
        guard !query.isEmpty else { return actions }
        return actions.filter { action in
            action.title.lowercased().contains(query)
                || settings.shortcut(for: action).displayString.lowercased().contains(query)
                || category.title.lowercased().contains(query)
        }
    }

    private func filteredBuiltInItems(in group: BuiltInShortcutGroup, query: String) -> [BuiltInShortcutItem] {
        guard !query.isEmpty else { return group.items }
        return group.items.filter { item in
            item.title.lowercased().contains(query)
                || item.shortcut.lowercased().contains(query)
                || group.title.lowercased().contains(query)
        }
    }
}
