import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import os
import SwiftUI
import Testing

private final class SlowMockThemeFetcher: ThemeNetworkFetching, Sendable {
    let wasCancelled = OSAllocatedUnfairLock<Bool>(initialState: false)

    func fetchData(from url: URL) async throws -> Data {
        do {
            try await Task.sleep(for: .seconds(5))
            return Data()
        } catch {
            wasCancelled.withLock { $0 = true }
            throw error
        }
    }
}

@Suite("Theme Preview and Styling Tests")
struct ThemePreviewAndStylingTests {
    @Test("AppSettingsStore: цикл живого предпросмотра без записи в UserDefaults и commit")
    @MainActor
    func themePreviewLifecycle() {
        let suiteName = "MC-ThemePreview-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(store.activeThemeID == AppColorTheme.macComanderAdaptive.id)
        #expect(store.previewTheme == nil)

        let customPreview = AppColorTheme(
            id: "vscode.dracula-preview",
            name: "Dracula Preview",
            source: .vscode,
            isDark: true,
            windowBackground: RGBAColor(hex: "#282A36")!,
            cardBackground: RGBAColor(hex: "#21222C")!,
            elevatedBackground: RGBAColor(hex: "#343746")!,
            primaryText: RGBAColor(hex: "#F8F8F2")!,
            secondaryText: RGBAColor(hex: "#9EA8C7")!,
            accentColor: RGBAColor(hex: "#BD93F9")!,
            selectionBackground: RGBAColor(hex: "#44475A")!,
            borderColor: RGBAColor(hex: "#44475A")!,
            fileColors: AppColorTheme.oneDarkPro.fileColors,
            syntax: AppColorTheme.oneDarkPro.syntax,
            terminal: AppColorTheme.oneDarkPro.terminal
        )

        store.startThemePreview(customPreview)
        #expect(store.previewTheme == customPreview)
        #expect(store.activeTheme == customPreview)
        #expect(store.activeThemeID == AppColorTheme.macComanderAdaptive.id)
        #expect(!store.customThemes.contains(customPreview))

        let reloadedWhilePreviewing = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(reloadedWhilePreviewing.activeThemeID == AppColorTheme.macComanderAdaptive.id)
        #expect(reloadedWhilePreviewing.customThemes.isEmpty)

        store.cancelThemePreview()
        #expect(store.previewTheme == nil)
        #expect(store.activeTheme == AppColorTheme.macComanderAdaptive)

        store.startThemePreview(customPreview)
        store.activeThemeID = AppColorTheme.solarizedDark.id
        #expect(store.previewTheme == nil)
        #expect(store.activeTheme == AppColorTheme.solarizedDark)

        store.startThemePreview(customPreview)
        store.commitThemePreview()
        #expect(store.previewTheme == nil)
        #expect(store.activeThemeID == customPreview.id)
        #expect(store.customThemes.contains(customPreview))

        let persisted = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(persisted.activeThemeID == customPreview.id)
        #expect(persisted.customThemes.contains(customPreview))
    }

    @Test("AppColorTheme: appearance, контраст Solarized Dark и light VS Code")
    func themeAppearanceAndContrast() throws {
        #expect(AppColorTheme.macComanderAdaptive.preferredSwiftUIColorScheme == nil)
        #expect(AppColorTheme.macComanderAdaptive.preferredNSAppearance == nil)

        let solarized = AppColorTheme.solarizedDark
        #expect(solarized.preferredSwiftUIColorScheme == .dark)
        #expect(solarized.preferredNSAppearance?.name == .darkAqua)
        #expect(solarized.secondaryText == RGBAColor(hex: "#839496")!)
        #expect(solarized.selectionBackground == RGBAColor(hex: "#124E5E")!)
        #expect(solarized.selectionBackground != solarized.cardBackground)

        let lightJSON = """
        {
          "name": "Solarized Light Test",
          "type": "light",
          "colors": {
            "editor.background": "#FDF6E3",
            "editor.foreground": "#657B83",
            "sideBar.background": "#EEE8D5"
          }
        }
        """.data(using: .utf8)!
        let lightTheme = try ExternalThemeImporter.importTheme(from: lightJSON, fallbackName: "Light", fileExtension: "json")
        #expect(!lightTheme.isDark)
        #expect(lightTheme.preferredSwiftUIColorScheme == .light)
        #expect(lightTheme.preferredNSAppearance?.name == .aqua)
    }

