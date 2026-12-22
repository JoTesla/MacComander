import CoreModels
import SwiftUI

/// Реактивный слот в корневом VStack, показывающий нижнюю панель при `bottomPanel.isVisible`.
public struct BottomPanelDockSlot: View {
    @ObservedObject var bottomPanel: BottomPanelCoordinator
    @ObservedObject var tools: ToolsCoordinator
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var settings: AppSettingsStore
    let scale: InterfaceScale

    public init(
        bottomPanel: BottomPanelCoordinator,
        tools: ToolsCoordinator,
        workspace: WorkspaceViewModel,
        settings: AppSettingsStore,
        scale: InterfaceScale
    ) {
        self.bottomPanel = bottomPanel
        self.tools = tools
        self.workspace = workspace
        self.settings = settings
        self.scale = scale
    }

    public var body: some View {
        if bottomPanel.isVisible && bottomPanel.hasAnyTab {
            BottomPanelHostView(
                bottomPanel: bottomPanel,
                tools: tools,
                workspace: workspace,
                settings: settings,
                scale: scale
            )
        }
    }
}

/// Многовкладочная нижняя панель: несколько живых PTY-терминалов + 1 вкладка анализатора диска.
public struct BottomPanelHostView: View {
    @ObservedObject var bottomPanel: BottomPanelCoordinator
    @ObservedObject var tools: ToolsCoordinator
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var settings: AppSettingsStore
    let scale: InterfaceScale
    @StateObject private var heightController = TerminalHeightController(maxWindowHeightFraction: 0.62)
    @Environment(\.appTheme) private var appTheme
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    public init(
        bottomPanel: BottomPanelCoordinator,
        tools: ToolsCoordinator,
        workspace: WorkspaceViewModel,
        settings: AppSettingsStore,
        scale: InterfaceScale
    ) {
        self.bottomPanel = bottomPanel
        self.tools = tools
        self.workspace = workspace
        self.settings = settings
        self.scale = scale
    }

    private var headerFontSize: CGFloat { max(10, scale.captionFontSize) }

    public var body: some View {
        VStack(spacing: 0) {
            TerminalResizeHandle(
                controller: heightController,
                pillColor: appTheme.isAdaptiveSystemDefault ? .tertiaryLabelColor : appTheme.secondaryText.nsColor
            )
            .frame(height: 10)

            tabStrip
            Divider()

            activeContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: heightController.height)
        .surfaceCard(isActive: true)
    }

