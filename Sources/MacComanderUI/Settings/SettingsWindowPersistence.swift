import AppKit
import Foundation
import SwiftUI

/// Сериализуемая запись размера окна настроек.
public struct SettingsWindowSizeRecord: Codable, Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(size: NSSize) {
        self.width = size.width
        self.height = size.height
    }

    public var size: NSSize {
        NSSize(width: width, height: height)
    }
}

/// Управляет ресайзом, сохранением размера и центрированием окна настроек MacComander.
@MainActor
public final class SettingsWindowPersistence {
    public static let windowID = "settings"
    public static let storageKey = "com.maccomander.settingsWindowSize.v1"
    public static let minSize = NSSize(width: 720, height: 500)
    public static let defaultSize = NSSize(width: 760, height: 540)

    private let defaults: UserDefaults
    private let storageKey: String
    private let minSize: NSSize
    private let defaultSize: NSSize
    private weak var attachedWindow: NSWindow?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    private var isRestoring = false
    private var needsRecenterOnShow = false
    private var userResizedSinceApply = false
    private var restoreGeneration: UInt64 = 0

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = SettingsWindowPersistence.storageKey,
        minSize: NSSize = SettingsWindowPersistence.minSize,
        defaultSize: NSSize = SettingsWindowPersistence.defaultSize
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.minSize = minSize
        self.defaultSize = defaultSize
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public static func initialSize(
        defaults: UserDefaults = .standard,
        storageKey: String = storageKey,
        minSize: NSSize = minSize,
        defaultSize: NSSize = defaultSize
    ) -> NSSize {
        guard let data = defaults.data(forKey: storageKey),
              let record = try? JSONDecoder().decode(SettingsWindowSizeRecord.self, from: data) else {
            return defaultSize
        }
        return NSSize(
            width: max(minSize.width, record.size.width),
            height: max(minSize.height, record.size.height)
        )
    }

    public static func initialSwiftUIPlacement(
        defaults: UserDefaults = .standard,
        storageKey: String = storageKey,
        minSize: NSSize = minSize,
        defaultSize: NSSize = defaultSize,
        displayBounds: CGRect
    ) -> CGRect {
        let saved = initialSize(defaults: defaults, storageKey: storageKey, minSize: minSize, defaultSize: defaultSize)
        return centeredFrame(size: saved, minSize: minSize, in: displayBounds)
    }

    public static func initialSwiftUIPlacementForActiveScreen(
        defaults: UserDefaults = .standard,
        storageKey: String = storageKey,
        minSize: NSSize = minSize,
        defaultSize: NSSize = defaultSize,
        fallbackDisplayBounds: CGRect
    ) -> CGRect {
        let saved = initialSize(defaults: defaults, storageKey: storageKey, minSize: minSize, defaultSize: defaultSize)
        let screen = NSApp?.mainWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        if let screen, let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height {
            let appKitRect = centeredFrame(size: saved, minSize: minSize, in: screen.visibleFrame)
            return WindowFramePersistence.swiftUIPlacementRect(
                fromAppKitFrame: appKitRect,
                primaryScreenHeight: primaryHeight
            )
        }
        return centeredFrame(size: saved, minSize: minSize, in: fallbackDisplayBounds)
    }

    public static func centeredFrame(
        size: NSSize,
        minSize: NSSize = minSize,
        in visibleFrame: NSRect
    ) -> NSRect {
        let clampedW = visibleFrame.width < minSize.width
            ? visibleFrame.width
            : min(max(size.width, minSize.width), visibleFrame.width)
        let clampedH = visibleFrame.height < minSize.height
            ? visibleFrame.height
            : min(max(size.height, minSize.height), visibleFrame.height)
        let rawX = floor(visibleFrame.midX - clampedW / 2)
        let rawY = floor(visibleFrame.midY - clampedH / 2)
        let x = min(max(rawX, visibleFrame.minX), visibleFrame.maxX - clampedW)
        let y = min(max(rawY, visibleFrame.minY), visibleFrame.maxY - clampedH)
        return NSRect(x: x, y: y, width: clampedW, height: clampedH)
    }