    @Test("ExternalThemeImporter: расширенные fallback-ключи VS Code")
    func importerExtendedVSCodeFallbacks() throws {
        let json = """
        {
          "name": "Fallback Coverage",
          "type": "dark",
          "colors": {
            "editor.background": "#101418",
            "activityBar.background": "#0B0E12",
            "editor.foreground": "#E5E9F0",
            "button.background": "#88C0D0",
            "tab.activeBackground": "#1B222A",
            "editor.selectionBackground": "#2E3440",
            "sideBar.foreground": "#B0BAC5",
            "sideBar.border": "#3B4252"
          }
        }
        """.data(using: .utf8)!
        let theme = try ExternalThemeImporter.importTheme(from: json, fallbackName: "Fallback", fileExtension: "json")
        #expect(theme.windowBackground == RGBAColor(hex: "#0B0E12")!)
        #expect(theme.elevatedBackground == RGBAColor(hex: "#1B222A")!)
        #expect(theme.accentColor == RGBAColor(hex: "#88C0D0")!)
        #expect(theme.selectionBackground == RGBAColor(hex: "#2E3440")!)
        #expect(theme.secondaryText == RGBAColor(hex: "#B0BAC5")!)
        #expect(theme.borderColor == RGBAColor(hex: "#3B4252")!)
    }

    @Test("ThemedTableRowView и ThemedTableHeaderCell: поведение для adaptive и неадаптивной темы")
    @MainActor
    func themedTableViewsBehavior() {
        let rowView = ThemedTableRowView()
        rowView.theme = .solarizedDark
        #expect(rowView.interiorBackgroundStyle == .normal)

        let headerCell = ThemedTableHeaderCell(textCell: "Имя")
        headerCell.theme = .solarizedDark
        #expect(headerCell.theme == .solarizedDark)

        rowView.theme = .macComanderAdaptive
        #expect(rowView.theme.preferredNSAppearance == nil)
    }

    @Test("Удаление тем: можно удалить любую тему, пока не останется последняя единственная")
    @MainActor
    func themeDeletionAndRestore() {
        let suiteName = "MC-ThemeDelete-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(store.canDeleteTheme(.macComanderAdaptive))
        #expect(store.canDeleteTheme(.macComanderDarkGraphite))
        #expect(store.canDeleteTheme(.solarizedDark))
        #expect(store.canDeleteTheme(.oneDarkPro))

        let custom = AppColorTheme(
            id: "vscode.monokai-delete",
            name: "Monokai Delete",
            source: .vscode,
            isDark: true,
            windowBackground: RGBAColor(hex: "#272822")!,
            cardBackground: RGBAColor(hex: "#1E1F1C")!,
            elevatedBackground: RGBAColor(hex: "#3E3D32")!,
            primaryText: RGBAColor(hex: "#F8F8F2")!,
            secondaryText: RGBAColor(hex: "#A6A28C")!,
            accentColor: RGBAColor(hex: "#A6E22E")!,
            selectionBackground: RGBAColor(hex: "#49483E")!,
            borderColor: RGBAColor(hex: "#49483E")!,
            fileColors: AppColorTheme.oneDarkPro.fileColors,
            syntax: AppColorTheme.oneDarkPro.syntax,
            terminal: AppColorTheme.oneDarkPro.terminal
        )

        store.installTheme(custom, activate: true)
        #expect(store.canDeleteTheme(custom))
        #expect(store.activeThemeID == custom.id)
        store.removeTheme(id: custom.id)
        #expect(!store.customThemes.contains(custom))
        #expect(!store.allThemes.contains(custom))
        #expect(store.allThemes.contains(where: { $0.id == store.activeThemeID }))

        store.activeThemeID = AppColorTheme.macComanderAdaptive.id
        store.removeTheme(id: AppColorTheme.macComanderAdaptive.id)
        #expect(!store.allThemes.contains(where: { $0.id == AppColorTheme.macComanderAdaptive.id }))
        #expect(store.activeThemeID == AppColorTheme.macComanderDarkGraphite.id)

        store.removeTheme(id: AppColorTheme.solarizedDark.id)
        store.removeTheme(id: AppColorTheme.macComanderDarkGraphite.id)
        #expect(store.allThemes.map(\.id) == [AppColorTheme.oneDarkPro.id])
        #expect(!store.canDeleteTheme(.oneDarkPro))

        store.removeTheme(id: AppColorTheme.oneDarkPro.id)
        #expect(store.allThemes.map(\.id) == [AppColorTheme.oneDarkPro.id])

        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(reloaded.allThemes.map(\.id) == [AppColorTheme.oneDarkPro.id])
        #expect(reloaded.activeThemeID == AppColorTheme.oneDarkPro.id)
        #expect(!reloaded.canDeleteTheme(.oneDarkPro))

        reloaded.restoreDefaultThemes()
        #expect(reloaded.allThemes.contains(where: { $0.id == AppColorTheme.macComanderAdaptive.id }))
        #expect(reloaded.allThemes.contains(where: { $0.id == AppColorTheme.solarizedDark.id }))
        #expect(reloaded.hiddenBuiltinThemeIDs.isEmpty)
    }

