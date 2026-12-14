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

    @MainActor
    @Test("TopToolbarView укладывается в минимальную ширину карточки 868 pt с подписями и без них")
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

        for showLabels in [true, false] {
            var scale: InterfaceScale = .extraLarge
            let binding = Binding(get: { scale }, set: { scale = $0 })
            let toolbar = TopToolbarView(
                workspace: workspace,
                interfaceScale: binding,
                showToolbarButtonLabels: showLabels
            )
            .frame(width: 868)

            let hostingView = NSHostingView(rootView: toolbar)
            hostingView.frame = NSRect(x: 0, y: 0, width: 868, height: 80)
            hostingView.layoutSubtreeIfNeeded()

            let fitting = hostingView.fittingSize
            #expect(fitting.width <= 868, "TopToolbarView (showLabels=\(showLabels)) exceeded 868 pt: \(fitting.width)")
            #expect(fitting.height > 0)
        }
    }
}
