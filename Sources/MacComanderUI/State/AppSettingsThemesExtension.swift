import CoreModels
import Foundation

extension AppSettingsStore {
    /// Список видимых тем: базовая адаптивная всегда остаётся, остальные встроенные и кастомные фильтруются.
    public var allThemes: [AppColorTheme] {
        let visibleBuiltins = AppColorTheme.builtinThemes.filter {
            $0.isAdaptiveSystemDefault || !hiddenBuiltinThemeIDs.contains($0.id)
        }
        return visibleBuiltins + customThemes
    }

    public var activeTheme: AppColorTheme {
        previewTheme ?? allThemes.first(where: { $0.id == activeThemeID }) ?? .pearcleanerAdaptive
    }

    /// Проверяет, можно ли удалить тему (базовая `Pearcleaner Adaptive` защищена от удаления).
    public func canDeleteTheme(_ theme: AppColorTheme) -> Bool {
        !theme.isAdaptiveSystemDefault
    }

    /// Включает временный предпросмотр темы без сохранения в `UserDefaults`.
    public func startThemePreview(_ theme: AppColorTheme) {
        previewTheme = theme
    }

    /// Сбрасывает временный предпросмотр и возвращает сохранённую тему.
    public func cancelThemePreview() {
        previewTheme = nil
    }

    /// Фиксирует предпросматриваемую тему как установленную и активную.
    public func commitThemePreview() {
        guard let theme = previewTheme else { return }
        previewTheme = nil
        installTheme(theme, activate: true)
    }

    /// Добавляет или обновляет пользовательскую тему и опционально делает её активной.
    public func installTheme(_ theme: AppColorTheme, activate: Bool = true) {
        hiddenBuiltinThemeIDs.remove(theme.id)
        if let idx = customThemes.firstIndex(where: { $0.id == theme.id }) {
            customThemes[idx] = theme
        } else if !AppColorTheme.builtinThemes.contains(where: { $0.id == theme.id }) {
            customThemes.append(theme)
        }
        if activate {
            previewTheme = nil
            activeThemeID = theme.id
        }
    }

    /// Удаляет загруженную тему или скрывает дополнительную встроенную тему, кроме базовой.
    public func removeTheme(id: String) {
        guard id != AppColorTheme.pearcleanerAdaptive.id else { return }
        if AppColorTheme.builtinThemes.contains(where: { $0.id == id }) {
            hiddenBuiltinThemeIDs.insert(id)
        }
        customThemes.removeAll { $0.id == id }
        if previewTheme?.id == id {
            previewTheme = nil
        }
        if activeThemeID == id {
            activeThemeID = AppColorTheme.pearcleanerAdaptive.id
        }
    }

    public func removeCustomTheme(id: String) {
        removeTheme(id: id)
    }

    /// Восстанавливает скрытые встроенные темы.
    public func restoreDefaultThemes() {
        hiddenBuiltinThemeIDs.removeAll()
    }
}
