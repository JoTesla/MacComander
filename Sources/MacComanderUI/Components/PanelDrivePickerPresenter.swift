import AppKit
import CoreFileSystem
import CoreModels
import SwiftUI

/// Хранит ссылки на корневые `NSView` левой и правой файловых панелей для позиционирования меню дисков.
@MainActor
public final class PanelDriveMenuAnchors: ObservableObject {
    public weak var leftAnchor: NSView?
    public weak var rightAnchor: NSView?

    public init() {}

    public func anchor(for side: PanelSide) -> NSView? {
        side == .left ? leftAnchor : rightAnchor
    }

    public func setAnchor(_ view: NSView?, for side: PanelSide) {
        switch side {
        case .left: leftAnchor = view
        case .right: rightAnchor = view
        }
    }
}

/// Прозрачный AppKit-якорь внутри панели, не перехватывающий события мыши.
public struct PanelDriveAnchorView: NSViewRepresentable {
    public let side: PanelSide
    public let anchors: PanelDriveMenuAnchors

    public init(side: PanelSide, anchors: PanelDriveMenuAnchors) {
        self.side = side
        self.anchors = anchors
    }

    public func makeNSView(context: Context) -> AnchorNSView {
        let view = AnchorNSView()
        anchors.setAnchor(view, for: side)
        return view
    }

    public func updateNSView(_ nsView: AnchorNSView, context: Context) {
        anchors.setAnchor(nsView, for: side)
    }

    @MainActor
    public final class AnchorNSView: NSView {
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Строит и отображает клавиатурно-управляемое меню выбора дисков для целевой панели (`Ctrl+F1`/`Ctrl+F2`).
@MainActor
public enum PanelDrivePickerPresenter {
    /// Возвращает `id` наиболее точного тома для указанного локального пути.
    public static func matchingVolumeID(for currentURL: URL, in volumes: [VolumeEntry]) -> URL? {
        let currentPath = currentURL.standardizedFileURL.path
        var bestMatch: (id: URL, length: Int)?

        for volume in volumes {
            let volPath = volume.url.standardizedFileURL.path
            let matches: Bool
            if currentPath == volPath {
                matches = true
            } else if volPath == "/" {
                matches = currentPath.hasPrefix("/")
            } else {
                matches = currentPath.hasPrefix(volPath + "/")
            }
            if matches, (bestMatch == nil || volPath.count > bestMatch!.length) {
                bestMatch = (volume.id, volPath.count)
            }
        }
        return bestMatch?.id
    }

    /// Форматирует заголовок пункта меню тома со свободным и общим объёмом диска.
    public static func formatVolumeTitle(_ volume: VolumeEntry) -> String {
        guard volume.totalBytes > 0 else { return volume.displayName }
        let freeStr = L10n.formatBytes(max(0, volume.availableBytes))
        let totalStr = L10n.formatBytes(volume.totalBytes)
        return "\(volume.displayName)   (\(freeStr) / \(totalStr))"
    }

    /// Собирает `NSMenu` списка дисков, пункта подключения сетевого диска и подменю отключения томов.
    public static func buildMenu(
        for side: PanelSide,
        volumes: [VolumeEntry],
        currentURL: URL,
        onSelect: @escaping (URL) -> Void,
        onUnmount: @escaping (VolumeEntry) -> Void,
        onConnectRemote: @escaping () -> Void
    ) -> (menu: NSMenu, activeItem: NSMenuItem?) {
        let menu = NSMenu(title: side == .left ? L10n.t("drive.left_menu", "Диски левой панели") : L10n.t("drive.right_menu", "Диски правой панели"))
        let activeID = matchingVolumeID(for: currentURL, in: volumes)
        var activeItem: NSMenuItem?

        for volume in volumes {
            let isSelected = (volume.id == activeID)
            let item = ClosureMenuItem(
                title: formatVolumeTitle(volume),
                systemImage: ToolbarVolumesSection.iconName(for: volume.kind),
                isSelected: isSelected
            ) {
                onSelect(volume.url)
            }
            menu.addItem(item)
            if isSelected { activeItem = item }
        }

        menu.addItem(.separator())
        menu.addItem(
            ClosureMenuItem(title: L10n.t("drive.connect_remote", "Подключить сетевой диск…"), systemImage: "network") {
                onConnectRemote()
            }
        )

        let ejectable = volumes.filter { $0.isEjectable || $0.kind == .network }
        if !ejectable.isEmpty {
            menu.addItem(.separator())
            let unmountTitle = L10n.t("drive.unmount_title", "Отключить том")
            let unmountRoot = NSMenuItem(title: unmountTitle, action: nil, keyEquivalent: "")
            unmountRoot.image = NSImage(systemSymbolName: "eject", accessibilityDescription: unmountTitle)
            let submenu = NSMenu(title: unmountTitle)
            for volume in ejectable {
                submenu.addItem(
                    ClosureMenuItem(title: L10n.f("drive.unmount_item", "Отключить «%@»", volume.displayName), systemImage: "eject") {
                        onUnmount(volume)
                    }
                )
            }
            unmountRoot.submenu = submenu
            menu.addItem(unmountRoot)
        }

        return (menu, activeItem)
    }

    /// Открывает меню выбора диска над указанной панелью рабочего пространства.
    public static func present(
        for side: PanelSide,
        workspace: WorkspaceViewModel,
        tools: ToolsCoordinator,
        anchors: PanelDriveMenuAnchors
    ) {
        let targetPane = side == .left ? workspace.leftPane : workspace.rightPane
        guard let anchorView = anchors.anchor(for: side) ?? NSApp.keyWindow?.contentView else { return }

        let volumes = workspace.volumes
        let built = buildMenu(
            for: side,
            volumes: volumes,
            currentURL: targetPane.currentURL,
            onSelect: { url in workspace.openDrive(url, in: side) },
            onUnmount: { vol in workspace.unmountVolume(vol) },
            onConnectRemote: { tools.openRemoteConnections() }
        )

        let yPos = anchorView.isFlipped ? 34 : max(0, anchorView.bounds.height - 34)
        built.menu.popUp(positioning: built.activeItem, at: NSPoint(x: 8, y: yPos), in: anchorView)
    }
}
