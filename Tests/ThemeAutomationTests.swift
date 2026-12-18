import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@MainActor
private final class SystemDarkFlag {
    var value = false
}

@Suite("Автоматизация тем, ротация при запуске и защита последней темы")
struct ThemeAutomationTests {

    private func makeDefaults(_ suffix: String) -> (UserDefaults, String) {
        let suite = "MC-ThemeAuto-\(suffix)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    private func makeCustomTheme(id: String, name: String, isDark: Bool) -> AppColorTheme {
        let base = AppColorTheme.oneDarkPro
        return AppColorTheme(
            id: id,
            name: name,
            source: .vscode,
            isDark: isDark,
            windowBackground: RGBAColor(hex: isDark ? "#1C1E26" : "#FAFAFA")!,
            cardBackground: RGBAColor(hex: isDark ? "#232530" : "#FFFFFF")!,
            elevatedBackground: RGBAColor(hex: isDark ? "#2E303E" : "#EFEFEF")!,
            primaryText: RGBAColor(hex: isDark ? "#EAEAEA" : "#1D1D1F")!,
            secondaryText: RGBAColor(hex: isDark ? "#9CA3AF" : "#6E6E73")!,
            accentColor: RGBAColor(hex: "#0A84FF")!,
            selectionBackground: RGBAColor(hex: isDark ? "#334155" : "#CFE4FF")!,
            borderColor: RGBAColor(hex: isDark ? "#374151" : "#D1D5DB")!,
            fileColors: base.fileColors,
            syntax: base.syntax,
            terminal: base.terminal
        )
    }

    @Test("Можно удалить все встроенные темы, если осталась одна кастомная, и она замораживается")
    @MainActor
    func customOnlyLastThemeFreeze() {
        let (defaults, suite) = makeDefaults("CustomLast")
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        let customLight = makeCustomTheme(id: "custom.nord-light", name: "Nord Light", isDark: false)
        store.installTheme(customLight, activate: true)

        for builtin in AppColorTheme.builtinThemes {
            store.removeTheme(id: builtin.id)
        }

        #expect(store.allThemes.map(\.id) == [customLight.id])
        #expect(store.activeThemeID == customLight.id)
        #expect(!store.canDeleteTheme(customLight))

        store.removeTheme(id: customLight.id)
        #expect(store.allThemes.map(\.id) == [customLight.id])

        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(reloaded.allThemes.map(\.id) == [customLight.id])
        #expect(!reloaded.canDeleteTheme(customLight))
    }

    @Test("Повреждённый JSON со скрытием всех встроенных тем без кастомных восстанавливает базовую тему")
    @MainActor
    func corruptHiddenAllBuiltinsRecovers() {
        let (defaults, suite) = makeDefaults("CorruptHidden")
        defer { defaults.removePersistentDomain(forName: suite) }

        let allBuiltinIDs = AppColorTheme.builtinThemes.map(\.id)
        let encodedIDs = allBuiltinIDs.map { "\"\($0)\"" }.joined(separator: ",")
        let json = """
        {
          "activeThemeID": "builtin.one-dark-pro",
          "hiddenBuiltinThemeIDs": [\(encodedIDs)],
          "customThemes": [],
          "followSystemAppearance": true,
          "themeRotationOnLaunch": true
        }
        """
        defaults.set(Data(json.utf8), forKey: "test.settings")

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(store.allThemes.count >= 1)
        #expect(store.allThemes.contains(where: { $0.id == AppColorTheme.macComanderAdaptive.id }))
        #expect(store.allThemes.contains(where: { $0.id == store.activeThemeID }))
        #expect(store.allThemes.contains(where: { $0.id == store.lightAppearanceThemeID }))
        #expect(store.allThemes.contains(where: { $0.id == store.darkAppearanceThemeID }))
        #expect(store.followSystemAppearance)
        #expect(!store.themeRotationOnLaunch)
    }

    @Test("Удаление темы из пары светлой/тёмной откатывает выбор на оставшуюся тему")
    @MainActor
    func removingAssignedAppearanceThemesFallsBack() {
        let (defaults, suite) = makeDefaults("FallbackLightDark")
        defer { defaults.removePersistentDomain(forName: suite) }

        let systemDark = SystemDarkFlag()
        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings") { systemDark.value }
        let customLight = makeCustomTheme(id: "custom.paper", name: "Paper", isDark: false)
        store.installTheme(customLight, activate: false)

        store.lightAppearanceThemeID = customLight.id
        store.darkAppearanceThemeID = AppColorTheme.solarizedDark.id
        store.followSystemAppearance = true
        #expect(store.activeThemeID == customLight.id)

        store.removeTheme(id: customLight.id)
        #expect(store.lightAppearanceThemeID != customLight.id)
        #expect(store.allThemes.contains(where: { $0.id == store.lightAppearanceThemeID }))
        #expect(store.activeThemeID == store.lightAppearanceThemeID)

        systemDark.value = true
        store.removeTheme(id: AppColorTheme.solarizedDark.id)
        store.applySystemAppearanceTheme(isSystemDark: true)
        #expect(store.darkAppearanceThemeID != AppColorTheme.solarizedDark.id)
        #expect(store.allThemes.contains(where: { $0.id == store.darkAppearanceThemeID }))
        #expect(store.activeThemeID == store.darkAppearanceThemeID)
    }

