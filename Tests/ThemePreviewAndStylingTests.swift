import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Theme Preview and Styling Tests")
struct ThemePreviewAndStylingTests {
    @Test("AppSettingsStore: цикл живого предпросмотра без записи в UserDefaults и commit")
    @MainActor
    func themePreviewLifecycle() {
        let suiteName = "MC-ThemePreview-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(store.activeThemeID == AppColorTheme.pearcleanerAdaptive.id)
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
        #expect(store.activeThemeID == AppColorTheme.pearcleanerAdaptive.id)
        #expect(!store.customThemes.contains(customPreview))

        let reloadedWhilePreviewing = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(reloadedWhilePreviewing.activeThemeID == AppColorTheme.pearcleanerAdaptive.id)
        #expect(reloadedWhilePreviewing.customThemes.isEmpty)

        store.cancelThemePreview()
        #expect(store.previewTheme == nil)
        #expect(store.activeTheme == AppColorTheme.pearcleanerAdaptive)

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
        #expect(AppColorTheme.pearcleanerAdaptive.preferredSwiftUIColorScheme == nil)
        #expect(AppColorTheme.pearcleanerAdaptive.preferredNSAppearance == nil)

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

        rowView.theme = .pearcleanerAdaptive
        #expect(rowView.theme.preferredNSAppearance == nil)
    }
}
