import AppKit
import CoreFileSystem
import CoreModels
import SwiftUI

/// Элемент левой секции тулбара (том ФС или кнопка подключения сетевого диска).
public struct ToolbarVolumeItem: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case volume(VolumeEntry)
        case connectDrive
    }

    public let id: String
    public let title: String
    public let systemImage: String
    public let tooltip: String
    public let kind: Kind

    public init(id: String, title: String, systemImage: String, tooltip: String, kind: Kind) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.tooltip = tooltip
        self.kind = kind
    }

    public var hasInlineEject: Bool {
        if case .volume(let volume) = kind {
            return volume.kind == .network
        }
        return false
    }

    public var ejectableVolume: VolumeEntry? {
        if case .volume(let volume) = kind, volume.isEjectable || volume.kind == .network {
            return volume
        }
        return nil
    }

    public static func buildItems(volumes: [VolumeEntry], includeConnectDrive: Bool) -> [ToolbarVolumeItem] {
        var result = volumes.map { volume in
            ToolbarVolumeItem(
                id: volume.id.absoluteString,
                title: volume.displayName,
                systemImage: ToolbarVolumesSection.iconName(for: volume.kind),
                tooltip: L10n.f("toolbar.volumes.open_tooltip", "Открыть «%@»", volume.displayName),
                kind: .volume(volume)
            )
        }
        if includeConnectDrive && !volumes.isEmpty {
            result.append(
                ToolbarVolumeItem(
                    id: "connect-network-drive",
                    title: L10n.t("toolbar.volumes.connect_short", "Диск"),
                    systemImage: "externaldrive.badge.plus",
                    tooltip: L10n.t("toolbar.volumes.connect_tooltip", "Подключить сетевой диск SMB / FTP / SFTP (⌘K)"),
                    kind: .connectDrive
                )
            )
        }
        return result
    }
}

/// План адаптивной раскладки кнопок дисков для текущей доступной ширины.
public struct ToolbarVolumesLayoutPlan: Equatable, Sendable {
    public let expandedCount: Int
    public let showsOverflowAndFade: Bool
    public let showsMenuOnly: Bool

    public init(expandedCount: Int, showsOverflowAndFade: Bool, showsMenuOnly: Bool) {
        self.expandedCount = expandedCount
        self.showsOverflowAndFade = showsOverflowAndFade
        self.showsMenuOnly = showsMenuOnly
    }
}

/// Расчёт поштучного сворачивания кнопок справа налево и перехода в fade-ленту с кнопкой меню.
public enum ToolbarVolumesLayoutPlanner {
    public static let pillHeight: CGFloat = 30
    public static let compactItemWidth: CGFloat = 30
    public static let itemSpacing: CGFloat = 6
    public static let overflowButtonWidth: CGFloat = 26
    public static let menuOnlyButtonWidth: CGFloat = 44
    public static let overflowSpacing: CGFloat = 4
    public static let fadeWidth: CGFloat = 22
    public static let menuOnlyThreshold: CGFloat = 58

    /// Оценивает полную ширину кнопки диска с текстом.
    public static func estimatedFullWidth(title: String, hasInlineEject: Bool, textFontSize: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: textFontSize, weight: .medium)
        let textWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        return textWidth + (hasInlineEject ? 61 : 43)
    }

    /// Выбирает сколько первых элементов оставить с текстом, остальные сжав в квадратные иконки, либо включает fade-ленту.
    public static func plan(
        fullWidths: [CGFloat],
        availableWidth: CGFloat,
        compactItemWidth: CGFloat = compactItemWidth
    ) -> ToolbarVolumesLayoutPlan {
        guard !fullWidths.isEmpty else {
            return ToolbarVolumesLayoutPlan(expandedCount: 0, showsOverflowAndFade: false, showsMenuOnly: false)
        }
        let spacingTotal = CGFloat(max(0, fullWidths.count - 1)) * itemSpacing
        for expandedCount in stride(from: fullWidths.count, through: 0, by: -1) {
            let expandedWidth = fullWidths.prefix(expandedCount).reduce(0, +)
            let compactWidth = CGFloat(fullWidths.count - expandedCount) * compactItemWidth
            if expandedWidth + compactWidth + spacingTotal <= availableWidth {
                return ToolbarVolumesLayoutPlan(
                    expandedCount: expandedCount,
                    showsOverflowAndFade: false,
                    showsMenuOnly: false
                )
            }
        }
        return ToolbarVolumesLayoutPlan(
            expandedCount: 0,
            showsOverflowAndFade: true,
            showsMenuOnly: availableWidth < menuOnlyThreshold
        )
    }
}

@MainActor
final class VolumesMenuAnchorRef: ObservableObject {
    weak var view: NSView?
}

struct VolumesMenuAnchorRepresentable: NSViewRepresentable {
    let anchorRef: VolumesMenuAnchorRef

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        Task { @MainActor in
            anchorRef.view = view
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in
            anchorRef.view = nsView
        }
    }
}

@MainActor
final class ClosureMenuItem: NSMenuItem {
    private let actionHandler: () -> Void

    init(
        title: String,
        systemImage: String,
        isSelected: Bool = false,
        actionHandler: @escaping () -> Void
    ) {
        self.actionHandler = actionHandler
        super.init(title: title, action: #selector(invokeAction), keyEquivalent: "")
        self.target = self
        self.state = isSelected ? .on : .off
        self.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invokeAction() {
        actionHandler()
    }
}

@MainActor
enum VolumesNSMenuPresenter {
    static func present(
        volumes: [VolumeEntry],
        onSelectVolume: @escaping (URL) -> Void,
        onUnmountVolume: @escaping (VolumeEntry) -> Void,
        onConnectNetworkDrive: (() -> Void)?,
        anchorView: NSView?
    ) {
        let menu = NSMenu()
        for volume in volumes {
            let iconName = ToolbarVolumesSection.iconName(for: volume.kind)
            menu.addItem(
                ClosureMenuItem(title: volume.displayName, systemImage: iconName) {
                    onSelectVolume(volume.url)
                }
            )
        }

        let ejectable = volumes.filter { $0.isEjectable || $0.kind == .network }
        if !ejectable.isEmpty {
            menu.addItem(.separator())
            for volume in ejectable {
                menu.addItem(
                    ClosureMenuItem(title: L10n.f("drive.unmount_item", "Отключить «%@»", volume.displayName), systemImage: "eject") {
                        onUnmountVolume(volume)
                    }
                )
            }
        }

        if let onConnectNetworkDrive {
            menu.addItem(.separator())
            menu.addItem(
                ClosureMenuItem(title: L10n.t("drive.connect_remote", "Подключить сетевой диск…"), systemImage: "externaldrive.badge.plus") {
                    onConnectNetworkDrive()
                }
            )
        }

        if let view = anchorView {
            let point = NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4)
            menu.popUp(positioning: nil, at: point, in: view)
        } else if let event = NSApp.currentEvent, let view = event.window?.contentView {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }
}
