import CoreModels
import Foundation

extension AppSettingsStore {
    /// Список видимых тем: скрытые встроенные исключаются; если скрыты все, возвращается базовая.
    public var allThemes: [AppColorTheme] {
        let visibleBuiltins = AppColorTheme.builtinThemes.filter { !hiddenBuiltinThemeIDs.contains($0.id) }
        let combined = visibleBuiltins + customThemes
        return combined.isEmpty ? [.macComanderAdaptive] : combined
    }

    public var activeTheme: AppColorTheme {
        let themes = allThemes
        return previewTheme ?? themes.first(where: { $0.id == activeThemeID }) ?? themes.first ?? .macComanderAdaptive
    }

    /// Проверяет, можно ли удалить тему (замораживается только последняя оставшаяся тема).
    public func canDeleteTheme(_ theme: AppColorTheme) -> Bool {
        let themes = allThemes
        return themes.count > 1 && themes.contains(where: { $0.id == theme.id })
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

    /// Удаляет установленную или скрывает встроенную тему, пока остаётся больше одной темы.
    public func removeTheme(id: String) {
        let current = allThemes
        guard current.count > 1, let removedIndex = current.firstIndex(where: { $0.id == id }) else { return }
        if AppColorTheme.builtinThemes.contains(where: { $0.id == id }) {
            hiddenBuiltinThemeIDs.insert(id)
        }
        customThemes.removeAll { $0.id == id }
        if previewTheme?.id == id {
            previewTheme = nil
        }
        let remaining = allThemes
        let fallback = remaining[min(removedIndex, remaining.count - 1)]
        if activeThemeID == id {
            activeThemeID = fallback.id
        }
        if lightAppearanceThemeID == id {
            lightAppearanceThemeID = preferredDefaultLightThemeID(in: remaining, fallback: fallback.id)
        }
        if darkAppearanceThemeID == id {
            darkAppearanceThemeID = preferredDefaultDarkThemeID(in: remaining, fallback: fallback.id)
        }
        if followSystemAppearance {
            applySystemAppearanceTheme(isSystemDark: systemIsDarkProvider())
        }
    }

    public func removeCustomTheme(id: String) {
        removeTheme(id: id)
    }

    /// Восстанавливает скрытые встроенные темы.
    public func restoreDefaultThemes() {
        hiddenBuiltinThemeIDs.removeAll()
    }

    /// Возвращает идентификатор темы для светлого или тёмного режима macOS.
    public func resolvedSystemThemeID(isSystemDark: Bool) -> String {
        let themes = allThemes
        let desiredID = isSystemDark ? darkAppearanceThemeID : lightAppearanceThemeID
        if themes.contains(where: { $0.id == desiredID }) {
            return desiredID
        }
        return themes.first?.id ?? AppColorTheme.macComanderAdaptive.id
    }

    /// Переключает активную тему в соответствии с текущим режимом macOS.
    public func applySystemAppearanceTheme(isSystemDark: Bool) {
        let targetID = resolvedSystemThemeID(isSystemDark: isSystemDark)
        if activeThemeID != targetID {
            activeThemeID = targetID
        }
    }

    /// Применяет политику автоматического выбора темы при запуске приложения.
    public func applyStartupThemePolicy(
        isSystemDark: Bool? = nil,
        randomIndex: ((Int) -> Int)? = nil
    ) {
        if followSystemAppearance {
            applySystemAppearanceTheme(isSystemDark: isSystemDark ?? systemIsDarkProvider())
            return
        }
        guard themeRotationOnLaunch else { return }
        let themes = allThemes
        guard themes.count > 1 else { return }
        switch themeRotationMode {
        case .sequential:
            if let currentIndex = themes.firstIndex(where: { $0.id == activeThemeID }) {
                activeThemeID = themes[(currentIndex + 1) % themes.count].id
            } else {
                activeThemeID = themes[0].id
            }
        case .random:
            let candidates = themes.filter { $0.id != activeThemeID }
            let pool = candidates.isEmpty ? themes : candidates
            let picked = randomIndex?(pool.count) ?? Int.random(in: 0..<pool.count)
            let safeIndex = min(max(picked, 0), pool.count - 1)
            activeThemeID = pool[safeIndex].id
        }
    }

    internal func normalizeThemeSelections() {
        if AppColorTheme.builtinThemes.allSatisfy({ hiddenBuiltinThemeIDs.contains($0.id) }) && customThemes.isEmpty {
            hiddenBuiltinThemeIDs.remove(AppColorTheme.macComanderAdaptive.id)
        }
        let themes = allThemes
        let fallbackID = themes.first?.id ?? AppColorTheme.macComanderAdaptive.id
        if hiddenBuiltinThemeIDs.contains(activeThemeID) {
            activeThemeID = fallbackID
        }
        if !themes.contains(where: { $0.id == lightAppearanceThemeID }) {
            lightAppearanceThemeID = preferredDefaultLightThemeID(in: themes, fallback: fallbackID)
        }
        if !themes.contains(where: { $0.id == darkAppearanceThemeID }) {
            darkAppearanceThemeID = preferredDefaultDarkThemeID(in: themes, fallback: fallbackID)
        }
        if followSystemAppearance && themeRotationOnLaunch {
            themeRotationOnLaunch = false
        }
    }

    private func preferredDefaultLightThemeID(in themes: [AppColorTheme], fallback: String) -> String {
        if themes.contains(where: { $0.id == AppColorTheme.macComanderAdaptive.id }) {
            return AppColorTheme.macComanderAdaptive.id
        }
        return themes.first(where: { !$0.isDark })?.id ?? fallback
    }

    private func preferredDefaultDarkThemeID(in themes: [AppColorTheme], fallback: String) -> String {
        if themes.contains(where: { $0.id == AppColorTheme.macComanderDarkGraphite.id }) {
            return AppColorTheme.macComanderDarkGraphite.id
        }
        return themes.first(where: { $0.isDark && !$0.isAdaptiveSystemDefault })?.id
            ?? themes.first(where: { $0.isDark })?.id
            ?? fallback
    }
}
