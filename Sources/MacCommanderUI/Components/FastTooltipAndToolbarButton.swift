import AppKit
import CoreModels
import SwiftUI

private struct FastTooltipDelayKey: EnvironmentKey {
    static let defaultValue: Int = 250
}

public extension EnvironmentValues {
    var fastTooltipDelayMs: Int {
        get { self[FastTooltipDelayKey.self] }
        set { self[FastTooltipDelayKey.self] = newValue }
    }
}

/// Лёгкий неактивирующий контроллер всплывающих подсказок на базе NSPanel.
@MainActor
public final class FastTooltipPresenter {
    public static let shared = FastTooltipPresenter()

    private var panel: NSPanel?
    private var labelField: NSTextField?
    private var showTask: Task<Void, Never>?
    private var activeAnchorID: UUID?
    private nonisolated(unsafe) var resignObserver: NSObjectProtocol?

    private init() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }
    }

    deinit {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
    }

    /// Вычисляет экранные координаты подсказки под кнопкой (или над ней) с удержанием внутри видимой области экрана.
    public static func clampedOrigin(anchorFrame: CGRect, tooltipSize: CGSize, visibleScreen: CGRect) -> CGPoint {
        let margin: CGFloat = 6
        var x = anchorFrame.midX - tooltipSize.width * 0.5
        let minX = visibleScreen.minX + margin
        let maxX = max(minX, visibleScreen.maxX - tooltipSize.width - margin)
        x = min(max(x, minX), maxX)

        let belowY = anchorFrame.minY - tooltipSize.height - margin
        let aboveY = anchorFrame.maxY + margin
        var y = belowY >= visibleScreen.minY + margin ? belowY : aboveY
        let minY = visibleScreen.minY + margin
        let maxY = max(minY, visibleScreen.maxY - tooltipSize.height - margin)
        y = min(max(y, minY), maxY)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    func scheduleShow(text: String, anchorView: NSView, anchorID: UUID, delayMs: Int) {
        showTask?.cancel()
        activeAnchorID = anchorID
        let delay = max(40, delayMs)
        showTask = Task { [weak self, weak anchorView] in
            do {
                try await Task.sleep(for: .milliseconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let self,
                  let anchorView,
                  self.activeAnchorID == anchorID,
                  let window = anchorView.window,
                  window.isVisible else { return }
            self.display(text: text, anchorView: anchorView, window: window)
        }
    }

    func hide(for anchorID: UUID? = nil) {
        if let anchorID, activeAnchorID != anchorID { return }
        showTask?.cancel()
        showTask = nil
        activeAnchorID = nil
        panel?.orderOut(nil)
    }

    private func display(text: String, anchorView: NSView, window: NSWindow) {
        let (panel, field) = ensurePanel()
        field.stringValue = text
        field.sizeToFit()
        let contentSize = CGSize(
            width: ceil(field.fittingSize.width) + 18,
            height: max(24, ceil(field.fittingSize.height) + 10)
        )
        let rectInWindow = anchorView.convert(anchorView.bounds, to: nil)
        let screenRect = window.convertToScreen(rectInWindow)
        let visible = window.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = Self.clampedOrigin(anchorFrame: screenRect, tooltipSize: contentSize, visibleScreen: visible)
        panel.setFrame(CGRect(origin: origin, size: contentSize), display: true)
        panel.orderFront(nil)
    }

    private func ensurePanel() -> (NSPanel, NSTextField) {
        if let panel, let labelField { return (panel, labelField) }
        let p = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 120, height: 26),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.transient, .ignoresCycle]

        let fx = NSVisualEffectView(frame: p.contentRect(forFrameRect: p.frame))
        fx.material = .popover
        fx.state = .active
        fx.blendingMode = .behindWindow
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 7
        fx.layer?.masksToBounds = true
        fx.layer?.borderWidth = 0.6
        fx.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        fx.autoresizingMask = [.width, .height]

        let tf = NSTextField(labelWithString: "")
        tf.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        tf.textColor = .labelColor
        tf.usesSingleLineMode = true
        tf.maximumNumberOfLines = 1
        tf.lineBreakMode = .byTruncatingTail
        tf.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(tf)
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 9),
            tf.trailingAnchor.constraint(equalTo: fx.trailingAnchor, constant: -9),
            tf.centerYAnchor.constraint(equalTo: fx.centerYAnchor)
        ])

        p.contentView = fx
        panel = p
        labelField = tf
        return (p, tf)
    }
}

