import AppKit
import CoreModels
import SwiftUI
import Testing
@testable import MacCommanderUI

@Suite("ThemeAndScale Tests")
struct ThemeAndScaleTests {
    @Test("EnvironmentValues.interfaceScale имеет значение по умолчанию и корректно меняется")
    func environmentScaleDefaultAndOverride() {
        var values = EnvironmentValues()
        #expect(values.interfaceScale == .standard)
        #expect(values.interfaceScale.rowHeight == 22)
        #expect(values.interfaceScale.fontSize == 13)

        values.interfaceScale = .extraLarge
        #expect(values.interfaceScale == .extraLarge)
        #expect(values.interfaceScale.rowHeight == 34)
        #expect(values.interfaceScale.fontSize == 17)
        #expect(values.interfaceScale.iconSize == 24)
        #expect(values.interfaceScale.tabHeight == 40)
    }

    @Test("Конвертация FileColorRGBA и AdaptiveColor в NSColor и Color для Light/Dark")
    func colorConversionForLightAndDark() throws {
        let light = FileColorRGBA(red: 0.1, green: 0.2, blue: 0.8, alpha: 0.9)
        let dark = FileColorRGBA(red: 0.5, green: 0.7, blue: 1.0, alpha: 0.95)
        let adaptive = AdaptiveColor(light: light, dark: dark)

        let nsLight = try #require(adaptive.nsColor(isDarkMode: false).usingColorSpace(.sRGB))
        let nsDark = try #require(adaptive.nsColor(isDarkMode: true).usingColorSpace(.sRGB))

        #expect(abs(nsLight.redComponent - 0.1) < 0.001)
        #expect(abs(nsLight.blueComponent - 0.8) < 0.001)
        #expect(abs(nsLight.alphaComponent - 0.9) < 0.001)

        #expect(abs(nsDark.redComponent - 0.5) < 0.001)
        #expect(abs(nsDark.blueComponent - 1.0) < 0.001)
        #expect(abs(nsDark.alphaComponent - 0.95) < 0.001)

        #expect(adaptive.rgba(isDarkMode: false) == light)
        #expect(adaptive.rgba(isDarkMode: true) == dark)
    }

    @Test("Палитра PearcleanerTheme различает активные и неактивные карточки и темы")
    func pearcleanerCardStyling() {
        #expect(PearcleanerTheme.cardCornerRadius == 12)
        #expect(PearcleanerTheme.cardFill(for: .light) != PearcleanerTheme.cardFill(for: .dark))
        #expect(
            PearcleanerTheme.cardStroke(isActive: true, colorScheme: .dark)
                != PearcleanerTheme.cardStroke(isActive: false, colorScheme: .dark)
        )
        #expect(
            PearcleanerTheme.cardStroke(isActive: true, colorScheme: .light)
                != PearcleanerTheme.cardStroke(isActive: false, colorScheme: .light)
        )
    }

    @Test("FileColorEngine безопасно обрабатывает дубликаты категорий в правилах")
    func colorEngineDuplicateRulesSafe() {
        let customA = ColorRule(
            category: .archive,
            displayName: "Архивы A",
            color: AdaptiveColor(
                light: RGBAColor(red: 0.1, green: 0.1, blue: 0.1),
                dark: RGBAColor(red: 0.9, green: 0.9, blue: 0.9)
            ),
            extensions: ["zip"]
        )
        let customB = ColorRule(
            category: .archive,
            displayName: "Архивы B",
            color: AdaptiveColor(
                light: RGBAColor(red: 0.8, green: 0.2, blue: 0.2),
                dark: RGBAColor(red: 1.0, green: 0.4, blue: 0.4)
            ),
            extensions: ["zip", "tar"]
        )
        let engine = FileColorEngine(rules: [customA, customB])
        let zipItem = FileItem(
            name: "test.zip",
            isDirectory: false,
            location: .local(URL(fileURLWithPath: "/tmp/test.zip"))
        )
        #expect(engine.category(for: zipItem) == .archive)
        #expect(engine.color(for: zipItem, isDarkMode: false) == customB.color.light)

        // Пустой набор правил использует безопасный fallbackColor без crash.
        let emptyEngine = FileColorEngine(rules: [])
        let regularItem = FileItem(
            name: "plain.txt",
            isDirectory: false,
            location: .local(URL(fileURLWithPath: "/tmp/plain.txt"))
        )
        #expect(emptyEngine.color(for: regularItem, isDarkMode: false) != emptyEngine.color(for: regularItem, isDarkMode: true))
    }

    @Test("Переключение стороны панели PanelSide")
    func panelSideToggle() {
        #expect(PanelSide.left.toggled() == .right)
        #expect(PanelSide.right.toggled() == .left)
        #expect(PanelSide.left.title == "Левая панель")
        #expect(PanelSide.right.title == "Правая панель")
    }
}