    public func attach(to window: NSWindow, visibleFrameOverride: NSRect? = nil) {
        if attachedWindow === window {
            configureResizable(window)
            if needsRecenterOnShow {
                applyCenteredSavedSize(to: window, visibleFrameOverride: visibleFrameOverride)
            }
            return
        }
        detach()
        attachedWindow = window
        configureResizable(window)

        let center = NotificationCenter.default
        let resizeHandler: @Sendable (Notification) -> Void = { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let self, !self.isRestoring else { return }
                    self.userResizedSinceApply = true
                    self.saveCurrentSize()
                }
            } else {
                Task { @MainActor [weak self] in
                    guard let self, !self.isRestoring else { return }
                    self.userResizedSinceApply = true
                    self.saveCurrentSize()
                }
            }
        }
        let closeHandler: @Sendable (Notification) -> Void = { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.saveCurrentSize()
                    self.needsRecenterOnShow = true
                }
            } else {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.saveCurrentSize()
                    self.needsRecenterOnShow = true
                }
            }
        }
        observers = [
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil, using: resizeHandler),
            center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: nil, using: resizeHandler),
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil, using: closeHandler),
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil, using: resizeHandler)
        ]

        applyCenteredSavedSize(to: window, visibleFrameOverride: visibleFrameOverride)
    }

    public func prepareForReappear(visibleFrameOverride: NSRect? = nil) {
        guard let window = attachedWindow else { return }
        configureResizable(window)
        if needsRecenterOnShow {
            applyCenteredSavedSize(to: window, visibleFrameOverride: visibleFrameOverride)
        }
    }

    public func applyCenteredSavedSize(to window: NSWindow, visibleFrameOverride: NSRect? = nil) {
        needsRecenterOnShow = false
        userResizedSinceApply = false
        restoreGeneration &+= 1
        let gen = restoreGeneration
        let visible = visibleFrameOverride ?? preferredVisibleFrame(for: window)
        let saved = loadSavedSize() ?? defaultSize
        let target = Self.centeredFrame(size: saved, minSize: minSize, in: visible)

        isRestoring = true
        if !framesEqual(window.frame, target) {
            window.setFrame(target, display: window.isVisible)
        }
        isRestoring = false

        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window,
                  self.restoreGeneration == gen,
                  !self.userResizedSinceApply,
                  !self.needsRecenterOnShow else { return }
            self.isRestoring = true
            self.configureResizable(window)
            if !self.framesEqual(window.frame, target) {
                window.setFrame(target, display: window.isVisible)
            }
            self.isRestoring = false
        }
    }

    public func saveCurrentSize() {
        guard !isRestoring, let window = attachedWindow else { return }
        guard !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
        let size = window.frame.size
        guard size.width >= minSize.width - 1, size.height >= minSize.height - 1 else { return }
        let clamped = NSSize(width: max(minSize.width, size.width), height: max(minSize.height, size.height))
        if let data = try? JSONEncoder().encode(SettingsWindowSizeRecord(size: clamped)) {
            defaults.set(data, forKey: storageKey)
        }
    }

    public func loadSavedSize() -> NSSize? {
        guard let data = defaults.data(forKey: storageKey),
              let record = try? JSONDecoder().decode(SettingsWindowSizeRecord.self, from: data) else {
            return nil
        }
        return record.size
    }

    public func detach() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        attachedWindow = nil
    }

    private func configureResizable(_ window: NSWindow) {
        if !window.styleMask.contains(.resizable) {
            window.styleMask.insert(.resizable)
        }
        window.minSize = minSize
        window.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    }

    private func preferredVisibleFrame(for window: NSWindow) -> NSRect {
        let screen = NSApp?.mainWindow?.screen ?? window.screen ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func framesEqual(_ lhs: NSRect, _ rhs: NSRect) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) <= 1 &&
        abs(lhs.origin.y - rhs.origin.y) <= 1 &&
        abs(lhs.size.width - rhs.size.width) <= 1 &&
        abs(lhs.size.height - rhs.size.height) <= 1
    }
}

/// Подключает `SettingsWindowPersistence` к `NSWindow` настроек при первом появлении view.
public struct SettingsWindowBridge: NSViewRepresentable {
    public let persistence: SettingsWindowPersistence

    public init(persistence: SettingsWindowPersistence) {
        self.persistence = persistence
    }

    public func makeNSView(context: Context) -> BridgeView { BridgeView(persistence: persistence) }
    public func updateNSView(_ nsView: BridgeView, context: Context) { nsView.persistence = persistence }

    @MainActor
    public final class BridgeView: NSView {
        var persistence: SettingsWindowPersistence
        init(persistence: SettingsWindowPersistence) {
            self.persistence = persistence
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            persistence.attach(to: window)
        }
    }
}
