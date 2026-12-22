import AppKit
import SwiftUI

/// Синхронизирует `NSWindow.title` для уже открытых окон SwiftUI при смене языка интерфейса.
private struct WindowTitleSyncView: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> TitleHostView {
        let view = TitleHostView()
        view.desiredTitle = title
        return view
    }

    func updateNSView(_ nsView: TitleHostView, context: Context) {
        nsView.desiredTitle = title
        nsView.applyTitle()
    }

    @MainActor
    final class TitleHostView: NSView {
        var desiredTitle: String = ""

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyTitle()
        }

        func applyTitle() {
            let text = desiredTitle
            if let window, window.title != text {
                window.title = text
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.title != text else { return }
                window.title = text
            }
        }
    }
}

extension View {
    public func syncWindowTitle(_ title: String) -> some View {
        background(WindowTitleSyncView(title: title).frame(width: 0, height: 0))
    }
}
