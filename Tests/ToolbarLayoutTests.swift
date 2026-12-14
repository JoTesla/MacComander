import AppKit
import CoreFileSystem
import CoreModels
import SwiftUI
import Testing
@testable import MacCommanderUI

@Suite("ToolbarLayout Tests")
struct ToolbarLayoutTests {
    @Test("ToolbarMetrics гарантирует одинаковую высоту кнопок и переключателя масштаба")
    func toolbarMetricsHeightAndSquareButtons() {
        #expect(ToolbarMetrics.scaleControlHeight(showLabel: false) == ToolbarMetrics.compactButtonSize)
        #expect(ToolbarMetrics.scaleControlHeight(showLabel: true) == ToolbarMetrics.labeledButtonHeight)
        #expect(ToolbarMetrics.compactButtonSize == 30)
        #expect(ToolbarMetrics.scaleCompactSegmentSize == 26)
        #expect(ToolbarMetrics.labeledButtonHeight == 38)
        #expect(ToolbarMetrics.scaleControlWidth(showLabel: false) == 114)
        #expect(ToolbarMetrics.scaleControlWidth(showLabel: true) == 194)

        let maxOuterPadding = CGFloat(InterfaceScale.extraLarge.padding + 2) * 2
        let minToolbarCardWidth: CGFloat = 900 - maxOuterPadding
        let availableContentWidth = minToolbarCardWidth - ToolbarMetrics.toolbarHorizontalPadding * 2
        #expect(ToolbarMetrics.scaleControlWidth(showLabel: true) < availableContentWidth)
    }

    @Test("ToolbarVolumesSection возвращает иконки для всех типов VolumeKind")
    func volumeKindIconCoverage() {
        let kinds: [VolumeKind] = [.root, .home, .external, .icloud, .network, .volume]
        for kind in kinds {
            #expect(!ToolbarVolumesSection.iconName(for: kind).isEmpty)
        }
        #expect(ToolbarVolumesSection.iconName(for: .home) == "house")
        #expect(ToolbarVolumesSection.iconName(for: .root) == "internaldrive")
        #expect(ToolbarVolumesSection.iconName(for: .icloud) == "icloud")
        #expect(ToolbarVolumesSection.iconName(for: .network) == "externaldrive.connected.to.line.below")
    }

    @Test("ToolbarVolumesLayoutPlanner поштучно сжимает диски справа налево и включает fade-ленту")
    func progressiveVolumeCollapseAndFadeOverflow() {
        let fullWidths: [CGFloat] = [90, 120, 115, 85, 75]
        let spacingTotal = CGFloat(fullWidths.count - 1) * ToolbarVolumesLayoutPlanner.itemSpacing
        let compactWidth = ToolbarVolumesLayoutPlanner.compactItemWidth

        let widePlan = ToolbarVolumesLayoutPlanner.plan(fullWidths: fullWidths, availableWidth: 600)
        #expect(widePlan == ToolbarVolumesLayoutPlan(expandedCount: 5, showsOverflowAndFade: false, showsMenuOnly: false))

        var observedCounts: [Int] = [widePlan.expandedCount]
        for width in stride(from: 510.0, through: 174.0, by: -5.0) {
            let plan = ToolbarVolumesLayoutPlanner.plan(fullWidths: fullWidths, availableWidth: width)
            #expect(!plan.showsOverflowAndFade)
            #expect(!plan.showsMenuOnly)
            if plan.expandedCount != observedCounts.last {
                observedCounts.append(plan.expandedCount)
            }
        }
        #expect(observedCounts == [5, 4, 3, 2, 1, 0])

        let exactZeroExpanded = CGFloat(fullWidths.count) * compactWidth + spacingTotal
        let zeroExpandedPlan = ToolbarVolumesLayoutPlanner.plan(fullWidths: fullWidths, availableWidth: exactZeroExpanded)
        #expect(zeroExpandedPlan == ToolbarVolumesLayoutPlan(expandedCount: 0, showsOverflowAndFade: false, showsMenuOnly: false))

        let fadePlan = ToolbarVolumesLayoutPlanner.plan(fullWidths: fullWidths, availableWidth: 100)
        #expect(fadePlan == ToolbarVolumesLayoutPlan(expandedCount: 0, showsOverflowAndFade: true, showsMenuOnly: false))

        let menuOnlyPlan = ToolbarVolumesLayoutPlanner.plan(fullWidths: fullWidths, availableWidth: 40)
        #expect(menuOnlyPlan == ToolbarVolumesLayoutPlan(expandedCount: 0, showsOverflowAndFade: true, showsMenuOnly: true))
    }

