import AppKit
import CoreFileSystem
import CoreModels
import SwiftUI
import Testing
@testable import MacComanderUI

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

    @MainActor
    @Test("HSplitView не расширяет левую панель при очень длинном пути в крошках и длинном statusMessage")
    func longBreadcrumbPathDoesNotExpandLeftPaneInHSplitView() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MC-SplitWidth-\(UUID().uuidString)")
        let longSubdir = root
            .appendingPathComponent("VeryLongDirectorySegment_One_Two_Three_Four")
            .appendingPathComponent("Another_Ultra_Long_Directory_Name_With_Many_Words_For_Testing_ScrollView_Clamp")
        let shortSubdir = root.appendingPathComponent("Short")
        try fm.createDirectory(at: longSubdir, withIntermediateDirectories: true)
        try fm.createDirectory(at: shortSubdir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let suiteName = "MC-SplitTest-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false, restoreTabsOnLaunch: false)
        _ = workspace.leftPane.navigate(to: longSubdir)
        _ = workspace.rightPane.navigate(to: shortSubdir)
        workspace.leftPane.statusMessage = String(repeating: "Очень длинное сообщение ошибки удаления ", count: 3)

        let windowWidth: CGFloat = 1100
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: windowWidth, height: 620),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: WorkspaceRootView(interfaceScale: .constant(.standard), workspace: workspace))
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        let tables = Self.findTables(in: try #require(window.contentView))
        try #require(tables.count == 2)
        let sorted = tables.sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }
        let leftWidth = sorted[0].enclosingScrollView?.frame.width ?? sorted[0].frame.width
        let rightWidth = sorted[1].enclosingScrollView?.frame.width ?? sorted[1].frame.width

        #expect(leftWidth <= windowWidth * 0.62)
        #expect(rightWidth >= windowWidth * 0.35)
    }

    @MainActor
    @Test("DeckFanHoverState: фантомный hover по области веера не переоткрывает закрытое меню")
    func deckFanHoverStateIgnoresPhantomFanHoverAfterCollapse() async throws {
        let state = DeckFanHoverState()

        // 1. Закрытое меню нельзя открыть случайным hover по области веера
        state.updateFanHover(true)
        #expect(!state.isExpanded)

        // 2. Наведение на базовую кнопку открывает веер, переход на веер удерживает, уход — закрывает
        state.updateBaseHover(true)
        #expect(state.isExpanded)
        state.updateFanHover(true)
        state.updateBaseHover(false)
        #expect(state.isExpanded)

        state.updateFanHover(false)
        for _ in 0..<60 where state.isExpanded {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!state.isExpanded)

        // 3. Запоздалый / фантомный hover по старой области веера не открывает меню снова
        state.updateFanHover(true)
        #expect(!state.isExpanded)

        // 4. Немедленное закрытие после клика защищено от фантомного fanHover
        state.updateBaseHover(true)
        state.updateFanHover(true)
        state.collapseImmediately()
        #expect(!state.isExpanded)
        state.updateFanHover(true)
        #expect(!state.isExpanded)

        // 5. Повторное наведение на саму базовую кнопку снова корректно открывает веер
        state.updateBaseHover(true)
        #expect(state.isExpanded)
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView { result.append(table) }
        for subview in view.subviews { result.append(contentsOf: findTables(in: subview)) }
        return result
    }
}
