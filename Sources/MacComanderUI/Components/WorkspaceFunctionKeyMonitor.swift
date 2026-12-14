import AppKit
import SwiftUI

/// Действия глобальных функциональных клавиш главного окна MacComander.
public enum WorkspaceFunctionKeyAction: Equatable, Sendable {
    case editFile
    case toggleTerminal
    case compareDirectories
}

/// Локальный монитор функциональных клавиш (`F4`, `F9`, `Shift+F2`) уровня главного окна.
public struct WorkspaceFunctionKeyMonitor: NSViewRepresentable {
    public let onEditFile: () -> Void
    public let onToggleTerminal: () -> Void
    public let onCompareDirectories: () -> Void

    public init(
        onEditFile: @escaping () -> Void,
        onToggleTerminal: @escaping () -> Void,
        onCompareDirectories: @escaping () -> Void
    ) {
        self.onEditFile = onEditFile
        self.onToggleTerminal = onToggleTerminal
        self.onCompareDirectories = onCompareDirectories
    }

    /// Классифицирует нажатие функциональной клавиши с учётом модификаторов и фокуса текстового поля.
    public nonisolated static func classify(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        isTextInputFocused: Bool
    ) -> WorkspaceFunctionKeyAction? {
        let relevantModifiers = modifierFlags.intersection([.command, .option, .control, .shift])
        let scalar = charactersIgnoringModifiers?.unicodeScalars.first?.value

        if relevantModifiers.isEmpty && (keyCode == 101 || scalar == UInt32(NSF9FunctionKey)) {
            return .toggleTerminal
        }
        guard !isTextInputFocused else { return nil }

        if relevantModifiers.isEmpty && (keyCode == 118 || scalar == UInt32(NSF4FunctionKey)) {
            return .editFile
        }
        if relevantModifiers == [.shift] && (keyCode == 120 || scalar == UInt32(NSF2FunctionKey)) {
            return .compareDirectories
        }
        return nil
    }

    public func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        updateCallbacks(on: view)
        return view
    }

    public func updateNSView(_ nsView: MonitorView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: MonitorView) {
        view.onEditFile = onEditFile
        view.onToggleTerminal = onToggleTerminal
        view.onCompareDirectories = onCompareDirectories
    }

    @MainActor
    public final class MonitorView: NSView {
        var onEditFile: (() -> Void)?
        var onToggleTerminal: (() -> Void)?
        var onCompareDirectories: (() -> Void)?
        private nonisolated(unsafe) var eventMonitor: Any?

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self,
                      event.window === self.window,
                      !event.isARepeat,
                      self.window?.attachedSheet == nil,
                      NSApp.modalWindow == nil else {
                    return event
                }
                let isTextInputFocused = self.window?.firstResponder is NSTextView
                guard let action = WorkspaceFunctionKeyMonitor.classify(
                    keyCode: event.keyCode,
                    charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                    modifierFlags: event.modifierFlags,
                    isTextInputFocused: isTextInputFocused
                ) else {
                    return event
                }
                switch action {
                case .editFile:
                    self.onEditFile?()
                case .toggleTerminal:
                    self.onToggleTerminal?()
                case .compareDirectories:
                    self.onCompareDirectories?()
                }
                return nil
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
