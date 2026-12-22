import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Toolbar & Settings Scale Metrics Tests")
struct ToolbarAndSettingsScaleTests {

    @Test("Коэффициенты и шрифты InterfaceScale монотонно растут от compact к extraLarge")
    func interfaceScaleMetricsAreMonotonic() {
        let ordered: [InterfaceScale] = [.compact, .standard, .large, .extraLarge]
        for pair in zip(ordered, ordered.dropFirst()) {
            #expect(pair.0.scaleFactor < pair.1.scaleFactor)
            #expect(pair.0.captionFontSize < pair.1.captionFontSize)
            #expect(pair.0.headlineFontSize < pair.1.headlineFontSize)
            #expect(pair.0.toolbarIconSize < pair.1.toolbarIconSize)
            #expect(pair.0.toolbarLabelFontSize < pair.1.toolbarLabelFontSize)
        }
        #expect(InterfaceScale.standard.scaleFactor == 1.0)
    }

    @Test("ToolbarMetrics(scale:) масштабирует кнопки, пилюли томов и сегменты на всех 4 пресетах")
    func toolbarMetricsScaleAcrossPresets() {
        let ordered: [InterfaceScale] = [.compact, .standard, .large, .extraLarge]
        let metrics = ordered.map { ToolbarMetrics(scale: $0) }
        for (smaller, larger) in zip(metrics, metrics.dropFirst()) {
            #expect(smaller.labeledButtonHeight < larger.labeledButtonHeight)
            #expect(smaller.labeledButtonMinWidth < larger.labeledButtonMinWidth)
            #expect(smaller.compactButtonSize < larger.compactButtonSize)
            #expect(smaller.pillHeight < larger.pillHeight)
            #expect(smaller.compactVolumeWidth < larger.compactVolumeWidth)
            #expect(smaller.iconSize < larger.iconSize)
            #expect(smaller.labelFontSize < larger.labelFontSize)
            #expect(smaller.scaleControlWidth(showLabel: true) < larger.scaleControlWidth(showLabel: true))
            #expect(smaller.scaleControlHeight(showLabel: true) < larger.scaleControlHeight(showLabel: true))
            #expect(smaller.scaleControlHeight(showLabel: false) < larger.scaleControlHeight(showLabel: false))
        }
    }

    @Test("ToolbarAdaptiveLayoutPlanner учитывает масштаб при оценке ширины и выборе режима")
    func adaptiveLayoutPlannerAccountsForScale() {
        let compactWidth = ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(showLabel: true, scale: .compact)
        let standardWidth = ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(showLabel: true, scale: .standard)
        let largeWidth = ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(showLabel: true, scale: .large)
        let extraWidth = ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(showLabel: true, scale: .extraLarge)

        #expect(compactWidth < standardWidth)
        #expect(standardWidth < largeWidth)
        #expect(largeWidth < extraWidth)

        #expect(
            ToolbarAdaptiveLayoutPlanner.deckCardWidth(showLabel: true, scale: .compact)
                < ToolbarAdaptiveLayoutPlanner.deckCardWidth(showLabel: true, scale: .extraLarge)
        )
        #expect(
            ToolbarAdaptiveLayoutPlanner.toolboxButtonWidth(showLabel: true, scale: .compact)
                < ToolbarAdaptiveLayoutPlanner.toolboxButtonWidth(showLabel: true, scale: .extraLarge)
        )
    }

    @Test("DiskAnalyzerDisplayMode локализуется на RU и EN через .lang")
    func diskAnalyzerDisplayModeLocalization() {
        let manager = LocalizationManager.shared
        defer { manager.setLanguage("ru") }

        manager.setLanguage("ru")
        #expect(DiskAnalyzerDisplayMode.bottomPanel.displayName == "В нижней панели")
        #expect(DiskAnalyzerDisplayMode.separateWindow.displayName == "В отдельном окне")

        manager.setLanguage("en")
        #expect(DiskAnalyzerDisplayMode.bottomPanel.displayName == "Bottom panel")
        #expect(DiskAnalyzerDisplayMode.separateWindow.displayName == "Separate window")
    }
}
