import CoreModels
import SwiftUI

/// Общие геометрические метрики верхней панели инструментов, масштабируемые по `InterfaceScale`.
public struct ToolbarMetrics: Sendable {
    public let labeledButtonHeight: CGFloat
    public let labeledButtonMinWidth: CGFloat
    public let compactButtonSize: CGFloat
    public let scaleLabeledSegmentWidth: CGFloat
    public let scaleLabeledSegmentHeight: CGFloat
    public let scaleCompactSegmentSize: CGFloat
    public let pillHeight: CGFloat
    public let compactVolumeWidth: CGFloat
    public let iconSize: CGFloat
    public let labelFontSize: CGFloat
    public let symbolFontSize: CGFloat
    public let deckCardLabeledWidth: CGFloat
    public let deckCardCompactWidth: CGFloat
    public let toolboxLabeledWidth: CGFloat
    public let toolboxCompactWidth: CGFloat

    public static let scaleControlPadding: CGFloat = 2
    public static let scaleSegmentSpacing: CGFloat = 2
    public static let toolbarHorizontalPadding: CGFloat = 12
    public static let sectionSpacing: CGFloat = 10

    public static let standard = ToolbarMetrics(scale: .standard)
    public static var labeledButtonHeight: CGFloat { standard.labeledButtonHeight }
    public static var labeledButtonMinWidth: CGFloat { standard.labeledButtonMinWidth }
    public static var compactButtonSize: CGFloat { standard.compactButtonSize }
    public static var scaleLabeledSegmentWidth: CGFloat { standard.scaleLabeledSegmentWidth }
    public static var scaleLabeledSegmentHeight: CGFloat { standard.scaleLabeledSegmentHeight }
    public static var scaleCompactSegmentSize: CGFloat { standard.scaleCompactSegmentSize }

    public init(scale: InterfaceScale) {
        switch scale {
        case .compact:
            labeledButtonHeight = 34; labeledButtonMinWidth = 40; compactButtonSize = 26
            scaleLabeledSegmentWidth = 42; scaleLabeledSegmentHeight = 30; scaleCompactSegmentSize = 23
            pillHeight = 26; compactVolumeWidth = 26
            iconSize = 11.5; labelFontSize = 8.5; symbolFontSize = 11.0
            deckCardLabeledWidth = 50; deckCardCompactWidth = 30; toolboxLabeledWidth = 44; toolboxCompactWidth = 28
        case .standard:
            labeledButtonHeight = 38; labeledButtonMinWidth = 44; compactButtonSize = 30
            scaleLabeledSegmentWidth = 46; scaleLabeledSegmentHeight = 34; scaleCompactSegmentSize = 26
            pillHeight = 30; compactVolumeWidth = 30
            iconSize = 13.5; labelFontSize = 9.0; symbolFontSize = 12.0
            deckCardLabeledWidth = 58; deckCardCompactWidth = 34; toolboxLabeledWidth = 50; toolboxCompactWidth = 32
        case .large:
            labeledButtonHeight = 44; labeledButtonMinWidth = 52; compactButtonSize = 36
            scaleLabeledSegmentWidth = 54; scaleLabeledSegmentHeight = 40; scaleCompactSegmentSize = 31
            pillHeight = 35; compactVolumeWidth = 35
            iconSize = 15.5; labelFontSize = 10.5; symbolFontSize = 14.0
            deckCardLabeledWidth = 66; deckCardCompactWidth = 40; toolboxLabeledWidth = 58; toolboxCompactWidth = 38
        case .extraLarge:
            labeledButtonHeight = 50; labeledButtonMinWidth = 60; compactButtonSize = 42
            scaleLabeledSegmentWidth = 62; scaleLabeledSegmentHeight = 46; scaleCompactSegmentSize = 36
            pillHeight = 40; compactVolumeWidth = 40
            iconSize = 18.0; labelFontSize = 12.0; symbolFontSize = 16.0
            deckCardLabeledWidth = 74; deckCardCompactWidth = 46; toolboxLabeledWidth = 66; toolboxCompactWidth = 44
        }
    }

    /// Расчётная внешняя ширина переключателя масштаба.
    public func scaleControlWidth(showLabel: Bool) -> CGFloat {
        let count = CGFloat(InterfaceScale.allCases.count)
        let segmentWidth = showLabel ? scaleLabeledSegmentWidth : scaleCompactSegmentSize
        return count * segmentWidth + max(0, count - 1) * Self.scaleSegmentSpacing + Self.scaleControlPadding * 2
    }

    /// Расчётная внешняя высота переключателя масштаба (совпадает с кнопками действий).
    public func scaleControlHeight(showLabel: Bool) -> CGFloat {
        (showLabel ? scaleLabeledSegmentHeight : scaleCompactSegmentSize) + Self.scaleControlPadding * 2
    }

    public static func scaleControlWidth(showLabel: Bool, scale: InterfaceScale = .standard) -> CGFloat {
        ToolbarMetrics(scale: scale).scaleControlWidth(showLabel: showLabel)
    }

    public static func scaleControlHeight(showLabel: Bool, scale: InterfaceScale = .standard) -> CGFloat {
        ToolbarMetrics(scale: scale).scaleControlHeight(showLabel: showLabel)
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
        let metrics = ToolbarMetrics(scale: interfaceScale)
        let containerShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: ToolbarMetrics.scaleSegmentSpacing) {
            ForEach(InterfaceScale.allCases, id: \.self) { scale in
                segmentButton(for: scale, metrics: metrics)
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
    private func segmentButton(for scale: InterfaceScale, metrics: ToolbarMetrics) -> some View {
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
            .overlay(segmentShape.strokeBorder(segmentStroke(isSelected: isSelected), lineWidth: 0.6))
            .shadow(
                color: isSelected && appTheme.isAdaptiveSystemDefault && colorScheme == .light ? Color.black.opacity(0.10) : .clear,
                radius: 1.5, x: 0, y: 0.5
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
    private func segmentContent(for scale: InterfaceScale, metrics: ToolbarMetrics, symbolColor: Color, labelColor: Color) -> some View {
        if showLabel {
            VStack(spacing: 2) {
                Text(scale.shortSymbol)
                    .font(.system(size: metrics.symbolFontSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(symbolColor)
                    .frame(height: metrics.iconSize + 1.5)
                Text(scale.compactLabel)
                    .font(.system(size: metrics.labelFontSize, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        } else {
            Text(scale.shortSymbol)
                .font(.system(size: metrics.symbolFontSize, weight: .semibold, design: .rounded))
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