    @Test("AppSettingsStore: мягкая миграция устаревших builtin ID тем")
    @MainActor
    func themeIDMigration() {
        let suiteName = "MC-ThemeMigrate-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyPayload = """
        {
          "activeThemeID": "builtin.legacy-dark-graphite",
          "hiddenBuiltinThemeIDs": ["builtin.legacy-adaptive", "builtin.solarized-dark"]
        }
        """
        defaults.set(Data(legacyPayload.utf8), forKey: "test.migrate")

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.migrate")
        #expect(store.activeThemeID == AppColorTheme.macComanderDarkGraphite.id)
        #expect(store.hiddenBuiltinThemeIDs.contains(AppColorTheme.macComanderAdaptive.id))
        #expect(store.hiddenBuiltinThemeIDs.contains(AppColorTheme.solarizedDark.id))
    }

    @Test("SystemAppearanceObserver.resolvedColorScheme: конкретная схема для адаптивной темы в Light и Dark macOS")
    func systemAppearanceResolvedColorScheme() {
        #expect(SystemAppearanceObserver.resolvedColorScheme(for: .macComanderAdaptive, isSystemDark: false) == .light)
        #expect(SystemAppearanceObserver.resolvedColorScheme(for: .macComanderAdaptive, isSystemDark: true) == .dark)
        #expect(SystemAppearanceObserver.resolvedColorScheme(for: .solarizedDark, isSystemDark: false) == .dark)

        let base = AppColorTheme.macComanderAdaptive
        let lightTheme = AppColorTheme(
            id: "custom.light",
            name: "Custom Light",
            source: .vscode,
            isDark: false,
            windowBackground: base.windowBackground,
            cardBackground: base.cardBackground,
            elevatedBackground: base.elevatedBackground,
            primaryText: base.primaryText,
            secondaryText: base.secondaryText,
            accentColor: base.accentColor,
            selectionBackground: base.selectionBackground,
            borderColor: base.borderColor,
            fileColors: base.fileColors,
            syntax: base.syntax,
            terminal: base.terminal
        )
        #expect(SystemAppearanceObserver.resolvedColorScheme(for: lightTheme, isSystemDark: true) == .light)
    }

    @Test("ThemeCatalogService.withTimeout: завершается по таймауту с отменой зависшей задачи")
    func themeInstallTimesOutAndCancelsFetcher() async throws {
        let slowFetcher = SlowMockThemeFetcher()
        let service = ThemeCatalogService(fetcher: slowFetcher)
        let item = ThemeCatalogItem(
            id: "ovsx.slow",
            name: "Slow Theme",
            subtitle: "slow",
            source: .openVSX,
            downloadURL: URL(string: "https://example.com/slow.vsix")!,
            isVSIX: true
        )

        let started = Date()
        do {
            _ = try await service.install(item: item, timeoutSeconds: 0.2)
            Issue.record("Ожидалась ошибка таймаута")
        } catch let error as ThemeCatalogError {
            #expect(error == .timedOut(seconds: 1))
        }
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed < 1.5)
        try await Task.sleep(for: .milliseconds(50))
        #expect(slowFetcher.wasCancelled.withLock { $0 })
    }

    @Test("ThemeCatalogService.withTimeout: успешная быстрая операция возвращает результат")
    func withTimeoutReturnsFastResult() async throws {
        let value = try await ThemeCatalogService.withTimeout(seconds: 1.0) {
            try await Task.sleep(for: .milliseconds(20))
            return "ok"
        }
        #expect(value == "ok")
    }
}
