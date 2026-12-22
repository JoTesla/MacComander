import CoreModels
import SwiftUI

/// Общие геометрические метрики верхней панели инструментов для симметрии высоты и отступов.
public enum ToolbarMetrics {
    public static let labeledButtonHeight: CGFloat = 38
    public static let labeledButtonMinWidth: CGFloat = 44
    public static let compactButtonSize: CGFloat = 30
    public static let scaleControlPadding: CGFloat = 2
    public static let scaleSegmentSpacing: CGFloat = 2
    public static let scaleLabeledSegmentWidth: CGFloat = 46
    public static let scaleLabeledSegmentHeight: CGFloat = 34
    public static let scaleCompactSegmentSize: CGFloat = 26
    public static let toolbarHorizontalPadding: CGFloat = 12
    public static let sectionSpacing: CGFloat = 10

    /// Расчётная внешняя ширина переключателя масштаба.
    public static func scaleControlWidth(showLabel: Bool) -> CGFloat {
        let count = CGFloat(InterfaceScale.allCases.count)
        let segmentWidth = showLabel ? scaleLabeledSegmentWidth : scaleCompactSegmentSize
        return count * segmentWidth
            + max(0, count - 1) * scaleSegmentSpacing
            + scaleControlPadding * 2
    }

    /// Расчётная внешняя высота переключателя масштаба (совпадает с кнопками действий).
    public static func scaleControlHeight(showLabel: Bool) -> CGFloat {
        let segmentHeight = showLabel ? scaleLabeledSegmentHeight : scaleCompactSegmentSize
        return segmentHeight + scaleControlPadding * 2
    }
}

/// Сегментированный переключатель масштаба интерфейса (S / M / L / XL), синхронизированный по высоте с кнопками тулбара.
public struct ToolbarScaleControl: View {
    @Binding var interfaceScale: InterfaceScale
    let showLabel: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @StateObject private var hoverState = ScaleHoverState()

    public init(interfaceScale: Binding<InterfaceScale>, showLabel: Bool) {
        self._interfaceScale = interfaceScale
        self.showLabel = showLabel
    }

    public var body: some View {
        let containerShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: ToolbarMetrics.scaleSegmentSpacing) {
            ForEach(InterfaceScale.allCases, id: \.self) { scale in
                segmentButton(for: scale)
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
        .animation(.easeInOut(duration: 0.14), value: interfaceScale)
    }

    @ViewBuilder
    private func segmentButton(for scale: InterfaceScale) -> some View {
        let isSelected = interfaceScale == scale
        let isHovered = hoverState.hoveredScale == scale
        let primaryFG = appTheme.isAdaptiveSystemDefault ? Color.primary : appTheme.primaryText.swiftUIColor
        let secondaryFG = appTheme.isAdaptiveSystemDefault ? Color.secondary : appTheme.secondaryText.swiftUIColor
        let selectedFG = appTheme.isAdaptiveSystemDefault ? Color.primary : appTheme.accentColor.swiftUIColor
        let segmentShape = RoundedRectangle(cornerRadius: 6, style: .continuous)

        Button {
            FastTooltipPresenter.shared.hide()
            interfaceScale = scale
        } label: {
            segmentContent(
                for: scale,
                symbolColor: isSelected ? selectedFG : (isHovered ? primaryFG : secondaryFG),
                labelColor: isSelected ? selectedFG : secondaryFG
            )
            .frame(
                width: showLabel ? ToolbarMetrics.scaleLabeledSegmentWidth : ToolbarMetrics.scaleCompactSegmentSize,
                height: showLabel ? ToolbarMetrics.scaleLabeledSegmentHeight : ToolbarMetrics.scaleCompactSegmentSize
            )
            .background(
                segmentShape.fill(segmentFill(isSelected: isSelected, isHovered: isHovered, primaryFG: primaryFG))
            )
            .overlay(
                segmentShape.strokeBorder(
                    segmentStroke(isSelected: isSelected),
                    lineWidth: 0.6
                )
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
            hoverState.hoveredScale = hovered ? scale : (hoverState.hoveredScale == scale ? nil : hoverState.hoveredScale)
        }
        .fastTooltip(L10n.f("toolbar.scale.tooltip", "Масштаб: %@ (Cmd + / Cmd - / Cmd 0)", scale.displayName))
    }

    @ViewBuilder
    private func segmentContent(for scale: InterfaceScale, symbolColor: Color, labelColor: Color) -> some View {
        if showLabel {
            VStack(spacing: 2) {
                Text(scale.shortSymbol)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(symbolColor)
                    .frame(height: 15)
                Text(scale.compactLabel)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        } else {
            Text(scale.shortSymbol)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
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
private final class ScaleHoverState: ObservableObject {
    @Published var hoveredScale: InterfaceScale?
}
