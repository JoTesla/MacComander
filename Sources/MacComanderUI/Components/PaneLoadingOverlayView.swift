import CoreModels
import SwiftUI

@MainActor
private final class PaneLoadingOverlayState: ObservableObject {
    @Published var showOverlay = false
    @Published var isSlow = false
}

/// Неблокирующий оверлей загрузки панели с возможностью отмены и возврата в домашнюю папку.
struct PaneLoadingOverlayView: View {
    @ObservedObject var pane: FilePaneViewModel
    @StateObject private var state = PaneLoadingOverlayState()

    var body: some View {
        Group {
            if state.showOverlay && pane.isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text(L10n.t("pane.loading", "Загрузка папки…"))
                        .font(.headline)
                    let displayPath = pane.loadingPath.isEmpty ? pane.currentDisplayPath : pane.loadingPath
                    Text(displayPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if state.isSlow {
                        Text(L10n.t("pane.loading_slow", "Диск отвечает медленно. Другие вкладки и вторая панель продолжают работать."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    HStack(spacing: 8) {
                        Button(L10n.t("common.cancel", "Отмена")) {
                            pane.cancelCurrentLoad()
                        }
                        .buttonStyle(.bordered)
                        Button(L10n.t("pane.loading_home", "Домой (~)")) {
                            pane.navigateToHome()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(16)
                .frame(maxWidth: 320)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(state.showOverlay && pane.isLoading)
        .task(id: pane.isLoading) {
            guard pane.isLoading else {
                state.showOverlay = false
                state.isSlow = false
                return
            }
            state.showOverlay = false
            state.isSlow = false
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, pane.isLoading else { return }
            state.showOverlay = true
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, pane.isLoading else { return }
            state.isSlow = true
        }
    }
}
