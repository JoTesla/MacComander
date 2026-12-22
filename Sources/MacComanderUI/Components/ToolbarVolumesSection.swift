import CoreFileSystem
import CoreModels
import SwiftUI

/// Адаптивная секция дисков: поштучно сжимает кнопки справа налево в иконки и плавно уходит в fade-ленту с меню [▾].
public struct ToolbarVolumesSection: View {
    let volumes: [VolumeEntry]
    let interfaceScale: InterfaceScale
    let showLabel: Bool
    let onSelectVolume: (URL) -> Void
    let onUnmountVolume: (VolumeEntry) -> Void
    let onConnectNetworkDrive: (() -> Void)?

    public init(
        volumes: [VolumeEntry],
        interfaceScale: InterfaceScale,
        showLabel: Bool,
        onUnmountVolume: @escaping (VolumeEntry) -> Void = { _ in },
        onConnectNetworkDrive: (() -> Void)? = nil,
        onSelectVolume: @escaping (URL) -> Void
    ) {
        self.volumes = volumes
        self.interfaceScale = interfaceScale
        self.showLabel = showLabel
        self.onUnmountVolume = onUnmountVolume
        self.onConnectNetworkDrive = onConnectNetworkDrive
        self.onSelectVolume = onSelectVolume
    }

    /// Возвращает имя SF Symbol для указанного типа тома.
    public nonisolated static func iconName(for kind: VolumeKind) -> String {
        switch kind {
        case .root: return "internaldrive"
        case .home: return "house"
        case .external: return "externaldrive"
        case .icloud: return "icloud"
        case .network: return "externaldrive.connected.to.line.below"
        case .volume: return "opticaldiscdrive"
        }
    }

    public var body: some View {
        if volumes.isEmpty {
            EmptyView()
        } else {
            let items = ToolbarVolumeItem.buildItems(
                volumes: volumes,
                includeConnectDrive: onConnectNetworkDrive != nil
            )
            let m = ToolbarMetrics(scale: interfaceScale)
            let textFontSize = max(10, CGFloat(interfaceScale.fontSize - 1))
            let fullWidths = items.map {
                ToolbarVolumesLayoutPlanner.estimatedFullWidth(
                    title: $0.title, hasInlineEject: $0.hasInlineEject, textFontSize: textFontSize
                )
            }
            GeometryReader { proxy in
                let plan = ToolbarVolumesLayoutPlanner.plan(
                    fullWidths: fullWidths, availableWidth: proxy.size.width, compactItemWidth: m.compactVolumeWidth
                )
                content(for: items, plan: plan, textFontSize: textFontSize, metrics: m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .animation(.easeOut(duration: 0.12), value: plan.expandedCount)
            }
            .frame(height: m.pillHeight)
        }
    }

    @ViewBuilder
    private func content(for items: [ToolbarVolumeItem], plan: ToolbarVolumesLayoutPlan, textFontSize: CGFloat, metrics: ToolbarMetrics) -> some View {
        if plan.showsMenuOnly {
            overflowMenuButton(showsHouseIcon: true, metrics: metrics)
        } else if plan.showsOverflowAndFade {
            HStack(spacing: ToolbarVolumesLayoutPlanner.overflowSpacing) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ToolbarVolumesLayoutPlanner.itemSpacing) {
                        ForEach(items) { item in
                            pillView(for: item, isExpanded: false, textFontSize: textFontSize, metrics: metrics)
                        }
                    }
                    .padding(.trailing, 14)
                }
                .mask {
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: ToolbarVolumesLayoutPlanner.fadeWidth)
                    }
                }
                overflowMenuButton(showsHouseIcon: false, metrics: metrics)
            }
        } else {
            HStack(spacing: ToolbarVolumesLayoutPlanner.itemSpacing) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    pillView(for: item, isExpanded: index < plan.expandedCount, textFontSize: textFontSize, metrics: metrics)
                }
            }
        }
    }

    private func pillView(for item: ToolbarVolumeItem, isExpanded: Bool, textFontSize: CGFloat, metrics: ToolbarMetrics) -> VolumePillView {
        VolumePillView(item: item, isExpanded: isExpanded, textFontSize: textFontSize, metrics: metrics, onPrimaryAction: {
            switch item.kind {
            case .volume(let volume): onSelectVolume(volume.url)
            case .connectDrive: onConnectNetworkDrive?()
            }
        }, onUnmountVolume: onUnmountVolume)
    }

    private func overflowMenuButton(showsHouseIcon: Bool, metrics: ToolbarMetrics) -> VolumesOverflowButton {
        VolumesOverflowButton(showsHouseIcon: showsHouseIcon, volumes: volumes, metrics: metrics, onSelectVolume: onSelectVolume, onUnmountVolume: onUnmountVolume, onConnectNetworkDrive: onConnectNetworkDrive)
    }
}

@MainActor
private final class PillHoverState: ObservableObject {
    @Published var isHovered = false
}

