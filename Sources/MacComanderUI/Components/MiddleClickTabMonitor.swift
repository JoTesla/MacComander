import AppKit
import SwiftUI

/// Хит-тестер попадания клика средней кнопкой мыши в конкретную вкладку по её фрейму внутри `TabBarView`.
public enum TabMiddleClickHitTester {
    public static func tabID(
        at point: CGPoint,
        inBounds bounds: CGRect,
        tabFrames: [UUID: CGRect]
    ) -> UUID? {
        guard bounds.contains(point) else { return nil }
        var bestID: UUID?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (id, frame) in tabFrames where frame.contains(point) {
            let distance = abs(point.x - frame.midX)
            if distance < bestDistance {
                bestDistance = distance
                bestID = id
            }
        }
        return bestID
    }
}

/// Нереактивное хранилище актуальных фреймов чипов вкладок (не вызывает лишних перерисовок при скролле).
@MainActor
final class TabFramesStore: ObservableObject {
    var frames: [UUID: CGRect] = [:]
}

/// PreferenceKey для сбора фреймов чипов вкладок в координатах видимой области `ScrollView`.
struct TabChipFramesPreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// Публикует геометрию одного чипа вкладки в именованном пространстве координат полосы вкладок.
struct TabChipFrameReporter: View {
    let tabID: UUID
    let spaceName: String

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: TabChipFramesPreferenceKey.self,
                value: [tabID: proxy.frame(in: .named(spaceName))]
            )
        }
    }
}

/// Единый AppKit-монитор средней кнопки мыши (`buttonNumber == 2`) на всю полосу вкладок панели.
struct MiddleClickTabBarMonitor: NSViewRepresentable {
    let isEnabled: Bool
    let framesStore: TabFramesStore
    let onMiddleClickTab: (UUID) -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.isEnabled = isEnabled
        view.framesProvider = { [weak framesStore] in framesStore?.frames ?? [:] }
        view.onMiddleClickTab = onMiddleClickTab
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.framesProvider = { [weak framesStore] in framesStore?.frames ?? [:] }
        nsView.onMiddleClickTab = onMiddleClickTab
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MonitorView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    @MainActor
    public final class MonitorView: NSView {
        var isEnabled = false
        var framesProvider: () -> [UUID: CGRect] = { [:] }
        var onMiddleClickTab: ((UUID) -> Void)?
        private var pressedTabID: UUID?
        private nonisolated(unsafe) var eventMonitor: Any?

        public override var isFlipped: Bool { true }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { [weak self] event in
                guard let self, self.isEnabled, event.buttonNumber == 2,
                      event.window === self.window,
                      !self.isHiddenOrHasHiddenAncestor,
                      !self.visibleRect.isEmpty else { return event }
                let handled = self.processMiddleClick(type: event.type, locationInWindow: event.locationInWindow)
                return handled ? nil : event
            }
        }

        /// Обрабатывает пару `otherMouseDown` / `otherMouseUp` в координатах окна; возвращает `true`, если событие поглощено.
        @discardableResult
        internal func processMiddleClick(type: NSEvent.EventType, locationInWindow: NSPoint) -> Bool {
            guard isEnabled, !visibleRect.isEmpty else {
                pressedTabID = nil
                return false
            }
            let localPoint = convert(locationInWindow, from: nil)
            let hitTabID = TabMiddleClickHitTester.tabID(
                at: localPoint,
                inBounds: visibleRect,
                tabFrames: framesProvider()
            )
            switch type {
            case .otherMouseDown:
                pressedTabID = hitTabID
                return hitTabID != nil
            case .otherMouseUp:
                let downID = pressedTabID
                pressedTabID = nil
                if let hitTabID, downID == nil || downID == hitTabID {
                    onMiddleClickTab?(hitTabID)
                    return true
                }
                return false
            default:
                return false
            }
        }

        private func removeMonitor() {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
                self.eventMonitor = nil
            }
        }

        deinit {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
            }
        }

        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}
