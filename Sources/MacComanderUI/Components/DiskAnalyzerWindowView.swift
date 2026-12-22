import CoreModels
import SwiftUI

/// Отдельное полупрозрачное окно анализатора дискового пространства (список + Sunburst).
public struct DiskAnalyzerWindowView: View {
    @Environment(\.dismissWindow) private var dismissWindow
    @ObservedObject var viewModel: DiskAnalyzerViewModel
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var settings: AppSettingsStore
    let bottomPanel: BottomPanelCoordinator?

    public init(
        viewModel: DiskAnalyzerViewModel,
        workspace: WorkspaceViewModel,
        settings: AppSettingsStore,
        bottomPanel: BottomPanelCoordinator? = nil
    ) {
        self.viewModel = viewModel
        self.workspace = workspace
        self.settings = settings
        self.bottomPanel = bottomPanel
    }

    public var body: some View {
        let _ = settings.localizationRevision
        let windowTitle = L10n.t("analyzer.window_title", "Анализатор диска — MacComander")
        let theme = settings.activeTheme
        return Group {
            if settings.diskAnalyzerDisplayMode == .separateWindow {
                ZStack {
                    if theme.isAdaptiveSystemDefault {
                        VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                            .ignoresSafeArea()
                    } else {
                        theme.windowBackground.swiftUIColor.ignoresSafeArea()
                    }
                    DiskAnalyzerContentView(
                        viewModel: viewModel,
                        workspace: workspace,
                        isEmbedded: false,
                        pathBarStyle: settings.analyzerPathBarStyle,
                        isHostActive: true
                    )
                }
                .frame(minWidth: 820, minHeight: 540)
                .applyMacComanderTheme(theme, applyWindowBackground: false)
                .navigationTitle(windowTitle)
                .syncWindowTitle(windowTitle)
                .onAppear {
                    viewModel.isSeparateWindowPresented = true
                }
                .onDisappear {
                    viewModel.isSeparateWindowPresented = false
                    if bottomPanel?.isDiskAnalyzerOpen != true {
                        viewModel.cancelScan()
                    }
                }
            } else {
                Color.clear
                    .frame(width: 1, height: 1)
                    .onAppear {
                        viewModel.isSeparateWindowPresented = false
                        dismissWindow(id: DiskAnalyzerViewModel.windowID)
                    }
            }
        }
        .onChange(of: settings.diskAnalyzerDisplayMode) { _, newMode in
            if newMode != .separateWindow {
                viewModel.isSeparateWindowPresented = false
                dismissWindow(id: DiskAnalyzerViewModel.windowID)
            }
        }
    }
}
