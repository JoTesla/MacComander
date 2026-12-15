import AppKit
import Foundation

/// Сериализуемая геометрия главного окна приложения.
public struct WindowFrameRecord: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(rect: NSRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }

    public var rect: NSRect {
        NSRect(x: x, y: y, width: width, height: height)
    }
}

/// Сохраняет и восстанавливает размер и положение `NSWindow` в `UserDefaults` с проверкой границ экранов.
@MainActor
public final class WindowFramePersistence {
    nonisolated public static let mainWindowStorageKey = "com.maccomander.mainWindowFrame.v1"

    private let defaults: UserDefaults
    private let storageKey: String
    private let minSize: NSSize
    private weak var window: NSWindow?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    private var isRestoring = false

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = WindowFramePersistence.mainWindowStorageKey,
        minSize: NSSize = NSSize(width: 900, height: 560)
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.minSize = minSize
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Подключает наблюдателей окна и восстанавливает последнюю сохранённую геометрию.
    public func attach(to window: NSWindow) {
        if self.window === window { return }
        detach()
        self.window = window

        let windowEvents: [Notification.Name] = [
            NSWindow.didMoveNotification,
            NSWindow.didResizeNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.willCloseNotification
        ]
        for name in windowEvents {
            addObserver(forName: name, object: window)
        }
        addObserver(forName: NSApplication.willTerminateNotification, object: nil)

        if let saved = loadSavedFrame() {
            isRestoring = true
            let screens = Self.screenVisibleFrames(preferred: window.screen)
            let target = Self.clampedFrame(saved, minSize: minSize, availableVisibleFrames: screens)
            if !Self.framesApproximatelyEqual(window.frame, target) {
                window.setFrame(target, display: window.isVisible)
            }
            DispatchQueue.main.async { [weak self, weak window] in
                if let window, !Self.framesApproximatelyEqual(window.frame, target) {
                    window.setFrame(target, display: true)
                }
                self?.isRestoring = false
            }
        } else {
            isRestoring = false
        }
    }

    /// Отключает всех наблюдателей текущего окна.
    public func detach() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        window = nil
    }

    /// Сохраняет текущий фрейм привязанного окна в `UserDefaults`.
    public func saveCurrentFrame() {
        guard !isRestoring, let window else { return }
        guard !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
        let frame = window.frame
        guard frame.width >= minSize.width - 1, frame.height >= minSize.height - 1 else { return }
        let record = WindowFrameRecord(rect: frame)
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: storageKey)
        }
    }

    /// Читает сохранённый фрейм окна из `UserDefaults`.
    public func loadSavedFrame() -> NSRect? {
        Self.loadSavedFrame(defaults: defaults, storageKey: storageKey)
    }

    /// Читает сохранённый фрейм окна для заданного хранилища.
    nonisolated public static func loadSavedFrame(
        defaults: UserDefaults = .standard,
        storageKey: String = mainWindowStorageKey
    ) -> NSRect? {
        guard let data = defaults.data(forKey: storageKey),
              let record = try? JSONDecoder().decode(WindowFrameRecord.self, from: data) else {
            return nil
        }
        return record.rect
    }

    /// Переводит координаты AppKit (origin снизу слева) в координаты SwiftUI `WindowPlacement` (origin сверху слева).
    nonisolated public static func swiftUIPlacementRect(
        fromAppKitFrame appKitFrame: NSRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: appKitFrame.minX,
            y: primaryScreenHeight - appKitFrame.maxY,
            width: appKitFrame.width,
            height: appKitFrame.height
        )
    }

    /// Вычисляет начальную геометрию окна для `.defaultWindowPlacement` до показа окна на экране.
    nonisolated public static func initialSwiftUIPlacement(
        defaults: UserDefaults = .standard,
        storageKey: String = mainWindowStorageKey,
        minSize: NSSize = NSSize(width: 900, height: 560),
        fallbackDisplayBounds: CGRect
    ) -> CGRect? {
        guard let saved = loadSavedFrame(defaults: defaults, storageKey: storageKey) else {
            return nil
        }
        let screens: [NSRect]
        let primaryHeight: CGFloat
        if Thread.isMainThread {
            (screens, primaryHeight) = MainActor.assumeIsolated {
                let visible = screenVisibleFrames(preferred: nil)
                let height = NSScreen.screens.first?.frame.height ?? fallbackDisplayBounds.height
                return (visible, height)
            }
        } else {
            screens = []
            primaryHeight = fallbackDisplayBounds.height
        }
        let clamped = clampedFrame(saved, minSize: minSize, availableVisibleFrames: screens)
        return swiftUIPlacementRect(fromAppKitFrame: clamped, primaryScreenHeight: primaryHeight)
    }

    /// Сравнивает два фрейма с допуском на округление точек SwiftUI/AppKit.
    nonisolated public static func framesApproximatelyEqual(
        _ a: NSRect,
        _ b: NSRect,
        tolerance: CGFloat = 2.0
    ) -> Bool {
        abs(a.minX - b.minX) <= tolerance
            && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }

    /// Ограничивает фрейм минимальным размером и видимыми границами активных экранов macOS.
    nonisolated public static func clampedFrame(
        _ saved: NSRect,
        minSize: NSSize,
        availableVisibleFrames: [NSRect]
    ) -> NSRect {
        let desiredWidth = max(minSize.width, saved.width)
        let desiredHeight = max(minSize.height, saved.height)
        guard let fallback = availableVisibleFrames.first else {
            return NSRect(x: saved.origin.x, y: saved.origin.y, width: desiredWidth, height: desiredHeight)
        }

        var targetVisible = fallback
        var maxArea: CGFloat = 0
        for visible in availableVisibleFrames {
            let overlap = saved.intersection(visible)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > maxArea {
                maxArea = area
                targetVisible = visible
            }
        }

        let clampedWidth = min(desiredWidth, targetVisible.width)
        let clampedHeight = min(desiredHeight, targetVisible.height)
        let clampedX = min(max(saved.origin.x, targetVisible.minX), targetVisible.maxX - clampedWidth)
        let clampedY = min(max(saved.origin.y, targetVisible.minY), targetVisible.maxY - clampedHeight)
        return NSRect(x: clampedX, y: clampedY, width: clampedWidth, height: clampedHeight)
    }

    private func addObserver(forName name: Notification.Name, object: Any?) {
        let token = NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.saveCurrentFrame() }
            } else {
                Task { @MainActor [weak self] in self?.saveCurrentFrame() }
            }
        }
        observers.append(token)
    }

    private static func screenVisibleFrames(preferred: NSScreen?) -> [NSRect] {
        var frames = NSScreen.screens.map(\.visibleFrame)
        if let primary = preferred ?? NSScreen.main {
            let primaryFrame = primary.visibleFrame
            frames.removeAll { $0 == primaryFrame }
            frames.insert(primaryFrame, at: 0)
        }
        return frames
    }
}
