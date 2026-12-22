import CoreModels
import CoreOperations
import SwiftUI

/// Сворачиваемая фоновая панель прогресса файловых операций.
public struct OperationProgressBannerView: View {
    @ObservedObject var store: OperationProgressStore
    let scale: InterfaceScale
    let onCancel: (UUID) -> Void

    public init(
        store: OperationProgressStore,
        scale: InterfaceScale,
        onCancel: @escaping (UUID) -> Void
    ) {
        self.store = store
        self.scale = scale
        self.onCancel = onCancel
    }

    public var body: some View {
        let running = store.activeSnapshots.filter { $0.status == .running || $0.status == .queued }
        if !running.isEmpty {
            VStack(spacing: 6) {
                HStack {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(Color.accentColor)
                    Text(headerTitle(for: running))
                        .font(.system(size: max(11, scale.fontSize - 1), weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Button(store.isMinimized ? L10n.t("op.banner.expand", "Развернуть") : L10n.t("op.banner.collapse", "Свернуть")) {
                        store.isMinimized.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: max(10, scale.fontSize - 2)))
                }

                if !store.isMinimized {
                    ForEach(running) { snapshot in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(snapshot.currentFileName.isEmpty ? snapshot.title : snapshot.currentFileName)
                                    .font(.system(size: max(10, scale.fontSize - 2)))
                                    .lineLimit(1)
                                Spacer()
                                Text(speedAndETA(for: snapshot))
                                    .font(.system(size: max(10, scale.fontSize - 2)).monospacedDigit())
                                    .foregroundStyle(Color.secondary)
                                Button(L10n.t("common.cancel", "Отменить")) {
                                    onCancel(snapshot.id)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Color.red)
                                .font(.system(size: max(10, scale.fontSize - 2)))
                            }
                            ProgressView(value: snapshot.fractionCompleted)
                                .progressViewStyle(.linear)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .surfaceCard(isActive: false)
        }
    }

    private func headerTitle(for snapshots: [OperationProgressSnapshot]) -> String {
        if snapshots.count == 1, let first = snapshots.first {
            return first.title
        }
        return L10n.f("op.banner.running_count", "Выполняется операций: %d", snapshots.count)
    }

    private func speedAndETA(for snapshot: OperationProgressSnapshot) -> String {
        let mbPerSec = snapshot.bytesPerSecond / 1_048_576.0
        let speedText = L10n.f("op.banner.speed", "%.1f МБ/с", mbPerSec)
        if let eta = snapshot.estimatedRemainingSeconds, eta.isFinite, eta >= 0 {
            return L10n.f("op.banner.speed_eta", "%@ • ~%d с", speedText, Int(ceil(eta)))
        }
        return speedText
    }
}
