import CoreModels
import SwiftUI

/// Сегментированный переключатель режима вида активной вкладки (`Таблица` / `Список` / `Папки`).
public struct ToolbarViewModeControl: View {
    let activeMode: PaneViewMode
    let showLabel: Bool
    let onSelect: (PaneViewMode) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @Environment(\.interfaceScale) private var interfaceScale
    @StateObject private var hoverState = ViewModeHoverState()

    public init(activeMode: PaneViewMode, showLabel: Bool, onSelect: @escaping (PaneViewMode) -> Void) {
        self.activeMode = activeMode
        self.showLabel = showLabel
        self.onSelect = onSelect
    }

    public var body: some View {
        let metrics = ToolbarMetrics(scale: interfaceScale)
        let containerShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: ToolbarMetrics.scaleSegmentSpacing) {
            ForEach(PaneViewMode.allCases, id: \.self) { mode in
                segmentButton(for: mode, metrics: metrics)
            }
        }
        .padding(ToolbarMetrics.scaleControlPadding)
        .background(containerShape.fill(containerBackground))
        .overlay(
            containerShape.strokeBorder(
                MacComanderTheme.cardStroke(isActive: false, colorScheme: colorScheme, theme: appTheme),
                lineWidth: 0.7
            )
        )
        .animation(.easeInOut(duration: 0.14), value: activeMode)
    }

    @ViewBuilder
    private func segmentButton(for mode: PaneViewMode, metrics: ToolbarMetrics) -> some View {
        let isSelected = activeMode == mode
        let isHovered = hoverState.hoveredMode == mode
        let primaryFG = appTheme.isAdaptiveSystemDefault ? Color.primary : appTheme.primaryText.swiftUIColor
        let secondaryFG = appTheme.isAdaptiveSystemDefault ? Color.secondary : appTheme.secondaryText.swiftUIColor
        let selectedFG = appTheme.isAdaptiveSystemDefault ? Color.primary : appTheme.accentColor.swiftUIColor
        let segmentShape = RoundedRectangle(cornerRadius: 6, style: .continuous)

        Button {
            FastTooltipPresenter.shared.hide()
            onSelect(mode)
        } label: {
            segmentContent(
                for: mode,
                metrics: metrics,
                symbolColor: isSelected ? selectedFG : (isHovered ? primaryFG : secondaryFG),
                labelColor: isSelected ? selectedFG : secondaryFG
            )
            .frame(
                width: showLabel ? metrics.scaleLabeledSegmentWidth : metrics.scaleCompactSegmentSize,
                height: showLabel ? metrics.scaleLabeledSegmentHeight : metrics.scaleCompactSegmentSize
            )
            .background(
                segmentShape.fill(segmentFill(isSelected: isSelected, isHovered: isHovered, primaryFG: primaryFG))
            )
            .overlay(
                segmentShape.strokeBorder(segmentStroke(isSelected: isSelected), lineWidth: 0.6)
            )
            .shadow(
                color: isSelected && appTheme.isAdaptiveSystemDefault && colorScheme == .light
                    ? Color.black.opacity(0.10)
                    : .clear,
                radius: 1.5,
                x: 0,
                y: 0.5
            )
            .contentShape(segmentShape)
        }
        .buttonStyle(.plain)
        .onHover { hovered in
            hoverState.hoveredMode = hovered ? mode : (hoverState.hoveredMode == mode ? nil : hoverState.hoveredMode)
        }
        .fastTooltip("\(mode.title): \(mode.tooltip)")
    }

    @ViewBuilder
    private func segmentContent(for mode: PaneViewMode, metrics: ToolbarMetrics, symbolColor: Color, labelColor: Color) -> some View {
        if showLabel {
            VStack(spacing: 2) {
                Image(systemName: mode.systemImage)
                    .font(.system(size: metrics.symbolFontSize, weight: .semibold))
                    .foregroundStyle(symbolColor)
                    .frame(height: metrics.iconSize + 1.5)
                Text(mode.title)
                    .font(.system(size: metrics.labelFontSize, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        } else {
            Image(systemName: mode.systemImage)
                .font(.system(size: metrics.symbolFontSize, weight: .semibold))
                .foregroundStyle(symbolColor)
        }
    }

    private var containerBackground: Color {
        if !appTheme.isAdaptiveSystemDefault {
            return appTheme.elevatedBackground.swiftUIColor.opacity(0.85)
        }
        return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    private func segmentFill(isSelected: Bool, isHovered: Bool, primaryFG: Color) -> Color {
        if isSelected {
            if !appTheme.isAdaptiveSystemDefault {
                return appTheme.accentColor.swiftUIColor.opacity(0.22)
            }
            return colorScheme == .dark ? Color.white.opacity(0.18) : Color.white
        }
        return isHovered ? primaryFG.opacity(0.06) : Color.clear
    }

    private func segmentStroke(isSelected: Bool) -> Color {
        guard isSelected else { return .clear }
        if !appTheme.isAdaptiveSystemDefault {
            return appTheme.accentColor.swiftUIColor.opacity(0.42)
        }
        return colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08)
    }
}

@MainActor
private final class ViewModeHoverState: ObservableObject {
    @Published var hoveredMode: PaneViewMode?
}
