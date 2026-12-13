import CoreFileSystem
import CoreModels
import SwiftUI

/// Верхняя панель инструментов в стиле Pearcleaner.
public struct TopToolbarView: View {
    @ObservedObject var workspace: WorkspaceViewModel
    @Binding var interfaceScale: InterfaceScale
    let showToolbarButtonLabels: Bool
    let onMultiRename: () -> Void
    let onCompare: () -> Void
    let onSyncDirs: () -> Void
    let onChecksums: () -> Void
    let onRemoteConnections: () -> Void
    let onOpenSettings: () -> Void

    public init(
        workspace: WorkspaceViewModel,
        interfaceScale: Binding<InterfaceScale>,
        showToolbarButtonLabels: Bool = true,
        onMultiRename: @escaping () -> Void = {},
        onCompare: @escaping () -> Void = {},
        onSyncDirs: @escaping () -> Void = {},
        onChecksums: @escaping () -> Void = {},
        onRemoteConnections: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.workspace = workspace
        self._interfaceScale = interfaceScale
        self.showToolbarButtonLabels = showToolbarButtonLabels
        self.onMultiRename = onMultiRename
        self.onCompare = onCompare
        self.onSyncDirs = onSyncDirs
        self.onChecksums = onChecksums
        self.onRemoteConnections = onRemoteConnections
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(workspace.volumes) { volume in
                        Button {
                            workspace.navigateActivePane(to: volume.url)
                        } label: {
                            Label(volume.name, systemImage: iconName(for: volume.kind))
                                .font(.system(size: max(11, interfaceScale.fontSize - 1)))
                        }
                        .buttonStyle(.bordered)
                        .fastTooltip("Открыть «\(volume.name)»")
                    }
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 2) {
                ToolbarActionButton(
                    title: "Скрытые",
                    systemImage: workspace.activePane.showHiddenFiles ? "eye.fill" : "eye.slash",
                    tooltip: "Скрытые файлы (Cmd+.)",
                    showLabel: showToolbarButtonLabels,
                    isActive: workspace.activePane.showHiddenFiles
                ) { workspace.toggleHiddenFiles() }

                ToolbarActionButton(
                    title: "Уравнять",
                    systemImage: "equal.square",
                    tooltip: "Уравнять панели (Cmd+E)",
                    showLabel: showToolbarButtonLabels
                ) { workspace.equalizePanels() }

                ToolbarActionButton(
                    title: "Размеры",
                    systemImage: "chart.bar.xaxis",
                    tooltip: "Подсчитать размеры всех папок (Alt+Shift+Enter)",
                    showLabel: showToolbarButtonLabels
                ) { workspace.activePane.calculateSizesForAllDirectories() }

                ToolbarActionButton(
                    title: "Имена",
                    systemImage: "pencil.and.outline",
                    tooltip: "Групповое переименование (Cmd+M)",
                    showLabel: showToolbarButtonLabels,
                    action: onMultiRename
                )

                ToolbarActionButton(
                    title: "Сравнить",
                    systemImage: "rectangle.split.2x1",
                    tooltip: "Сравнить файлы",
                    showLabel: showToolbarButtonLabels,
                    action: onCompare
                )

                ToolbarActionButton(
                    title: "Синхр.",
                    systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard",
                    tooltip: "Синхронизация каталогов",
                    showLabel: showToolbarButtonLabels,
                    action: onSyncDirs
                )

                ToolbarActionButton(
                    title: "Хэши",
                    systemImage: "checkmark.shield",
                    tooltip: "Контрольные суммы (SHA256 / MD5 / CRC32)",
                    showLabel: showToolbarButtonLabels,
                    action: onChecksums
                )

                ToolbarActionButton(
                    title: "Сеть",
                    systemImage: "network",
                    tooltip: "Удалённые подключения (Cmd+K)",
                    showLabel: showToolbarButtonLabels,
                    action: onRemoteConnections
                )

                ToolbarActionButton(
                    title: "Поиск",
                    systemImage: "magnifyingglass",
                    tooltip: "Расширенный поиск (Cmd+F / Alt+F7)",
                    showLabel: showToolbarButtonLabels,
                    isActive: workspace.isSearchPresented
                ) { workspace.openSearch() }

                ToolbarActionButton(
                    title: "Терминал",
                    systemImage: "terminal",
                    tooltip: "Терминал (Ctrl+O / F9)",
                    showLabel: showToolbarButtonLabels,
                    isActive: workspace.showTerminal
                ) { workspace.toggleTerminal() }

                ToolbarActionButton(
                    title: "Настройки",
                    systemImage: "gearshape",
                    tooltip: "Настройки (⌘,)",
                    showLabel: showToolbarButtonLabels,
                    action: onOpenSettings
                )
            }

            Picker("Масштаб", selection: $interfaceScale) {
                Text("Compact").tag(InterfaceScale.compact)
                Text("Standard").tag(InterfaceScale.standard)
                Text("Large").tag(InterfaceScale.large)
                Text("Extra Large").tag(InterfaceScale.extraLarge)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 244)
            .fastTooltip("Масштаб списка (Cmd + / Cmd - / Cmd 0)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, showToolbarButtonLabels ? 6 : 8)
        .pearCard(isActive: false)
    }

    private func iconName(for kind: VolumeKind) -> String {
        switch kind {
        case .root: return "internaldrive"
        case .home: return "house"
        case .external: return "externaldrive"
        case .icloud: return "icloud"
        case .volume: return "opticaldiscdrive"
        }
    }
}

/// Строка состояния панели со счётчиком выделения и свободным местом на диске.
public struct PaneStatusBarView: View {
    @ObservedObject var pane: FilePaneViewModel
    let scale: InterfaceScale

    public var body: some View {
        HStack {
            let selectedSize = ByteCountFormatter.string(fromByteCount: pane.selectedBytes, countStyle: .file)
            Text("Выбрано \(pane.selectedCount) из \(pane.totalFileCount) файлов (\(selectedSize))")
                .lineLimit(1)
            Spacer()
            if !pane.statusMessage.isEmpty {
                Text(pane.statusMessage)
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
                Spacer()
            }
            let free = ByteCountFormatter.string(fromByteCount: pane.diskSpace.availableBytes, countStyle: .file)
            let total = ByteCountFormatter.string(fromByteCount: pane.diskSpace.totalBytes, countStyle: .file)
            Text("Свободно: \(free) из \(total)")
                .lineLimit(1)
        }
        .font(.system(size: max(10, scale.fontSize - 2)).monospacedDigit())
        .foregroundStyle(Color.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
