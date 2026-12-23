import AppKit
import CoreModels
import SwiftUI

/// Действия глобальных функциональных и системных клавиш главного окна MacComander.
public enum WorkspaceFunctionKeyAction: Equatable, Sendable {
    case editFile
    case toggleTerminal
    case toggleFullScreen
    case compareDirectories
    case selectLeftDrive
    case selectRightDrive
    case selectNextTab
    case selectPreviousTab
    case deleteItems(permanent: Bool)
    case closeQuickView
}

/// Локальный монитор клавиш (`F4`, `F9`, `Shift+F2`, выбор дисков `Ctrl+F1/F2`) уровня главного окна.
public struct WorkspaceFunctionKeyMonitor: NSViewRepresentable {
    public let onEditFile: () -> Void
    public let onToggleTerminal: () -> Void
    public let onCompareDirectories: () -> Void
    public let leftDriveShortcut: KeyShortcutSpec
    public let rightDriveShortcut: KeyShortcutSpec
    public let toggleFullScreenShortcut: KeyShortcutSpec
    public let onSelectDrive: (PanelSide) -> Void
    public let onCycleTab: (Int) -> Void
    public let onDelete: (Bool) -> Void
    public let canCloseQuickView: () -> Bool
    public let onCloseQuickView: () -> Void
    public let onToggleFullScreen: () -> Void

    public init(
        onEditFile: @escaping () -> Void,
        onToggleTerminal: @escaping () -> Void,
        onCompareDirectories: @escaping () -> Void,
        leftDriveShortcut: KeyShortcutSpec = ShortcutAction.selectLeftDrive.defaultShortcut,
        rightDriveShortcut: KeyShortcutSpec = ShortcutAction.selectRightDrive.defaultShortcut,
        toggleFullScreenShortcut: KeyShortcutSpec = ShortcutAction.toggleFullScreen.defaultShortcut,
        onSelectDrive: @escaping (PanelSide) -> Void = { _ in },
        onCycleTab: @escaping (Int) -> Void = { _ in },
        onDelete: @escaping (Bool) -> Void = { _ in },
        canCloseQuickView: @escaping () -> Bool = { false },
        onCloseQuickView: @escaping () -> Void = {},
        onToggleFullScreen: @escaping () -> Void = {}
    ) {
        self.onEditFile = onEditFile
        self.onToggleTerminal = onToggleTerminal
        self.onCompareDirectories = onCompareDirectories
        self.leftDriveShortcut = leftDriveShortcut
        self.rightDriveShortcut = rightDriveShortcut
        self.toggleFullScreenShortcut = toggleFullScreenShortcut
        self.onSelectDrive = onSelectDrive
        self.onCycleTab = onCycleTab
        self.onDelete = onDelete
        self.canCloseQuickView = canCloseQuickView
        self.onCloseQuickView = onCloseQuickView
        self.onToggleFullScreen = onToggleFullScreen
    }

