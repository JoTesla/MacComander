import CoreModels
import SwiftUI
import UniformTypeIdentifiers

/// Панель вкладок с поддержкой `Locked Tabs` и перетаскивания.
public struct TabBarView: View {
    @ObservedObject var pane: FilePaneViewModel
    let scale: InterfaceScale
    let showCloseButtons: Bool
    let showPathInTabTitle: Bool
    let remoteProfileNames: [UUID: String]
    let closeOnMiddleClick: Bool
    let defaultNewTabViewMode: PaneViewMode
    let onActivatePanel: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    @StateObject private var tabFramesStore = TabFramesStore()
    private let tabBarSpaceName = "MacComanderTabBarSpace"

    public init(
        pane: FilePaneViewModel, scale: InterfaceScale,
        showCloseButtons: Bool = true, showPathInTabTitle: Bool = false,
        remoteProfileNames: [UUID: String] = [:], closeOnMiddleClick: Bool = true,
        defaultNewTabViewMode: PaneViewMode = .table, onActivatePanel: @escaping () -> Void
    ) {
        self.pane = pane; self.scale = scale; self.showCloseButtons = showCloseButtons
        self.showPathInTabTitle = showPathInTabTitle; self.remoteProfileNames = remoteProfileNames
        self.closeOnMiddleClick = closeOnMiddleClick; self.defaultNewTabViewMode = defaultNewTabViewMode
        self.onActivatePanel = onActivatePanel
    }

    public var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, tab in
                        tabChip(tab: tab, index: index)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .coordinateSpace(name: tabBarSpaceName)
            .onPreferenceChange(TabChipFramesPreferenceKey.self) { tabFramesStore.frames = $0 }
            .background(
                MiddleClickTabBarMonitor(isEnabled: closeOnMiddleClick, framesStore: tabFramesStore) { tabID in
                    guard pane.tabs.count > 1, let target = pane.tabs.first(where: { $0.id == tabID }), !target.isLocked else { return }
                    pane.closeTab(id: tabID)
                }
            )
            Button {
                onActivatePanel()
                pane.addTab(viewMode: defaultNewTabViewMode)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: max(10, scale.fontSize - 1), weight: .semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
            .buttonStyle(.borderless)
            .frame(width: 24, height: 24)
            .fastTooltip(L10n.t("pane.tab.new", "Новая вкладка"))
        }
        .padding(.horizontal, 8)
        .frame(height: scale.tabHeight)
        .background(MacComanderTheme.surfaceOverlay(for: colorScheme, theme: appTheme))
    }

    private func tabChip(tab: PaneTabState, index: Int) -> some View {
        let isActive = index == pane.activeTabIndex
        let accent = appTheme.isAdaptiveSystemDefault ? Color.accentColor : appTheme.accentColor.swiftUIColor
        let border = appTheme.isAdaptiveSystemDefault ? Color.secondary.opacity(0.2) : appTheme.borderColor.swiftUIColor
        let canClose = pane.tabs.count > 1 && !tab.isLocked
        return HStack(spacing: 4) {
            if tab.isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: max(9, scale.fontSize - 3)))
                    .foregroundStyle(Color.orange)
            }
            if case .remote = tab.currentLocation {
                Image(systemName: "network")
                    .font(.system(size: max(9, scale.fontSize - 3)))
                    .foregroundStyle(appTheme.resolvedAccentColor)
            }
            Text(TabAndTerminalTitleFormatter.tabLabel(for: tab, showPath: showPathInTabTitle, remoteProfileNames: remoteProfileNames))
                .font(.system(size: max(11, scale.fontSize - 1), weight: isActive ? .semibold : .regular))
                .foregroundStyle(appTheme.isAdaptiveSystemDefault ? Color.primary : appTheme.primaryText.swiftUIColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: showPathInTabTitle ? 220 : 150, alignment: .leading)
            if showCloseButtons && canClose {
                Button { pane.closeTab(id: tab.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(appTheme.resolvedSecondaryText)
                }
                .buttonStyle(.borderless)
                .fastTooltip(L10n.t("pane.tab.close", "Закрыть вкладку"))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isActive ? accent.opacity(0.20) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(isActive ? accent.opacity(0.45) : border, lineWidth: 0.8))
        .background(TabChipFrameReporter(tabID: tab.id, spaceName: tabBarSpaceName))
        .contentShape(Rectangle())
        .onTapGesture {
            onActivatePanel()
            pane.selectTab(at: index)
        }
        .onDrag {
            NSItemProvider(object: "\(index)" as NSString)
        }
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { data, _ in
                let rawString: String?
                if let str = data as? String {
                    rawString = str
                } else if let rawData = data as? Data {
                    rawString = String(data: rawData, encoding: .utf8)
                } else {
                    rawString = nil
                }
                guard let text = rawString, let sourceIndex = Int(text) else { return }
                Task { @MainActor in
                    pane.moveTab(from: sourceIndex, to: index)
                }
            }
            return true
        }
        .contextMenu {
            Button(tab.isLocked ? L10n.t("pane.tab.unlock", "Открепить вкладку") : L10n.t("pane.tab.lock", "Закрепить вкладку (Lock)")) {
                pane.toggleLock(at: index)
            }
            Button(L10n.t("pane.tab.duplicate", "Дублировать вкладку")) {
                pane.duplicateTab(at: index)
            }
            if pane.tabs.count > 1 { Button(L10n.t("pane.tab.close", "Закрыть вкладку")) { pane.closeTab(id: tab.id) } }
        }
        .help(TabAndTerminalTitleFormatter.tabTooltip(for: tab, remoteProfileNames: remoteProfileNames))
    }
}

