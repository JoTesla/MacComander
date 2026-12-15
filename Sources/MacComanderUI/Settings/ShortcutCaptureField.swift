import AppKit
import CoreModels
import SwiftUI

/// Захват нажатия клавиш с модификаторами через AppKit `NSView` для переназначения хоткеев.
struct ShortcutCaptureField: NSViewRepresentable {
    let onCaptured: (KeyShortcutSpec?) -> Void

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.onCaptured = onCaptured
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: CaptureView, context: Context) {
        nsView.onCaptured = onCaptured
    }

    @MainActor
    final class CaptureView: NSView {
        var onCaptured: ((KeyShortcutSpec?) -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 1.5
            path.stroke()
            let text = "Нажмите клавиши..." as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.labelColor
            ]
            let size = text.size(withAttributes: attrs)
            text.draw(
                at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                withAttributes: attrs
            )
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { // Esc
                onCaptured?(nil)
                return
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard let chars = event.charactersIgnoringModifiers?.lowercased(),
                  chars.count == 1,
                  flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else {
                return
            }
            let spec = KeyShortcutSpec(
                key: chars,
                command: flags.contains(.command),
                shift: flags.contains(.shift),
                option: flags.contains(.option),
                control: flags.contains(.control)
            )
            onCaptured?(spec)
        }
    }
}
