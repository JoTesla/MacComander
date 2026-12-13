import CoreFileSystem
import CoreModels
import SwiftUI

/// Верхняя панель инструментов в стиле Pearcleaner.
public struct TopToolbarView: View {
    @ObservedObject var workspace: WorkspaceViewModel
    @Binding var interfaceScale: InterfaceScale
    let onMultiRename: () -> Void
    let onCompare: () -> Void
    let onSyncDirs: () -> Void
    let onChecksums: () -> Void
    let onRemoteConnections: () -> Void
    let onOpenSettings: () -> Void

    public init(
        workspace: WorkspaceViewModel,
        interfaceScale: Binding<InterfaceScale>,
        onMultiRename: @escaping () -> Void = {},
        onCompare: @escaping () -> Void = {},
        onSyncDirs: @escaping () -> Void = {},
        onChecksums: @escaping () -> Void = {},
        onRemoteConnections: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.workspace = workspace
        self._interfaceScale = interfaceScale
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
                    }
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                Button {
                    workspace.toggleHiddenFiles()
                } label: {
                    Image(systemName: workspace.activePane.showHiddenFiles ? "eye.fill" : "eye.slash")
                }
                .buttonStyle(.bordered)
                .help("Скрытые файлы (Cmd+.)")

                Button {
                    workspace.equalizePanels()
                } label: {
                    Image(systemName: "equal.square")
                }
                .buttonStyle(.bordered)
                .help("Уравнять панели (Cmd+E)")

                Button {
                    workspace.activePane.calculateSizesForAllDirectories()
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                }
                .buttonStyle(.bordered)
                .help("Подсчитать размеры всех папок (Alt+Shift+Enter)")

                Button { onMultiRename() } label: {
                    Image(systemName: "pencil.and.outline")
                }
                .buttonStyle(.bordered)
                .help("Групповое переименование (Cmd+M)")

                Button { onCompare() } label: {
                    Image(systemName: "rectangle.split.2x1")
                }
                .buttonStyle(.bordered)
                .help("Сравнить файлы")

                Button { onSyncDirs() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                .help("Синхронизация каталогов")

                Button { onChecksums() } label: {
                    Image(systemName: "checkmark.shield")
                }
                .buttonStyle(.bordered)
                .help("Контрольные суммы (SHA256 / MD5 / CRC32)")

                Button { onRemoteConnections() } label: {
                    Image(systemName: "network")
                }
                .buttonStyle(.bordered)
                .help("Удалённые подключения (Cmd+K)")

                Button {
                    workspace.openSearch()
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.bordered)
                .help("Расширенный поиск (Cmd+F / Alt+F7)")

                Button {
                    workspace.toggleTerminal()
                } label: {
                    Image(systemName: "terminal")
                }
                .buttonStyle(.bordered)
                .help("Терминал (Ctrl+O / F9)")

                Button { onOpenSettings() } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.bordered)
                .help("Настройки (⌘,)")
            }

            Picker("Масштаб", selection: $interfaceScale) {
                Text("Compact").tag(InterfaceScale.compact)
                Text("Standard").tag(InterfaceScale.standard)
                Text("Large").tag(InterfaceScale.large)
                Text("Extra Large").tag(InterfaceScale.extraLarge)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 268)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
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
