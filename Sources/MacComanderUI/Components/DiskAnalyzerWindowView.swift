import CoreModels
import SwiftUI

/// Отдельное полупрозрачное окно анализатора дискового пространства (список + Sunburst).
public struct DiskAnalyzerWindowView: View {
    @ObservedObject var viewModel: DiskAnalyzerViewModel
    @ObservedObject var workspace: WorkspaceViewModel
    @ObservedObject var settings: AppSettingsStore

    public init(viewModel: DiskAnalyzerViewModel, workspace: WorkspaceViewModel, settings: AppSettingsStore) {
        self.viewModel = viewModel
        self.workspace = workspace
        self.settings = settings
    }

    public var body: some View {
        let _ = settings.localizationRevision
        let windowTitle = L10n.t("analyzer.window_title", "Анализатор диска — MacComander")
        let theme = settings.activeTheme
        return ZStack {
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
                pathBarStyle: settings.analyzerPathBarStyle
            )
        }
        .frame(minWidth: 820, minHeight: 540)
        .applyMacComanderTheme(theme, applyWindowBackground: false)
        .navigationTitle(windowTitle)
        .syncWindowTitle(windowTitle)
        .onDisappear { viewModel.cancelScan() }
    }
}