    @Test("Последовательная ротация при запуске проходит по кругу и не падает при 1 теме")
    @MainActor
    func sequentialRotationOnLaunch() {
        let (defaults, suite) = makeDefaults("SeqRotate")
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        store.removeTheme(id: AppColorTheme.macComanderAdaptive.id)
        store.themeRotationMode = .sequential
        store.themeRotationOnLaunch = true

        let ordered = store.allThemes.map(\.id)
        #expect(ordered.count == 3)
        store.activeThemeID = ordered[0]

        store.applyStartupThemePolicy()
        #expect(store.activeThemeID == ordered[1])
        store.applyStartupThemePolicy()
        #expect(store.activeThemeID == ordered[2])
        store.applyStartupThemePolicy()
        #expect(store.activeThemeID == ordered[0])

        store.removeTheme(id: ordered[1])
        store.removeTheme(id: ordered[2])
        #expect(store.allThemes.count == 1)
        store.applyStartupThemePolicy()
        #expect(store.activeThemeID == ordered[0])
    }

    @Test("Случайная ротация при запуске всегда выбирает тему отличную от текущей")
    @MainActor
    func randomRotationSkipsCurrentTheme() {
        let (defaults, suite) = makeDefaults("RandRotate")
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        store.themeRotationMode = .random
        store.themeRotationOnLaunch = true

        let initial = AppColorTheme.macComanderAdaptive.id
        store.activeThemeID = initial
        store.applyStartupThemePolicy(randomIndex: { _ in 0 })
        #expect(store.activeThemeID != initial)

        let second = store.activeThemeID
        store.applyStartupThemePolicy(randomIndex: { count in count - 1 })
        #expect(store.activeThemeID != second)
    }

    @Test("Следование системной теме применяет любые выбранные темы и реагирует на изменения")
    @MainActor
    func followSystemAppearanceAppliesArbitrarySelections() {
        let (defaults, suite) = makeDefaults("SystemFollow")
        defer { defaults.removePersistentDomain(forName: suite) }

        let systemDark = SystemDarkFlag()
        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings") { systemDark.value }
        let customLight = makeCustomTheme(id: "custom.snow", name: "Snow", isDark: false)
        store.installTheme(customLight, activate: false)

        // Пользователь намеренно выбирает тёмную для светлого режима и светлую для тёмного
        store.lightAppearanceThemeID = AppColorTheme.solarizedDark.id
        store.darkAppearanceThemeID = customLight.id
        store.followSystemAppearance = true
        #expect(store.activeThemeID == AppColorTheme.solarizedDark.id)

        // Смена темы для текущего светлого режима сразу активирует её
        store.lightAppearanceThemeID = AppColorTheme.oneDarkPro.id
        #expect(store.activeThemeID == AppColorTheme.oneDarkPro.id)

        // Переход ОС в тёмный режим при запуске или вживую
        systemDark.value = true
        store.applyStartupThemePolicy(isSystemDark: true)
        #expect(store.activeThemeID == customLight.id)

        // Смена темы тёмного режима в настройках сразу применяется
        store.darkAppearanceThemeID = AppColorTheme.macComanderDarkGraphite.id
        #expect(store.activeThemeID == AppColorTheme.macComanderDarkGraphite.id)
    }

    @Test("Взаимоисключение режимов, сохранение в UserDefaults и обратная совместимость JSON")
    @MainActor
    func mutualExclusionAndPersistence() {
        let (defaults, suite) = makeDefaults("Persist")
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacyJSON = """
        {
          "activeThemeID": "builtin.one-dark-pro",
          "hideDSStoreFiles": false
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "test.legacy")
        let legacyStore = AppSettingsStore(defaults: defaults, storageKey: "test.legacy") { false }
        #expect(!legacyStore.themeRotationOnLaunch)
        #expect(legacyStore.themeRotationMode == .sequential)
        #expect(!legacyStore.followSystemAppearance)
        #expect(legacyStore.lightAppearanceThemeID == AppColorTheme.macComanderAdaptive.id)
        #expect(legacyStore.darkAppearanceThemeID == AppColorTheme.macComanderDarkGraphite.id)

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings") { false }
        store.themeRotationMode = .random
        store.themeRotationOnLaunch = true
        #expect(store.themeRotationOnLaunch)
        #expect(!store.followSystemAppearance)

        store.lightAppearanceThemeID = AppColorTheme.macComanderAdaptive.id
        store.darkAppearanceThemeID = AppColorTheme.oneDarkPro.id
        store.followSystemAppearance = true
        #expect(store.followSystemAppearance)
        #expect(!store.themeRotationOnLaunch)

        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.settings") { true }
        #expect(reloaded.followSystemAppearance)
        #expect(!reloaded.themeRotationOnLaunch)
        #expect(reloaded.themeRotationMode == .random)
        #expect(reloaded.lightAppearanceThemeID == AppColorTheme.macComanderAdaptive.id)
        #expect(reloaded.darkAppearanceThemeID == AppColorTheme.oneDarkPro.id)
    }
}