    private var tabStrip: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(bottomPanel.terminalTabs) { tab in
                        terminalTabChip(tab)
                    }
                    if bottomPanel.isDiskAnalyzerOpen {
                        analyzerTabChip
                    }
                }
            }

            addTerminalButton

            if !bottomPanel.isDiskAnalyzerOpen {
                addAnalyzerButton
            }

            Spacer(minLength: 4)

            if bottomPanel.isTerminalTabActive {
                Text(TabAndTerminalTitleFormatter.terminalHeaderSubtitle(
                    for: workspace.terminalSyncURL,
                    isRemotePanelActive: workspace.activePane.isRemoteLocation
                ))
                .font(.system(size: max(9, headerFontSize - 1), design: .monospaced))
                .foregroundStyle(appTheme.resolvedSecondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 260, alignment: .trailing)
            }

            Button {
                bottomPanel.hide()
                workspace.showTerminal = false
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: headerFontSize, weight: .semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("bottom_panel.hide_tooltip", "Свернуть нижнюю панель"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, max(4, CGFloat(scale.padding) * 0.5))
    }

    private func terminalTabChip(_ tab: BottomTerminalTab) -> some View {
        let isActive = bottomPanel.activeTab == .terminal(tab.id)
        let title = L10n.f("bottom_panel.terminal_tab", "Терминал %d", tab.number)
        return tabChip(
            title: title,
            systemImage: "terminal",
            isActive: isActive,
            onSelect: { bottomPanel.selectTab(.terminal(tab.id)) },
            onClose: {
                bottomPanel.closeTerminalTab(id: tab.id)
                workspace.showTerminal = bottomPanel.isVisible
            }
        )
    }

    private var analyzerTabChip: some View {
        let isActive = bottomPanel.activeTab == .diskAnalyzer
        return tabChip(
            title: L10n.t("bottom_panel.analyzer_tab", "Анализатор диска"),
            systemImage: "chart.pie",
            isActive: isActive,
            onSelect: { bottomPanel.selectTab(.diskAnalyzer) },
            onClose: {
                bottomPanel.closeDiskAnalyzerTab()
                workspace.showTerminal = bottomPanel.isVisible
            }
        )
    }

    private func tabChip(
        title: String,
        systemImage: String,
        isActive: Bool,
        onSelect: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) -> some View {
        let accent = appTheme.resolvedAccentColor
        let bg = isActive
            ? accent.opacity(0.22)
            : (appTheme.isAdaptiveSystemDefault ? Color.primary.opacity(0.06) : appTheme.elevatedBackground.swiftUIColor.opacity(0.6))
        let border = isActive
            ? accent.opacity(0.65)
            : (appTheme.isAdaptiveSystemDefault ? Color.primary.opacity(0.12) : appTheme.borderColor.swiftUIColor)

        return HStack(spacing: 5) {
            Button(action: onSelect) {
                HStack(spacing: 4) {
                    Image(systemName: systemImage)
                        .font(.system(size: max(10, headerFontSize - 1)))
                    Text(title)
                        .font(.system(size: headerFontSize, weight: isActive ? .semibold : .regular))
                        .lineLimit(1)
                }
                .foregroundStyle(isActive ? appTheme.resolvedPrimaryText : appTheme.resolvedSecondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: max(8, headerFontSize - 3), weight: .semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("bottom_panel.close_tab_tooltip", "Закрыть вкладку"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(border, lineWidth: 0.75))
    }

    private var addTerminalButton: some View {
        Button {
            _ = bottomPanel.openNewTerminalTab(syncURL: workspace.activePane.currentURL)
            workspace.showTerminal = bottomPanel.isVisible
        } label: {
            Image(systemName: "plus")
                .font(.system(size: headerFontSize, weight: .medium))
                .foregroundStyle(appTheme.resolvedSecondaryText)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help(L10n.t("bottom_panel.new_terminal_tooltip", "Новый терминал (⌘⌥T)"))
    }

    private var addAnalyzerButton: some View {
        Button {
            if settings.diskAnalyzerDisplayMode == .separateWindow {
                bottomPanel.closeDiskAnalyzerTab()
                workspace.showTerminal = bottomPanel.isVisible
                tools.openDiskAnalyzer(rootURL: workspace.activePane.currentURL)
                openWindow(id: DiskAnalyzerViewModel.windowID)
            } else {
                tools.diskAnalyzer.isSeparateWindowPresented = false
                dismissWindow(id: DiskAnalyzerViewModel.windowID)
                bottomPanel.openDiskAnalyzerTab(
                    syncURL: workspace.activePane.currentURL,
                    hasLoadedContent: tools.diskAnalyzer.currentNode != nil || tools.diskAnalyzer.isScanning
                ) { url in
                    tools.openDiskAnalyzer(rootURL: url)
                }
                workspace.showTerminal = bottomPanel.isVisible
                tools.diskAnalyzer.ensureLoadedIfIdle()
            }
        } label: {
            Image(systemName: "chart.pie")
                .font(.system(size: headerFontSize, weight: .medium))
                .foregroundStyle(appTheme.resolvedSecondaryText)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help(L10n.t("bottom_panel.add_analyzer_tooltip", "Открыть анализатор диска во вкладке"))
    }

    @ViewBuilder
    private var activeContent: some View {
        switch bottomPanel.activeTab {
        case .terminal(let id):
            if let tab = bottomPanel.terminalTabs.first(where: { $0.id == id }) {
                EmbeddedTerminalView(
                    session: tab.session,
                    syncURL: workspace.terminalSyncURL,
                    scale: scale,
                    isRemotePanelActive: workspace.activePane.isRemoteLocation,
                    showOuterChrome: false,
                    onClose: {
                        bottomPanel.closeTerminalTab(id: id)
                        workspace.showTerminal = bottomPanel.isVisible
                    }
                )
                .id(id)
            }
        case .diskAnalyzer:
            DiskAnalyzerContentView(
                viewModel: tools.diskAnalyzer,
                workspace: workspace,
                isEmbedded: true,
                pathBarStyle: settings.analyzerPathBarStyle,
                isHostActive: DiskAnalyzerViewModel.isHostActive(
                    isEmbedded: true,
                    displayMode: settings.diskAnalyzerDisplayMode,
                    isBottomPanelVisible: bottomPanel.isVisible,
                    isAnalyzerTabSelected: bottomPanel.isDiskAnalyzerTabActive
                )
            )
        case nil:
            EmptyView()
        }
    }
}
