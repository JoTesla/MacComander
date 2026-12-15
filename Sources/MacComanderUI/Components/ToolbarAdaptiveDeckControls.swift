import AppKit
import CoreModels
import SwiftUI

/// Режим отображения правых переключателей тулбара (Вид вкладки и Масштаб).
public enum ToolbarRightControlsMode: String, Sendable, Equatable {
    case expanded
    case deck
    case toolboxMenu
}

/// Расчёт адаптивного переключения правых блоков тулбара: полный вид -> веер карт -> тулбокс-меню.
public enum ToolbarAdaptiveLayoutPlanner {
    private static let actionTitles = [
        "Скрытые", "Уравнять", "Размеры", "Имена", "Сравнить",
        "Синхр.", "Хэши", "Сеть", "Поиск", "Терминал", "Настройки"
    ]

    public static func viewModeExpandedWidth(showLabel: Bool) -> CGFloat {
        let segW = showLabel ? ToolbarMetrics.scaleLabeledSegmentWidth : ToolbarMetrics.scaleCompactSegmentSize
        return CGFloat(PaneViewMode.allCases.count) * segW
            + CGFloat(max(0, PaneViewMode.allCases.count - 1)) * ToolbarMetrics.scaleSegmentSpacing
            + ToolbarMetrics.scaleControlPadding * 2
    }

    public static func deckCardWidth(showLabel: Bool) -> CGFloat {
        showLabel ? 58 : 34
    }

    public static func toolboxButtonWidth(showLabel: Bool) -> CGFloat {
        showLabel ? 50 : 32
    }

    public static func estimatedActionsWidth(showLabel: Bool) -> CGFloat {
        let spacing = CGFloat(max(0, actionTitles.count - 1)) * 2
        if !showLabel {
            return CGFloat(actionTitles.count) * ToolbarMetrics.compactButtonSize + spacing
        }
        let font = NSFont.systemFont(ofSize: 9, weight: .medium)
        let widths = actionTitles.reduce(CGFloat(0)) { total, title in
            let textW = ceil((title as NSString).size(withAttributes: [.font: font]).width)
            return total + max(ToolbarMetrics.labeledButtonMinWidth, textW + 10)
        }
        return widths + spacing
    }

    public static func mode(
        innerWidth: CGFloat,
        fullVolumesWidth: CGFloat,
        compactVolumesWidth: CGFloat,
        actionsWidth: CGFloat,
        showLabel: Bool
    ) -> ToolbarRightControlsMode {
        let expandedRight = viewModeExpandedWidth(showLabel: showLabel)
            + ToolbarMetrics.scaleControlWidth(showLabel: showLabel)
            + ToolbarMetrics.sectionSpacing
        if fullVolumesWidth + actionsWidth + expandedRight + ToolbarMetrics.sectionSpacing * 2 <= innerWidth {
            return .expanded
        }
        let deckRight = deckCardWidth(showLabel: showLabel) * 2 + ToolbarMetrics.sectionSpacing
        if compactVolumesWidth + actionsWidth + deckRight + ToolbarMetrics.sectionSpacing * 2 <= innerWidth {
            return .deck
        }
        return .toolboxMenu
    }

    /// Горизонтальное смещение карты внутри веера: при свёрнутой стопке все карты собираются к правому краю.
    public static func fanOffset(index: Int, count: Int, segmentStep: CGFloat, isExpanded: Bool) -> CGFloat {
        guard !isExpanded else { return 0 }
        return CGFloat(max(0, count - 1 - index)) * segmentStep
    }
}

/// Описание одной карты внутри раскладывающейся колоды тулбара.
public struct ToolbarDeckItem<Value: Hashable & Sendable>: Identifiable {
    public let value: Value
    public let title: String
    public let shortSymbol: String?
    public let systemImage: String?
    public let tooltip: String

    public var id: Value { value }
}

@MainActor
final class DeckFanHoverState: ObservableObject {
    @Published var isExpanded = false
    @Published var hoveredIndex: Int?
    private var baseHovered = false
    private var fanHovered = false
    private var collapseTask: Task<Void, Never>?

    func updateBaseHover(_ hovered: Bool) {
        baseHovered = hovered
        if hovered { collapseTask?.cancel(); collapseTask = nil; isExpanded = true } else { scheduleUpdate() }
    }

    func updateFanHover(_ hovered: Bool) {
        if hovered {
            guard isExpanded else { return }
            collapseTask?.cancel(); collapseTask = nil; fanHovered = true
        } else {
            fanHovered = false; hoveredIndex = nil; scheduleUpdate()
        }
    }

    func collapseImmediately() {
        collapseTask?.cancel(); collapseTask = nil
        baseHovered = false; fanHovered = false; hoveredIndex = nil; isExpanded = false
    }

    private func scheduleUpdate() {
        collapseTask?.cancel()
        if baseHovered || (isExpanded && fanHovered) { collapseTask = nil; isExpanded = true; return }
        collapseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            guard let self, !Task.isCancelled, !self.baseHovered, !self.fanHovered else { return }
            self.fanHovered = false; self.hoveredIndex = nil; self.isExpanded = false
        }
    }
}

/// Схлопнутая карточка-стопка, раскладывающаяся веером при наведении мыши как карты на столе.
public struct ToolbarDeckFanControl<Value: Hashable & Sendable>: View {
    let items: [ToolbarDeckItem<Value>]
    let selectedValue: Value
    let showLabel: Bool
    let onSelect: (Value) -> Void
    let onExpandedChange: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @StateObject private var state = DeckFanHoverState()

    public init(
        items: [ToolbarDeckItem<Value>],
        selectedValue: Value,
        showLabel: Bool,
        onExpandedChange: @escaping (Bool) -> Void = { _ in },
        onSelect: @escaping (Value) -> Void
    ) {
        self.items = items
        self.selectedValue = selectedValue
        self.showLabel = showLabel
        self.onExpandedChange = onExpandedChange
        self.onSelect = onSelect
    }

