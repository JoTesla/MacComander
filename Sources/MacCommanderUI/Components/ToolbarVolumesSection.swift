import CoreFileSystem
import CoreModels
import SwiftUI

/// Адаптивная секция дисков и мест: при нехватке ширины сворачивается в выпадающее меню с домиком.
public struct ToolbarVolumesSection: View {
    let volumes: [VolumeEntry]
    let interfaceScale: InterfaceScale
    let showLabel: Bool
    let onSelectVolume: (URL) -> Void
    let onUnmountVolume: (VolumeEntry) -> Void
    let onConnectNetworkDrive: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @StateObject private var hoverState = VolumesMenuHoverState()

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
            ViewThatFits(in: .horizontal) {
                fullVolumesRow
                compactVolumesMenu
            }
        }
    }

    private var fullVolumesRow: some View {
        HStack(spacing: 6) {
            ForEach(volumes) { volume in
                HStack(spacing: 2) {
                    Button {
                        onSelectVolume(volume.url)
                    } label: {
                        Label(volume.name, systemImage: Self.iconName(for: volume.kind))
                            .font(.system(size: max(11, interfaceScale.fontSize - 1)))
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .fastTooltip("Открыть «\(volume.name)»")

                    if volume.kind == .network {
                        Button {
                            onUnmountVolume(volume)
                        } label: {
                            Image(systemName: "eject.fill")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.borderless)
                        .fastTooltip("Отключить сетевой диск «\(volume.name)»")
                    }
                }
                .contextMenu {
                    if volume.isEjectable {
                        Button("Отключить «\(volume.name)»") {
                            onUnmountVolume(volume)
                        }
                    }
                }
            }

            if let onConnectNetworkDrive {
                Button {
                    onConnectNetworkDrive()
                } label: {
                    Label("Диск", systemImage: "externaldrive.badge.plus")
                        .font(.system(size: max(11, interfaceScale.fontSize - 1)))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .fastTooltip("Подключить сетевой диск SMB / FTP / SFTP (⌘K)")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var compactVolumesMenu: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let ejectableVolumes = volumes.filter(\.isEjectable)
        return Menu {
            ForEach(volumes) { volume in
                Button {
                    onSelectVolume(volume.url)
                } label: {
                    Label(volume.name, systemImage: Self.iconName(for: volume.kind))
                }
            }

            if !ejectableVolumes.isEmpty {
                Divider()
                Menu("Отключить диск") {
                    ForEach(ejectableVolumes) { volume in
                        Button("Отключить «\(volume.name)»") {
                            onUnmountVolume(volume)
                        }
                    }
                }
            }

            if let onConnectNetworkDrive {
                Divider()
                Button {
                    onConnectNetworkDrive()
                } label: {
                    Label("Подключить сетевой диск…", systemImage: "externaldrive.badge.plus")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "house")
                    .font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .frame(height: showLabel ? 30 : 28)
            .background(shape.fill(menuBackground))
            .overlay(
                shape.strokeBorder(
                    PearcleanerTheme.cardStroke(isActive: false, colorScheme: colorScheme, theme: appTheme),
                    lineWidth: 0.8
                )
            )
            .shadow(
                color: appTheme.isAdaptiveSystemDefault && colorScheme == .light
                    ? Color.black.opacity(0.06)
                    : .clear,
                radius: 1,
                x: 0,
                y: 0.5
            )
            .contentShape(shape)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .onHover { hoverState.isHovered = $0 }
        .fastTooltip("Места и диски")
    }

    private var menuBackground: Color {
        if !appTheme.isAdaptiveSystemDefault {
            return appTheme.elevatedBackground.swiftUIColor
        }
        if colorScheme == .dark {
            return Color.white.opacity(hoverState.isHovered ? 0.14 : 0.08)
        }
        return Color.white.opacity(hoverState.isHovered ? 1.0 : 0.92)
    }
}

@MainActor
private final class VolumesMenuHoverState: ObservableObject {
    @Published var isHovered = false
}