private struct VolumePillChromeModifier: ViewModifier {
    let isHovered: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let fill: Color = if !appTheme.isAdaptiveSystemDefault {
            appTheme.elevatedBackground.swiftUIColor
        } else if colorScheme == .dark {
            Color.white.opacity(isHovered ? 0.14 : 0.08)
        } else {
            Color.white.opacity(isHovered ? 1.0 : 0.90)
        }
        content
            .background(shape.fill(fill))
            .overlay(
                shape.strokeBorder(
                    MacComanderTheme.cardStroke(isActive: false, colorScheme: colorScheme, theme: appTheme),
                    lineWidth: 0.8
                )
            )
            .shadow(
                color: appTheme.isAdaptiveSystemDefault && colorScheme == .light
                    ? Color.black.opacity(0.05)
                    : .clear,
                radius: 1,
                x: 0,
                y: 0.5
            )
            .contentShape(shape)
    }
}

private struct VolumePillView: View {
    let item: ToolbarVolumeItem
    let isExpanded: Bool
    let textFontSize: CGFloat
    let metrics: ToolbarMetrics
    let onPrimaryAction: () -> Void
    let onUnmountVolume: (VolumeEntry) -> Void

    @StateObject private var hoverState = PillHoverState()
    @Environment(\.appTheme) private var appTheme

    var body: some View {
        HStack(spacing: 0) {
            Button {
                FastTooltipPresenter.shared.hide()
                onPrimaryAction()
            } label: {
                if isExpanded {
                    HStack(spacing: 5) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: max(11, metrics.iconSize - 1), weight: .medium))
                            .frame(width: round(metrics.iconSize + 2.5))
                        Text(item.title)
                            .font(.system(size: textFontSize, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, item.hasInlineEject ? 4 : 9)
                    .frame(height: metrics.pillHeight)
                } else {
                    Image(systemName: item.systemImage)
                        .font(.system(size: max(11, metrics.iconSize - 0.5), weight: .medium))
                        .frame(width: metrics.compactVolumeWidth, height: metrics.pillHeight)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(appTheme.resolvedPrimaryText)
            .fastTooltip(item.tooltip)

            if isExpanded, item.hasInlineEject, let ejectVolume = item.ejectableVolume {
                Rectangle()
                    .fill(appTheme.resolvedSecondaryText.opacity(0.32))
                    .frame(width: 0.7, height: 14)

                Button {
                    FastTooltipPresenter.shared.hide()
                    onUnmountVolume(ejectVolume)
                } label: {
                    Image(systemName: "eject.fill")
                        .font(.system(size: max(9, metrics.labelFontSize + 1)))
                        .foregroundStyle(appTheme.resolvedSecondaryText)
                        .frame(width: max(20, round(metrics.pillHeight * 0.72)), height: metrics.pillHeight)
                }
                .buttonStyle(.plain)
                .fastTooltip(L10n.f("toolbar.volumes.unmount_tooltip", "Отключить сетевой диск «%@»", item.title))
            }
        }
        .modifier(VolumePillChromeModifier(isHovered: hoverState.isHovered))
        .onHover { hoverState.isHovered = $0 }
        .contextMenu {
            if let ejectVolume = item.ejectableVolume {
                Button(L10n.f("drive.unmount_item", "Отключить «%@»", ejectVolume.displayName)) {
                    onUnmountVolume(ejectVolume)
                }
            }
        }
    }
}

private struct VolumesOverflowButton: View {
    let showsHouseIcon: Bool
    let volumes: [VolumeEntry]
    let metrics: ToolbarMetrics
    let onSelectVolume: (URL) -> Void
    let onUnmountVolume: (VolumeEntry) -> Void
    let onConnectNetworkDrive: (() -> Void)?

    @StateObject private var hoverState = PillHoverState()
    @StateObject private var anchorRef = VolumesMenuAnchorRef()
    @Environment(\.appTheme) private var appTheme

    var body: some View {
        let width = showsHouseIcon
            ? ToolbarVolumesLayoutPlanner.menuOnlyButtonWidth
            : ToolbarVolumesLayoutPlanner.overflowButtonWidth
        Button {
            FastTooltipPresenter.shared.hide()
            VolumesNSMenuPresenter.present(
                volumes: volumes,
                onSelectVolume: onSelectVolume,
                onUnmountVolume: onUnmountVolume,
                onConnectNetworkDrive: onConnectNetworkDrive,
                anchorView: anchorRef.view
            )
        } label: {
            HStack(spacing: 4) {
                if showsHouseIcon {
                    Image(systemName: "house")
                        .font(.system(size: max(11, metrics.iconSize - 0.5), weight: .medium))
                        .foregroundStyle(appTheme.resolvedPrimaryText)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: max(8, metrics.labelFontSize), weight: .semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
            .frame(width: width, height: metrics.pillHeight)
            .modifier(VolumePillChromeModifier(isHovered: hoverState.isHovered))
        }
        .buttonStyle(.plain)
        .background(VolumesMenuAnchorRepresentable(anchorRef: anchorRef))
        .onHover { hoverState.isHovered = $0 }
        .fastTooltip(showsHouseIcon ? L10n.t("toolbar.volumes.places_and_drives", "Места и диски") : L10n.t("toolbar.volumes.all_drives", "Все диски и места"))
    }
}
