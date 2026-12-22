import AppKit
import CoreModels
import SwiftUI

/// Захват нажатия клавиш с модификаторами через AppKit `NSView` для переназначения хоткеев.
struct ShortcutCaptureField: NSViewRepresentable {
    var allowModifierlessSpecialKeys: Bool = false
    let onCaptured: (KeyShortcutSpec?) -> Void

    static func captureSpec(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        allowModifierlessSpecialKeys: Bool
    ) -> KeyShortcutSpec? {
        guard let canonicalKey = KeyShortcutSpec.canonicalKey(
            forKeyCode: keyCode,
            charactersIgnoringModifiers: charactersIgnoringModifiers
        ) else { return nil }
        let flags = modifierFlags.intersection([.command, .shift, .option, .control])
        let hasPrimaryMod = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)
        guard hasPrimaryMod || (allowModifierlessSpecialKeys && KeyShortcutSpec.isModifierlessSpecialKey(canonicalKey)) else {
            return nil
        }
        return KeyShortcutSpec(
            key: canonicalKey,
            command: flags.contains(.command),
            shift: flags.contains(.shift),
            option: flags.contains(.option),
            control: flags.contains(.control)
        )
    }

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.allowModifierlessSpecialKeys = allowModifierlessSpecialKeys
        view.onCaptured = onCaptured
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: CaptureView, context: Context) {
        nsView.allowModifierlessSpecialKeys = allowModifierlessSpecialKeys
        nsView.onCaptured = onCaptured
    }

    @MainActor
    final class CaptureView: NSView {
        var allowModifierlessSpecialKeys = false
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
            let text = L10n.t("settings.shortcuts.press_keys", "Нажмите клавиши...") as NSString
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
            if event.keyCode == 53 {
                onCaptured?(nil)
                return
            }
            if let spec = ShortcutCaptureField.captureSpec(
                keyCode: event.keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags,
                allowModifierlessSpecialKeys: allowModifierlessSpecialKeys
            ) {
                onCaptured?(spec)
            }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown else {
                return super.performKeyEquivalent(with: event)
            }
            if event.keyCode == 53 {
                onCaptured?(nil)
                return true
            }
            if let spec = ShortcutCaptureField.captureSpec(
                keyCode: event.keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags,
                allowModifierlessSpecialKeys: allowModifierlessSpecialKeys
            ) {
                onCaptured?(spec)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}
