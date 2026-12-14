import SwiftUI

@MainActor
private final class NotificationBannerState: ObservableObject {
    @Published var isVisible = false
    var dismissTask: Task<Void, Never>?
}

/// Плавающий статусный баннер рабочего пространства с автоскрытием.
public struct WorkspaceNotificationBanner: View {
    public let message: String
    public let token: UInt64

    @StateObject private var state = NotificationBannerState()

    public init(message: String, token: UInt64) {
        self.message = message
        self.token = token
    }

    public var body: some View {
        Group {
            if state.isVisible && !message.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(2)
                    Button {
                        state.dismissTask?.cancel()
                        withAnimation(.easeOut(duration: 0.15)) {
                            state.isVisible = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: token) { _, newToken in
            guard newToken > 0, !message.isEmpty else { return }
            state.dismissTask?.cancel()
            withAnimation(.easeOut(duration: 0.18)) {
                state.isVisible = true
            }
            state.dismissTask = Task {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    state.isVisible = false
                }
            }
        }
        .onDisappear {
            state.dismissTask?.cancel()
        }
    }
}