    public var body: some View {
        let cardW = ToolbarAdaptiveLayoutPlanner.deckCardWidth(showLabel: showLabel)
        let cardH = ToolbarMetrics.scaleControlHeight(showLabel: showLabel)
        let selectedItem = items.first(where: { $0.value == selectedValue }) ?? items[0]
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        ZStack(alignment: .trailing) {
            shape
                .fill(backdropFill.opacity(0.65))
                .overlay(shape.strokeBorder(cardStroke.opacity(0.7), lineWidth: 0.6))
                .frame(width: cardW - 4, height: cardH - 4)
                .offset(x: -4, y: 1)

            Button {
                FastTooltipPresenter.shared.hide()
                if state.isExpanded { state.collapseImmediately() } else { state.updateBaseHover(true) }
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.compact.left")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(secondaryFG.opacity(0.75))
                    itemContent(item: selectedItem, symbolColor: selectedFG, labelColor: secondaryFG)
                }
                .frame(width: cardW, height: cardH)
                .background(shape.fill(backdropFill))
                .overlay(shape.strokeBorder(cardStroke, lineWidth: 0.7))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { state.updateBaseHover($0) }
            .fastTooltip(selectedItem.tooltip)
        }
        .frame(width: cardW, height: cardH)
        .overlay(alignment: .trailing) {
            if state.isExpanded {
                expandedFanCapsule(cardH: cardH)
                    .allowsHitTesting(state.isExpanded)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)),
                        removal: .identity
                    ))
            }
        }
        .onChange(of: state.isExpanded) { _, expanded in onExpandedChange(expanded) }
        .onDisappear { state.collapseImmediately() }
        .animation(state.isExpanded ? .easeOut(duration: 0.16) : nil, value: state.isExpanded)
    }

    private func expandedFanCapsule(cardH: CGFloat) -> some View {
        let segW = showLabel ? ToolbarMetrics.scaleLabeledSegmentWidth : ToolbarMetrics.scaleCompactSegmentSize
        let segH = showLabel ? ToolbarMetrics.scaleLabeledSegmentHeight : ToolbarMetrics.scaleCompactSegmentSize
        let step = segW + ToolbarMetrics.scaleSegmentSpacing
        let capsuleShape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        return HStack(spacing: ToolbarMetrics.scaleSegmentSpacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isSelected = item.value == selectedValue
                let isHovered = state.hoveredIndex == index
                let segShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                let fanOffset = ToolbarAdaptiveLayoutPlanner.fanOffset(
                    index: index, count: items.count, segmentStep: step, isExpanded: state.isExpanded
                )
                Button {
                    FastTooltipPresenter.shared.hide()
                    onSelect(item.value)
                    state.collapseImmediately()
                } label: {
                    itemContent(
                        item: item,
                        symbolColor: isSelected ? selectedFG : (isHovered ? primaryFG : secondaryFG),
                        labelColor: isSelected ? selectedFG : secondaryFG
                    )
                    .frame(width: segW, height: segH)
                    .background(segShape.fill(segmentFill(isSelected: isSelected, isHovered: isHovered)))
                    .overlay(segShape.strokeBorder(isSelected ? cardStroke : .clear, lineWidth: 0.6))
                    .contentShape(segShape)
                }
                .buttonStyle(.plain)
                .offset(x: fanOffset)
                .zIndex(isSelected ? 2 : 1)
                .onHover { hovered in
                    state.hoveredIndex = hovered ? index : (state.hoveredIndex == index ? nil : state.hoveredIndex)
                }
                .fastTooltip(item.tooltip)
            }
        }
        .padding(ToolbarMetrics.scaleControlPadding)
        .frame(height: cardH)
        .background(capsuleShape.fill(.ultraThickMaterial))
        .background(capsuleShape.fill(backdropFill))
        .overlay(capsuleShape.strokeBorder(cardStroke, lineWidth: 0.8))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.16), radius: 10, x: -2, y: 3)
        .onHover { state.updateFanHover($0) }
    }

    @ViewBuilder
    private func itemContent(item: ToolbarDeckItem<Value>, symbolColor: Color, labelColor: Color) -> some View {
        VStack(spacing: showLabel ? 2 : 0) {
            if let img = item.systemImage {
                Image(systemName: img)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(symbolColor)
                    .frame(height: 15)
            } else if let symbol = item.shortSymbol {
                Text(symbol)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(symbolColor)
                    .frame(height: 15)
            }
            if showLabel {
                Text(item.title)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private var primaryFG: Color { appTheme.isAdaptiveSystemDefault ? .primary : appTheme.primaryText.swiftUIColor }
    private var secondaryFG: Color { appTheme.isAdaptiveSystemDefault ? .secondary : appTheme.secondaryText.swiftUIColor }
    private var selectedFG: Color { appTheme.isAdaptiveSystemDefault ? .primary : appTheme.accentColor.swiftUIColor }
    private var cardStroke: Color { MacComanderTheme.cardStroke(isActive: false, colorScheme: colorScheme, theme: appTheme) }
    private var backdropFill: Color {
        if !appTheme.isAdaptiveSystemDefault { return appTheme.cardBackground.swiftUIColor }
        return colorScheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color.white
    }

    private func segmentFill(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            if !appTheme.isAdaptiveSystemDefault { return appTheme.accentColor.swiftUIColor.opacity(0.24) }
            return colorScheme == .dark ? Color.white.opacity(0.18) : Color.accentColor.opacity(0.14)
        }
        return isHovered ? primaryFG.opacity(0.08) : Color.clear
    }
}