/// Строка навигации с кликабельными хлебными крошками, вводом пути (`Cmd+L`) и историей.
public struct BreadcrumbsBarView: View {
    @ObservedObject var pane: FilePaneViewModel
    let scale: InterfaceScale
    @StateObject private var editState = BreadcrumbEditState()
    @Environment(\.appTheme) private var appTheme

    public var body: some View {
        HStack(spacing: 6) {
            Button {
                if case .remote(let profileID, _) = pane.currentLocation {
                    pane.openVFSLocation(.remote(profileID: profileID, path: "/"))
                } else {
                    pane.navigate(to: URL(fileURLWithPath: "/"))
                }
            } label: {
                Text("/")
                    .font(.system(size: max(11, scale.fontSize - 1), weight: .semibold))
            }
            .buttonStyle(.borderless)
            .fastTooltip(L10n.t("pane.root_tooltip", "Корневой каталог (/)"))

            Button {
                pane.goUp()
            } label: {
                Text("..")
                    .font(.system(size: max(11, scale.fontSize - 1), weight: .semibold))
            }
            .buttonStyle(.borderless)
            .fastTooltip(L10n.t("pane.up_tooltip", "На уровень выше (..)"))

            if editState.isEditing {
                TextField(L10n.t("pane.path_placeholder", "Путь..."), text: $editState.draftPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: max(11, scale.fontSize - 1)))
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .onSubmit {
                        let expanded = (editState.draftPath as NSString).expandingTildeInPath
                        pane.navigate(to: URL(fileURLWithPath: expanded))
                        editState.isEditing = false
                    }
                    .onExitCommand {
                        editState.isEditing = false
                    }
            } else if case .remote(let profileID, let remotePath) = pane.currentLocation {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        Button {
                            pane.openVFSLocation(.remote(profileID: profileID, path: "/"))
                        } label: {
                            Label(L10n.t("pane.server_label", "Сервер"), systemImage: "network")
                                .font(.system(size: max(11, scale.fontSize - 1), weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                        ForEach(remoteSegments(for: remotePath), id: \.path) { seg in
                            Text("›").foregroundStyle(appTheme.resolvedSecondaryText)
                            Button(seg.name) {
                                pane.openVFSLocation(.remote(profileID: profileID, path: seg.path))
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: max(11, scale.fontSize - 1)))
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(pathSegments, id: \.url) { segment in
                            Button(segment.name) {
                                pane.navigate(to: segment.url)
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: max(11, scale.fontSize - 1)))
                            Text("›")
                                .foregroundStyle(appTheme.resolvedSecondaryText)
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    editState.draftPath = pane.currentURL.path
                    editState.isEditing = true
                }
            }

            if case .remote = pane.currentLocation {
                Button {
                    pane.openVFSLocation(.local(pane.currentURL))
                } label: {
                    Image(systemName: "eject.fill")
                        .foregroundStyle(Color.orange)
                }
                .buttonStyle(.borderless)
                .fastTooltip(L10n.t("pane.disconnect_tooltip", "Отключиться от сервера"))
            }

            Menu {
                ForEach(Array(pane.activeTab.history.reversed().enumerated()), id: \.offset) { _, url in
                    Button(url.path) {
                        pane.navigate(to: url)
                    }
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 22)
            .fastTooltip(L10n.t("pane.history_tooltip", "История переходов (Alt+Down)"))

            Button {
                editState.draftPath = pane.currentURL.path
                editState.isEditing.toggle()
            } label: {
                Image(systemName: "pencil")
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
            .buttonStyle(.borderless)
            .fastTooltip(L10n.t("pane.edit_path_tooltip", "Редактировать путь (Cmd+L)"))
        }
        .foregroundStyle(appTheme.resolvedPrimaryText)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private func remoteSegments(for remotePath: String) -> [(name: String, path: String)] {
        let parts = remotePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var current = ""
        return parts.map { part in
            current += "/\(part)"
            return (name: part, path: current)
        }
    }

    private var pathSegments: [(name: String, url: URL)] {
        let components = pane.currentURL.standardizedFileURL.pathComponents.filter { $0 != "/" }
        var current = URL(fileURLWithPath: "/")
        return components.map { name in
            current = current.appendingPathComponent(name)
            return (name: name, url: current)
        }
    }
}

@MainActor
private final class BreadcrumbEditState: ObservableObject {
    @Published var isEditing = false
    @Published var draftPath = ""
}