    /// Классифицирует нажатие функциональной или хоткей-клавиши с учётом модификаторов и фокуса текста.
    public nonisolated static func classify(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        isTextInputFocused: Bool,
        leftDriveShortcut: KeyShortcutSpec = ShortcutAction.selectLeftDrive.defaultShortcut,
        rightDriveShortcut: KeyShortcutSpec = ShortcutAction.selectRightDrive.defaultShortcut,
        toggleFullScreenShortcut: KeyShortcutSpec = ShortcutAction.toggleFullScreen.defaultShortcut,
        canCloseQuickView: Bool = false
    ) -> WorkspaceFunctionKeyAction? {
        let relevantModifiers = modifierFlags.intersection([.command, .option, .control, .shift])
        let scalar = charactersIgnoringModifiers?.unicodeScalars.first?.value

        if relevantModifiers.isEmpty && (keyCode == 101 || scalar == UInt32(NSF9FunctionKey)) {
            return .toggleTerminal
        }
        let allowsFullScreenInText = toggleFullScreenShortcut.command
            || toggleFullScreenShortcut.control
            || toggleFullScreenShortcut.option
            || toggleFullScreenShortcut.key.lowercased().hasPrefix("f")
        if (!isTextInputFocused || allowsFullScreenInText),
           toggleFullScreenShortcut.matches(
               keyCode: keyCode,
               charactersIgnoringModifiers: charactersIgnoringModifiers,
               modifierFlags: modifierFlags
           ) {
            return .toggleFullScreen
        }
        guard !isTextInputFocused else { return nil }
        if canCloseQuickView && keyCode == 53 && relevantModifiers.isEmpty {
            return .closeQuickView
        }

        if leftDriveShortcut.matches(
            keyCode: keyCode,
            charactersIgnoringModifiers: charactersIgnoringModifiers,
            modifierFlags: modifierFlags
        ) {
            return .selectLeftDrive
        }
        if rightDriveShortcut.matches(
            keyCode: keyCode,
            charactersIgnoringModifiers: charactersIgnoringModifiers,
            modifierFlags: modifierFlags
        ) {
            return .selectRightDrive
        }

        if relevantModifiers.isEmpty && (keyCode == 118 || scalar == UInt32(NSF4FunctionKey)) {
            return .editFile
        }
        if relevantModifiers == [.shift] && (keyCode == 120 || scalar == UInt32(NSF2FunctionKey)) {
            return .compareDirectories
        }
        let isF8 = keyCode == 100 || scalar == UInt32(NSF8FunctionKey)
        if isF8 && relevantModifiers == [.shift] { return .deleteItems(permanent: true) }
        if isF8 && relevantModifiers.isEmpty { return .deleteItems(permanent: false) }
        if keyCode == 48 {
            if relevantModifiers == [.control] { return .selectNextTab }
            if relevantModifiers == [.control, .shift] { return .selectPreviousTab }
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
        view.leftDriveShortcut = leftDriveShortcut
        view.rightDriveShortcut = rightDriveShortcut
        view.toggleFullScreenShortcut = toggleFullScreenShortcut
        view.onSelectDrive = onSelectDrive
        view.onCycleTab = onCycleTab
        view.onDelete = onDelete
        view.canCloseQuickView = canCloseQuickView
        view.onCloseQuickView = onCloseQuickView
        view.onToggleFullScreen = onToggleFullScreen
    }

    @MainActor
    public final class MonitorView: NSView {
        var onEditFile: (() -> Void)?
        var onToggleTerminal: (() -> Void)?
        var onCompareDirectories: (() -> Void)?
        var leftDriveShortcut: KeyShortcutSpec = ShortcutAction.selectLeftDrive.defaultShortcut
        var rightDriveShortcut: KeyShortcutSpec = ShortcutAction.selectRightDrive.defaultShortcut
        var toggleFullScreenShortcut: KeyShortcutSpec = ShortcutAction.toggleFullScreen.defaultShortcut
        var onSelectDrive: ((PanelSide) -> Void)?
        var onCycleTab: ((Int) -> Void)?
        var onDelete: ((Bool) -> Void)?
        var canCloseQuickView: (() -> Bool)?
        var onCloseQuickView: (() -> Void)?
        var onToggleFullScreen: (() -> Void)?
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
                    isTextInputFocused: isTextInputFocused,
                    leftDriveShortcut: self.leftDriveShortcut,
                    rightDriveShortcut: self.rightDriveShortcut,
                    toggleFullScreenShortcut: self.toggleFullScreenShortcut,
                    canCloseQuickView: self.canCloseQuickView?() ?? false
                ) else {
                    return event
                }
                switch action {
                case .editFile:
                    self.onEditFile?()
                case .toggleTerminal:
                    self.onToggleTerminal?()
                case .toggleFullScreen:
                    self.onToggleFullScreen?()
                case .compareDirectories:
                    self.onCompareDirectories?()
                case .selectLeftDrive:
                    self.onSelectDrive?(.left)
                case .selectRightDrive:
                    self.onSelectDrive?(.right)
                case .selectNextTab:
                    self.onCycleTab?(1)
                case .selectPreviousTab:
                    self.onCycleTab?(-1)
                case .deleteItems(let permanent):
                    self.onDelete?(permanent)
                case .closeQuickView:
                    self.onCloseQuickView?()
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
