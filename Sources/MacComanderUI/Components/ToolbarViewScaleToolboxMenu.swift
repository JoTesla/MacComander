import AppKit
import CoreModels
import SwiftUI

/// Компактная кнопка-тулбокс на узком окне для выбора режима вида вкладки и масштаба интерфейса.
public struct ToolbarViewAndScaleToolboxButton: View {
    let activeMode: PaneViewMode
    @Binding var interfaceScale: InterfaceScale
    let showLabel: Bool
    let onSelectMode: (PaneViewMode) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @StateObject private var anchorRef = VolumesMenuAnchorRef()
    @StateObject private var hoverState = ToolboxHoverState()

    public init(
        activeMode: PaneViewMode,
        interfaceScale: Binding<InterfaceScale>,
        showLabel: Bool,
        onSelectMode: @escaping (PaneViewMode) -> Void
    ) {
        self.activeMode = activeMode
        self._interfaceScale = interfaceScale
        self.showLabel = showLabel
        self.onSelectMode = onSelectMode
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let primaryFG = appTheme.isAdaptiveSystemDefault ? Color.primary : appTheme.primaryText.swiftUIColor
        let secondaryFG = appTheme.isAdaptiveSystemDefault ? Color.secondary : appTheme.secondaryText.swiftUIColor
        let m = ToolbarMetrics(scale: interfaceScale)
        let btnW = ToolbarAdaptiveLayoutPlanner.toolboxButtonWidth(showLabel: showLabel, scale: interfaceScale)
        let btnH = m.scaleControlHeight(showLabel: showLabel)

        Button {
            FastTooltipPresenter.shared.hide()
            ViewAndScaleNSMenuPresenter.present(
                activeMode: activeMode,
                interfaceScale: interfaceScale,
                onSelectMode: onSelectMode,
                onSelectScale: { interfaceScale = $0 },
                anchorView: anchorRef.view
            )
        } label: {
            VStack(spacing: showLabel ? 2 : 0) {
                HStack(spacing: 2) {
                    Image(systemName: activeMode.systemImage)
                        .font(.system(size: m.symbolFontSize, weight: .semibold))
                        .foregroundStyle(primaryFG)
                    Image(systemName: "chevron.down")
                        .font(.system(size: max(8, m.labelFontSize - 1), weight: .bold))
                        .foregroundStyle(secondaryFG)
                }
                .frame(height: m.iconSize + 1.5)
                if showLabel {
                    Text(L10n.t("toolbar.view.short", "Вид"))
                        .font(.system(size: m.labelFontSize, weight: .medium))
                        .foregroundStyle(secondaryFG)
                        .lineLimit(1)
                }
            }
            .frame(width: btnW, height: btnH)
            .background(shape.fill(containerFill.opacity(hoverState.isHovered ? 1.0 : 0.88)))
            .overlay(
                shape.strokeBorder(
                    MacComanderTheme.cardStroke(isActive: false, colorScheme: colorScheme, theme: appTheme),
                    lineWidth: 0.7
                )
            )
            .background(VolumesMenuAnchorRepresentable(anchorRef: anchorRef))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hoverState.isHovered = $0 }
        .fastTooltip(L10n.f("toolbar.view_scale.tooltip", "Вид (%@) и масштаб (%@)", activeMode.title, interfaceScale.shortSymbol))
    }

    private var containerFill: Color {
        if !appTheme.isAdaptiveSystemDefault { return appTheme.elevatedBackground.swiftUIColor }
        return colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }
}

@MainActor
private final class ToolboxHoverState: ObservableObject {
    @Published var isHovered = false
}

@MainActor
enum ViewAndScaleNSMenuPresenter {
    static func present(
        activeMode: PaneViewMode,
        interfaceScale: InterfaceScale,
        onSelectMode: @escaping (PaneViewMode) -> Void,
        onSelectScale: @escaping (InterfaceScale) -> Void,
        anchorView: NSView?
    ) {
        let menu = NSMenu()
        let modeHeader = NSMenuItem(title: L10n.t("menu.panels.view_mode", "Вид вкладки"), action: nil, keyEquivalent: "")
        modeHeader.isEnabled = false
        menu.addItem(modeHeader)

        for mode in PaneViewMode.allCases {
            menu.addItem(ClosureMenuItem(
                title: mode.title,
                systemImage: mode.systemImage,
                isSelected: mode == activeMode
            ) { onSelectMode(mode) })
        }

        menu.addItem(.separator())
        let scaleHeader = NSMenuItem(title: L10n.t("toolbar.scale.header", "Масштаб интерфейса"), action: nil, keyEquivalent: "")
        scaleHeader.isEnabled = false
        menu.addItem(scaleHeader)

        for scale in InterfaceScale.allCases {
            menu.addItem(ClosureMenuItem(
                title: "\(scale.displayName) (\(scale.shortSymbol))",
                systemImage: "textformat.size",
                isSelected: scale == interfaceScale
            ) { onSelectScale(scale) })
        }

        if let view = anchorView {
            let point = NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4)
            menu.popUp(positioning: nil, at: point, in: view)
        } else if let event = NSApp.currentEvent, let view = event.window?.contentView {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }
}

/// Подписчики на активную панель для реактивного переключения вида вкладки в тулбаре.
struct ActivePaneViewModeToolbarHost: View {
    @ObservedObject var pane: FilePaneViewModel
    let showLabel: Bool

    var body: some View {
        ToolbarViewModeControl(activeMode: pane.activeViewMode, showLabel: showLabel) { mode in
            pane.setActiveTabViewMode(mode)
        }
    }
}

struct ActivePaneViewModeDeckHost: View {
    @ObservedObject var pane: FilePaneViewModel
    let showLabel: Bool
    let onExpandedChange: (Bool) -> Void

    var body: some View {
        ToolbarDeckFanControl(
            items: PaneViewMode.allCases.map {
                ToolbarDeckItem(value: $0, title: $0.title, shortSymbol: nil, systemImage: $0.systemImage, tooltip: "\($0.title): \($0.tooltip)")
            },
            selectedValue: pane.activeViewMode,
            showLabel: showLabel,
            onExpandedChange: onExpandedChange,
            onSelect: { pane.setActiveTabViewMode($0) }
        )
    }
}

struct ActivePaneToolboxMenuHost: View {
    @ObservedObject var pane: FilePaneViewModel
    @Binding var interfaceScale: InterfaceScale
    let showLabel: Bool

    var body: some View {
        ToolbarViewAndScaleToolboxButton(
            activeMode: pane.activeViewMode,
            interfaceScale: $interfaceScale,
            showLabel: showLabel
        ) { pane.setActiveTabViewMode($0) }
    }
}