@MainActor
private final class TooltipAnchorRef: ObservableObject {
    let anchorID = UUID()
    weak var view: NSView?
}

private struct FastTooltipAnchorRepresentable: NSViewRepresentable {
    let anchorID: UUID
    let anchorRef: TooltipAnchorRef

    func makeNSView(context: Context) -> AnchorNSView {
        let view = AnchorNSView()
        view.anchorID = anchorID
        anchorRef.view = view
        return view
    }

    func updateNSView(_ nsView: AnchorNSView, context: Context) {
        nsView.anchorID = anchorID
        anchorRef.view = nsView
    }

    static func dismantleNSView(_ nsView: AnchorNSView, coordinator: ()) {
        FastTooltipPresenter.shared.hide(for: nsView.anchorID)
    }

    final class AnchorNSView: NSView {
        var anchorID = UUID()
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { FastTooltipPresenter.shared.hide(for: anchorID) }
        }
    }
}

private struct FastTooltipModifier: ViewModifier {
    let text: String
    @Environment(\.fastTooltipDelayMs) private var delayMs
    @StateObject private var anchorRef = TooltipAnchorRef()

    func body(content: Content) -> some View {
        content
            .background(FastTooltipAnchorRepresentable(anchorID: anchorRef.anchorID, anchorRef: anchorRef))
            .onHover { hovering in
                if hovering, let view = anchorRef.view {
                    FastTooltipPresenter.shared.scheduleShow(
                        text: text,
                        anchorView: view,
                        anchorID: anchorRef.anchorID,
                        delayMs: delayMs
                    )
                } else {
                    FastTooltipPresenter.shared.hide(for: anchorRef.anchorID)
                }
            }
            .simultaneousGesture(TapGesture().onEnded {
                FastTooltipPresenter.shared.hide(for: anchorRef.anchorID)
            })
            .accessibilityLabel(text)
    }
}

@MainActor
private final class ToolbarButtonHoverState: ObservableObject {
    @Published var isHovered = false
}

public extension View {
    func fastTooltip(_ text: String) -> some View {
        modifier(FastTooltipModifier(text: text))
    }
}

/// Аккуратная кнопка тулбара в стиле Pearcleaner с опциональной маленькой подписью и быстрой подсказкой.
public struct ToolbarActionButton: View {
    let title: String
    let systemImage: String
    let tooltip: String
    let showLabel: Bool
    let isActive: Bool
    let action: () -> Void

    @Environment(\.appTheme) private var appTheme
    @StateObject private var hoverState = ToolbarButtonHoverState()

    public init(
        title: String,
        systemImage: String,
        tooltip: String,
        showLabel: Bool,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tooltip = tooltip
        self.showLabel = showLabel
        self.isActive = isActive
        self.action = action
    }

    public var body: some View {
        let accent = appTheme.isAdaptiveSystemDefault ? Color.accentColor : appTheme.accentColor.swiftUIColor
        let primaryFG = appTheme.isAdaptiveSystemDefault ? Color.primary : appTheme.primaryText.swiftUIColor
        let secondaryFG = appTheme.isAdaptiveSystemDefault ? Color.secondary : appTheme.secondaryText.swiftUIColor
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button {
            FastTooltipPresenter.shared.hide()
            action()
        } label: {
            Group {
                if showLabel {
                    VStack(spacing: 2) {
                        Image(systemName: systemImage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isActive ? accent : primaryFG)
                            .frame(height: 15)
                        Text(title)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(isActive ? accent : secondaryFG)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 4)
                    .frame(minWidth: ToolbarMetrics.labeledButtonMinWidth)
                    .frame(height: ToolbarMetrics.labeledButtonHeight)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isActive ? accent : primaryFG)
                        .frame(width: ToolbarMetrics.compactButtonSize, height: ToolbarMetrics.compactButtonSize)
                }
            }
            .background(shape.fill(isActive ? accent.opacity(0.14) : (hoverState.isHovered ? primaryFG.opacity(0.08) : .clear)))
            .overlay(shape.strokeBorder(isActive ? accent.opacity(0.32) : .clear, lineWidth: 0.7))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hoverState.isHovered = $0 }
        .fastTooltip(tooltip)
    }
}
