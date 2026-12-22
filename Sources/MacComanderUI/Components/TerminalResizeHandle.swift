import AppKit
import SwiftUI

/// Контроллер высоты встроенной панели терминала с ограничением до половины окна и сохранением в UserDefaults.
@MainActor
public final class TerminalHeightController: ObservableObject {
    public static let storageKey = "com.maccomander.terminalHeight.v1"
    public static let minHeight: CGFloat = 140
    public static let defaultHeight: CGFloat = 190
    public static let maxWindowHeightFraction: CGFloat = 0.5

    @Published public private(set) var height: CGFloat
    @Published public private(set) var windowHeight: CGFloat = 0

    private let userDefaults: UserDefaults
    private let maxFraction: CGFloat
    private var dragStartHeight: CGFloat?

    public init(
        userDefaults: UserDefaults = .standard,
        maxWindowHeightFraction: CGFloat = TerminalHeightController.maxWindowHeightFraction
    ) {
        self.userDefaults = userDefaults
        self.maxFraction = maxWindowHeightFraction
        let stored = userDefaults.object(forKey: Self.storageKey) as? Double
        let initial = stored.map { CGFloat($0) } ?? Self.defaultHeight
        self.height = max(Self.minHeight, initial)
    }

    public static func maxAllowedHeight(
        forWindowHeight windowHeight: CGFloat,
        minHeight: CGFloat = minHeight,
        fraction: CGFloat = maxWindowHeightFraction
    ) -> CGFloat {
        guard windowHeight > 0 else { return max(minHeight, 560) }
        return max(minHeight, floor(windowHeight * fraction))
    }

    public static func clampHeight(
        _ proposed: CGFloat,
        windowHeight: CGFloat,
        minHeight: CGFloat = minHeight,
        fraction: CGFloat = maxWindowHeightFraction
    ) -> CGFloat {
        let upper = maxAllowedHeight(forWindowHeight: windowHeight, minHeight: minHeight, fraction: fraction)
        return min(max(proposed, minHeight), upper)
    }

    public func updateWindowHeight(_ newWindowHeight: CGFloat) {
        guard newWindowHeight > 0 else { return }
        windowHeight = newWindowHeight
        let clamped = Self.clampHeight(height, windowHeight: newWindowHeight, fraction: maxFraction)
        if clamped != height {
            height = clamped
        }
    }

    public func beginResize() {
        dragStartHeight = height
    }

    public func updateResize(deltaY: CGFloat) {
        let base = dragStartHeight ?? height
        let clamped = Self.clampHeight(base + deltaY, windowHeight: windowHeight, fraction: maxFraction)
        if clamped != height {
            height = clamped
        }
    }

    public func endResize() {
        dragStartHeight = nil
        persistHeight()
    }

    public func toggleExpandedHeight() {
        let maxHeight = Self.maxAllowedHeight(forWindowHeight: windowHeight, fraction: maxFraction)
        let target = height >= maxHeight - 4 ? Self.defaultHeight : maxHeight
        height = Self.clampHeight(target, windowHeight: windowHeight, fraction: maxFraction)
        persistHeight()
    }

    private func persistHeight() {
        userDefaults.set(Double(height), forKey: Self.storageKey)
    }
}

/// Верхняя ручка перетаскивания встроенного терминала с курсором resizeUpDown и защитой от перетаскивания окна.
struct TerminalResizeHandle: NSViewRepresentable {
    @ObservedObject var controller: TerminalHeightController
    let pillColor: NSColor

    func makeNSView(context: Context) -> HandleNSView {
        let view = HandleNSView()
        bindCallbacks(to: view)
        return view
    }

    func updateNSView(_ nsView: HandleNSView, context: Context) {
        nsView.pillColor = pillColor
        bindCallbacks(to: nsView)
        if let window = nsView.window {
            let newWindowHeight = window.frame.height
            Task { @MainActor in
                controller.updateWindowHeight(newWindowHeight)
            }
        }
    }

    private func bindCallbacks(to view: HandleNSView) {
        view.onBeginResize = { controller.beginResize() }
        view.onUpdateResize = { deltaY in controller.updateResize(deltaY: deltaY) }
        view.onEndResize = { controller.endResize() }
        view.onToggleExpanded = { controller.toggleExpandedHeight() }
        view.onWindowHeightChanged = { height in controller.updateWindowHeight(height) }
    }

    final class HandleNSView: NSView {
        var pillColor: NSColor = .tertiaryLabelColor {
            didSet {
                if oldValue != pillColor { needsDisplay = true }
            }
        }

        var onBeginResize: (() -> Void)?
        var onUpdateResize: ((CGFloat) -> Void)?
        var onEndResize: (() -> Void)?
        var onToggleExpanded: (() -> Void)?
        var onWindowHeightChanged: ((CGFloat) -> Void)?

        private var dragStartScreenY: CGFloat = 0
        private var isDragging = false
        private var isHovered = false
        private var trackingAreaRef: NSTrackingArea?
        private nonisolated(unsafe) var resizeObserver: NSObjectProtocol?

        override var mouseDownCanMoveWindow: Bool { false }

        deinit {
            if let observer = resizeObserver {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer = resizeObserver {
                NotificationCenter.default.removeObserver(observer)
                resizeObserver = nil
            }
            guard let window else { return }
            let initialHeight = window.frame.height
            Task { @MainActor [weak self] in
                self?.onWindowHeightChanged?(initialHeight)
            }
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let currentWindow = self.window else { return }
                    self.onWindowHeightChanged?(currentWindow.frame.height)
                }
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingAreaRef {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingAreaRef = area
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .resizeUpDown)
        }

        override func mouseEntered(with event: NSEvent) {
            isHovered = true
            needsDisplay = true
        }

        override func mouseExited(with event: NSEvent) {
            isHovered = false
            needsDisplay = true
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onToggleExpanded?()
                return
            }
            isDragging = true
            dragStartScreenY = NSEvent.mouseLocation.y
            onBeginResize?()
            needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            guard isDragging else { return }
            let deltaY = NSEvent.mouseLocation.y - dragStartScreenY
            onUpdateResize?(deltaY)
        }

        override func mouseUp(with event: NSEvent) {
            guard isDragging else { return }
            isDragging = false
            onEndResize?()
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            let pillSize = NSSize(width: 36, height: 3)
            let pillRect = NSRect(
                x: floor((bounds.width - pillSize.width) / 2),
                y: floor((bounds.height - pillSize.height) / 2),
                width: pillSize.width,
                height: pillSize.height
            )
            let alpha: CGFloat = isDragging ? 0.9 : (isHovered ? 0.7 : 0.45)
            pillColor.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}