    @MainActor
    @Test("TopToolbarView укладывается в ширину карточки 868, 950 и 1050 pt с подписями и без них")
    func topToolbarFitsMinimumWindowWidth() {
        let suiteName = "ToolbarLayoutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(
            defaults: defaults,
            sessionKey: "test.session",
            loadInitialData: false,
            restoreTabsOnLaunch: false
        )
        workspace.refreshVolumes()

        for width in [CGFloat(868), CGFloat(950), CGFloat(1050), CGFloat(1440)] {
            for showLabels in [true, false] {
                var scale: InterfaceScale = .extraLarge
                let binding = Binding(get: { scale }, set: { scale = $0 })
                let toolbar = TopToolbarView(
                    workspace: workspace,
                    interfaceScale: binding,
                    showToolbarButtonLabels: showLabels
                )
                .frame(width: width)

                let hostingView = NSHostingView(rootView: toolbar)
                hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 80)
                hostingView.layoutSubtreeIfNeeded()

                let fitting = hostingView.fittingSize
                #expect(
                    fitting.width <= width,
                    "TopToolbarView (width=\(width), showLabels=\(showLabels)) exceeded width: \(fitting.width)"
                )
                #expect(fitting.height > 0)
            }
        }
    }

    @Test("ToolbarAdaptiveLayoutPlanner выбирает expanded, deck и toolboxMenu и складывает карты веером")
    func adaptiveRightControlsPlannerAndFanOffset() {
        let fullVolumesW: CGFloat = 520
        let compactVolumesW: CGFloat = 180
        let actionsW = ToolbarAdaptiveLayoutPlanner.estimatedActionsWidth(showLabel: true)

        let wideMode = ToolbarAdaptiveLayoutPlanner.mode(
            innerWidth: 1500, fullVolumesWidth: fullVolumesW, compactVolumesWidth: compactVolumesW,
            actionsWidth: actionsW, showLabel: true
        )
        #expect(wideMode == .expanded)

        let mediumMode = ToolbarAdaptiveLayoutPlanner.mode(
            innerWidth: 1020, fullVolumesWidth: fullVolumesW, compactVolumesWidth: compactVolumesW,
            actionsWidth: actionsW, showLabel: true
        )
        #expect(mediumMode == .deck)

        let narrowMode = ToolbarAdaptiveLayoutPlanner.mode(
            innerWidth: 740, fullVolumesWidth: fullVolumesW, compactVolumesWidth: compactVolumesW,
            actionsWidth: actionsW, showLabel: true
        )
        #expect(narrowMode == .toolboxMenu)

        // В свёрнутой колоде из 4 карт последняя карта имеет смещение 0, а предыдущие сложены вправо под неё
        #expect(ToolbarAdaptiveLayoutPlanner.fanOffset(index: 3, count: 4, segmentStep: 48, isExpanded: false) == 0)
        #expect(ToolbarAdaptiveLayoutPlanner.fanOffset(index: 2, count: 4, segmentStep: 48, isExpanded: false) == 48)
        #expect(ToolbarAdaptiveLayoutPlanner.fanOffset(index: 0, count: 4, segmentStep: 48, isExpanded: false) == 144)
        #expect(ToolbarAdaptiveLayoutPlanner.fanOffset(index: 0, count: 4, segmentStep: 48, isExpanded: true) == 0)
    }
}
