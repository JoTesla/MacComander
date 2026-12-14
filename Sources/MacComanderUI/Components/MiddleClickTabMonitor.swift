import AppKit
import SwiftUI

/// Накладка AppKit для перехвата клика средней кнопкой мыши (`buttonNumber == 2`) над чипом вкладки.
public struct MiddleClickTabMonitor: NSViewRepresentable {
    public let isEnabled: Bool
    public let onMiddleClick: () -> Void

    public init(isEnabled: Bool, onMiddleClick: @escaping () -> Void) {
        self.isEnabled = isEnabled
        self.onMiddleClick = onMiddleClick
    }

    public func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.isEnabled = isEnabled
        view.onMiddleClick = onMiddleClick
        return view
    }

    public func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onMiddleClick = onMiddleClick
    }

    @MainActor
    public final class MonitorView: NSView {
        var isEnabled = false
        var onMiddleClick: (() -> Void)?
        private nonisolated(unsafe) var eventMonitor: Any?

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseUp]) { [weak self] event in
                guard let self, self.isEnabled, event.buttonNumber == 2,
                      event.window === self.window,
                      !self.isHiddenOrHasHiddenAncestor,
                      !self.visibleRect.isEmpty else { return event }
                let localPoint = self.convert(event.locationInWindow, from: nil)
                if self.visibleRect.contains(localPoint) {
                    self.onMiddleClick?()
                    return nil
                }
                return event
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
