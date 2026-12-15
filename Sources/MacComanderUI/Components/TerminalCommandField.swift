import AppKit
import SwiftUI

/// Нативное AppKit-поле ввода терминала с жёстким перехватом `Tab` и `Ctrl+C/L/D/U` до key-view loop окна.
@MainActor
public final class TerminalInputTextField: NSTextField {
    public var onTab: ((Bool, Int?) -> Void)?
    public var onCtrlC: (() -> Void)?
    public var onCtrlL: (() -> Void)?
    public var onCtrlD: (() -> Void)?
    public var onCtrlU: (() -> Void)?

    private nonisolated(unsafe) var keyMonitor: Any?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureAppearance()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureAppearance()
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    /// Проверяет, находится ли фокус ввода именно в этом поле терминала (или его field editor).
    public var isCurrentlyEditing: Bool {
        guard let window, let responder = window.firstResponder else { return false }
        if responder === self || responder === currentEditor() { return true }
        if let textView = responder as? NSTextView, textView.delegate as AnyObject? === self { return true }
        return false
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { removeKeyMonitor() }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { removeKeyMonitor(); return }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self else { return event }
                return self.handleInterceptedKeyDown(event)
            }
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, isCurrentlyEditing, handleInterceptedKeyDown(event) == nil {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Перехватывает `Tab` / `Shift+Tab` и `Ctrl+C/L/D/U` до того, как `NSWindow` передаст фокус панелям.
    public func handleInterceptedKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window, isCurrentlyEditing else { return event }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if event.keyCode == 48 && (flags.isEmpty || flags == .shift) {
            let cursorOffset = (currentEditor() as? NSTextView)?.selectedRange().location
            onTab?(flags.contains(.shift), cursorOffset)
            return nil
        }

        if flags == .control, let char = event.charactersIgnoringModifiers?.lowercased() {
            switch char {
            case "c": onCtrlC?(); return nil
            case "l": onCtrlL?(); return nil
            case "d": onCtrlD?(); return nil
            case "u": onCtrlU?(); return nil
            default: break
            }
        }
        return event
    }

    private func configureAppearance() {
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingHead
        cell?.isScrollable = true
        cell?.wraps = false
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

/// SwiftUI-обёртка над `TerminalInputTextField` с управлением курсором, историей и автодополнением.
public struct TerminalCommandField: NSViewRepresentable {
    @Binding public var text: String
    @Binding public var requestedCursorUTF16Offset: Int?
    public let placeholder: String
    public let fontSize: CGFloat
    public let textColor: NSColor
    public let placeholderColor: NSColor
    public let focusToken: Int
    public let onTextChanged: (String, Int?) -> Void
    public let onSubmit: () -> Void
    public let onTab: (Bool, Int?) -> Void
    public let onHistoryUp: () -> Void
    public let onHistoryDown: () -> Void
    public let onEscape: () -> Void
    public let onCtrlC: () -> Void
    public let onCtrlL: () -> Void
    public let onCtrlD: () -> Void
    public let onCtrlU: () -> Void

    public init(
        text: Binding<String>,
        requestedCursorUTF16Offset: Binding<Int?>,
        placeholder: String,
        fontSize: CGFloat,
        textColor: NSColor,
        placeholderColor: NSColor,
        focusToken: Int,
        onTextChanged: @escaping (String, Int?) -> Void,
        onSubmit: @escaping () -> Void,
        onTab: @escaping (Bool, Int?) -> Void,
        onHistoryUp: @escaping () -> Void,
        onHistoryDown: @escaping () -> Void,
        onEscape: @escaping () -> Void,
        onCtrlC: @escaping () -> Void,
        onCtrlL: @escaping () -> Void,
        onCtrlD: @escaping () -> Void,
        onCtrlU: @escaping () -> Void
    ) {
        self._text = text; self._requestedCursorUTF16Offset = requestedCursorUTF16Offset
        self.placeholder = placeholder; self.fontSize = fontSize
        self.textColor = textColor; self.placeholderColor = placeholderColor; self.focusToken = focusToken
        self.onTextChanged = onTextChanged; self.onSubmit = onSubmit; self.onTab = onTab
        self.onHistoryUp = onHistoryUp; self.onHistoryDown = onHistoryDown; self.onEscape = onEscape
        self.onCtrlC = onCtrlC; self.onCtrlL = onCtrlL; self.onCtrlD = onCtrlD; self.onCtrlU = onCtrlU
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> TerminalInputTextField {
        let field = TerminalInputTextField()
        field.delegate = context.coordinator
        applyCallbacks(to: field, coordinator: context.coordinator)
        applyVisuals(to: field)
        return field
    }

    public func updateNSView(_ nsView: TerminalInputTextField, context: Context) {
        context.coordinator.parent = self
        applyCallbacks(to: nsView, coordinator: context.coordinator)
        applyVisuals(to: nsView)

        if nsView.stringValue != text {
            context.coordinator.isUpdatingFromSwiftUI = true
            nsView.stringValue = text
            context.coordinator.isUpdatingFromSwiftUI = false
        }

        if let requestedOffset = requestedCursorUTF16Offset {
            let maxLen = nsView.stringValue.utf16.count
            let clamped = max(0, min(requestedOffset, maxLen))
            if let editor = nsView.currentEditor() as? NSTextView {
                editor.selectedRange = NSRange(location: clamped, length: 0)
            }
            DispatchQueue.main.async {
                if let editor = nsView.currentEditor() as? NSTextView {
                    editor.selectedRange = NSRange(location: clamped, length: 0)
                }
                if self.requestedCursorUTF16Offset == requestedOffset {
                    self.requestedCursorUTF16Offset = nil
                }
            }
        }

        if focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView, let window = nsView.window else { return }
                if !nsView.isCurrentlyEditing { window.makeFirstResponder(nsView) }
                if let editor = nsView.currentEditor() as? NSTextView {
                    let end = nsView.stringValue.utf16.count
                    editor.selectedRange = NSRange(location: end, length: 0)
                }
            }
        }
    }

    private func applyCallbacks(to field: TerminalInputTextField, coordinator: Coordinator) {
        field.onTab = { reverse, offset in coordinator.parent.onTab(reverse, offset) }
        field.onCtrlC = { coordinator.parent.onCtrlC() }
        field.onCtrlL = { coordinator.parent.onCtrlL() }
        field.onCtrlD = { coordinator.parent.onCtrlD() }
        field.onCtrlU = { coordinator.parent.onCtrlU() }
    }

    private func applyVisuals(to field: TerminalInputTextField) {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        field.font = font
        field.textColor = textColor
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.font: font, .foregroundColor: placeholderColor]
        )
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TerminalCommandField
        var isUpdatingFromSwiftUI = false
        var lastFocusToken = -1

        init(parent: TerminalCommandField) { self.parent = parent }

        public func controlTextDidChange(_ obj: Notification) {
            guard !isUpdatingFromSwiftUI, let field = obj.object as? NSTextField else { return }
            let value = field.stringValue
            let offset = (field.currentEditor() as? NSTextView)?.selectedRange().location
            parent.text = value
            parent.onTextChanged(value, offset)
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                parent.onTab(false, textView.selectedRange().location); return true
            case #selector(NSResponder.insertBacktab(_:)):
                parent.onTab(true, textView.selectedRange().location); return true
            case #selector(NSResponder.moveUp(_:)):
                parent.onHistoryUp(); return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onHistoryDown(); return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape(); return true
            default:
                return false
            }
        }
    }
}
