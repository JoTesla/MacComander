import AppKit
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Window Frame Persistence Tests")
struct WindowFramePersistenceTests {
    @Test("WindowFramePersistence: сохраняет и восстанавливает размер и позицию окна между запусками")
    @MainActor
    func savesAndRestoresWindowFrameAcrossRestart() throws {
        let suiteName = "MC-WindowFrame-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let customFrame = NSRect(
            x: visible.minX + 32,
            y: visible.minY + 24,
            width: max(920, min(1180, visible.width - 64)),
            height: max(580, min(740, visible.height - 48))
        )

        let persistence1 = WindowFramePersistence(defaults: defaults, storageKey: "test.frame")
        let window1 = NSWindow(
            contentRect: NSRect(x: visible.minX, y: visible.minY, width: 900, height: 560),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        persistence1.attach(to: window1)
        window1.setFrame(customFrame, display: false)
        NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: window1)

        #expect(persistence1.loadSavedFrame() == customFrame)

        // Имитация нового запуска приложения: создаётся новое окно с дефолтным фреймом.
        let persistence2 = WindowFramePersistence(defaults: defaults, storageKey: "test.frame")
        let window2 = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        persistence2.attach(to: window2)

        #expect(window2.frame == customFrame)
        persistence1.detach()
        persistence2.detach()
    }

    @Test("WindowFramePersistence.clampedFrame: возвращает окно с отключённого монитора и сохраняет на активном втором экране")
    @MainActor
    func clampsOffscreenAndOversizedFrame() {
        let minSize = NSSize(width: 900, height: 560)
        let primaryScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let secondaryScreen = NSRect(x: 1440, y: 0, width: 1920, height: 1080)

        // 1. Окно было на отключённом мониторе (x = 3500) -> возвращается в пределы основного экрана.
        let disconnected = NSRect(x: 3500, y: 200, width: 1100, height: 700)
        let clampedOffscreen = WindowFramePersistence.clampedFrame(
            disconnected,
            minSize: minSize,
            availableVisibleFrames: [primaryScreen]
        )
        #expect(clampedOffscreen == NSRect(x: 340, y: 200, width: 1100, height: 700))

        // 2. Окно больше видимого экрана -> сжимается до экрана.
        let oversized = NSRect(x: -50, y: -30, width: 2200, height: 1400)
        let clampedOversized = WindowFramePersistence.clampedFrame(
            oversized,
            minSize: minSize,
            availableVisibleFrames: [primaryScreen]
        )
        #expect(clampedOversized == primaryScreen)

        // 3. Окно на втором активном мониторе остаётся на нём.
        let onSecondScreen = NSRect(x: 1600, y: 120, width: 1200, height: 760)
        let preserved = WindowFramePersistence.clampedFrame(
            onSecondScreen,
            minSize: minSize,
            availableVisibleFrames: [primaryScreen, secondaryScreen]
        )
        #expect(preserved == onSecondScreen)
    }

    @Test("WindowFramePersistence: сохраняет на willClose и прекращает запись после detach")
    @MainActor
    func persistsOnWillCloseAndStopsAfterDetach() {
        let suiteName = "MC-WindowClose-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let firstFrame = NSRect(x: visible.minX + 10, y: visible.minY + 10, width: 960, height: 610)
        let secondFrame = NSRect(x: visible.minX + 50, y: visible.minY + 40, width: 1050, height: 680)

        let persistence = WindowFramePersistence(defaults: defaults, storageKey: "test.frame")
        let window = NSWindow(
            contentRect: firstFrame,
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        persistence.attach(to: window)
        window.setFrame(firstFrame, display: false)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        #expect(persistence.loadSavedFrame() == firstFrame)

        persistence.detach()
        window.setFrame(secondFrame, display: false)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window)
        #expect(persistence.loadSavedFrame() == firstFrame)
    }

    @Test("WindowFramePersistence.swiftUIPlacementRect: переводит AppKit Y (снизу) в SwiftUI Y (сверху)")
    func convertsAppKitFrameToSwiftUIPlacementCoordinates() {
        let primaryHeight: CGFloat = 900

        // Окно под menu bar (minY = 275, height = 600 -> maxY = 875 -> top offset = 25).
        let topAligned = WindowFramePersistence.swiftUIPlacementRect(
            fromAppKitFrame: NSRect(x: 120, y: 275, width: 1000, height: 600),
            primaryScreenHeight: primaryHeight
        )
        #expect(topAligned == CGRect(x: 120, y: 25, width: 1000, height: 600))

        // Окно над Dock (minY = 70, height = 600 -> maxY = 670 -> top offset = 230).
        let dockAligned = WindowFramePersistence.swiftUIPlacementRect(
            fromAppKitFrame: NSRect(x: 120, y: 70, width: 1000, height: 600),
            primaryScreenHeight: primaryHeight
        )
        #expect(dockAligned == CGRect(x: 120, y: 230, width: 1000, height: 600))

        // Второй монитор выше основного (maxY = 1000 -> swiftUIY = -100).
        let secondaryTop = WindowFramePersistence.swiftUIPlacementRect(
            fromAppKitFrame: NSRect(x: 1600, y: 200, width: 1200, height: 800),
            primaryScreenHeight: primaryHeight
        )
        #expect(secondaryTop == CGRect(x: 1600, y: -100, width: 1200, height: 800))
    }

    @Test("WindowFramePersistence.initialSwiftUIPlacement: возвращает nil без данных и рассчитанный фрейм после сохранения")
    @MainActor
    func initialSwiftUIPlacementReadsSavedFrameAndReturnsNilWhenEmpty() throws {
        let suiteName = "MC-InitialPlacement-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fallback = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(
            WindowFramePersistence.initialSwiftUIPlacement(
                defaults: defaults,
                storageKey: "test.frame",
                fallbackDisplayBounds: fallback
            ) == nil
        )

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let savedFrame = NSRect(
            x: visible.minX + 40,
            y: visible.minY + 30,
            width: max(920, min(1140, visible.width - 80)),
            height: max(580, min(720, visible.height - 60))
        )
        let data = try JSONEncoder().encode(WindowFrameRecord(rect: savedFrame))
        defaults.set(data, forKey: "test.frame")

        let placement = try #require(
            WindowFramePersistence.initialSwiftUIPlacement(
                defaults: defaults,
                storageKey: "test.frame",
                fallbackDisplayBounds: fallback
            )
        )
        let primaryHeight = NSScreen.screens.first?.frame.height ?? fallback.height
        #expect(placement.width == savedFrame.width)
        #expect(placement.height == savedFrame.height)
        #expect(placement.minX == savedFrame.minX)
        #expect(placement.minY == primaryHeight - savedFrame.maxY)
    }

    @Test("WindowFramePersistence.framesApproximatelyEqual: проверяет допуск 2 pt")
    func framesApproximatelyEqualToleranceCheck() {
        let a = NSRect(x: 100, y: 200, width: 1100, height: 700)
        let withinTolerance = NSRect(x: 101.5, y: 198.5, width: 1101, height: 699)
        let outsideTolerance = NSRect(x: 105, y: 200, width: 1100, height: 700)

        #expect(WindowFramePersistence.framesApproximatelyEqual(a, withinTolerance))
        #expect(!WindowFramePersistence.framesApproximatelyEqual(a, outsideTolerance))
    }

    @Test("SettingsWindowPersistence: включает .resizable, сохраняет размер при закрытии и центрирует")
    @MainActor
    func settingsWindowResizablePersistenceAndCentering() async throws {
        let suite = "SettingsWindowTest-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let visible = NSRect(x: 100, y: 50, width: 1440, height: 900)
        let persistence = SettingsWindowPersistence(defaults: defaults, storageKey: "test.settings.size")

        // Окно без .resizable при создании должно получить .resizable, minSize и позицию по центру
        let window1 = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window1.isReleasedWhenClosed = false
        defer { window1.close() }

        persistence.attach(to: window1, visibleFrameOverride: visible)
        #expect(window1.styleMask.contains(.resizable))
        #expect(window1.minSize == SettingsWindowPersistence.minSize)
        #expect(window1.frame == SettingsWindowPersistence.centeredFrame(
            size: SettingsWindowPersistence.defaultSize, in: visible
        ))

        // Пользователь растянул окно пошире, сдвинул в угол и закрыл его
        let expanded = NSRect(x: visible.minX + 10, y: visible.minY + 10, width: 920, height: 640)
        window1.setFrame(expanded, display: false)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window1)
        try await Task.sleep(for: .milliseconds(30))

        #expect(persistence.loadSavedSize() == NSSize(width: 920, height: 640))
        #expect(SettingsWindowPersistence.initialSize(defaults: defaults, storageKey: "test.settings.size") == NSSize(width: 920, height: 640))

        // Повторное открытие в той же сессии возвращает размер 920x640 и центр экрана
        persistence.prepareForReappear(visibleFrameOverride: visible)
        let expectedCentered = SettingsWindowPersistence.centeredFrame(size: NSSize(width: 920, height: 640), in: visible)
        #expect(window1.frame == expectedCentered)
        persistence.detach()

        // Новый запуск с новым окном также открывает его с размером 920x640 и по центру
        let persistenceRestart = SettingsWindowPersistence(defaults: defaults, storageKey: "test.settings.size")
        let window2 = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window2.isReleasedWhenClosed = false
        defer { window2.close() }

        persistenceRestart.attach(to: window2, visibleFrameOverride: visible)
        #expect(window2.frame == expectedCentered)
        persistenceRestart.detach()
    }

    @Test("SettingsWindowPersistence.centeredFrame: кламп больше visibleFrame и не меньше minSize")
    @MainActor
    func settingsCenteredFrameClamping() {
        let smallScreen = NSRect(x: 0, y: 25, width: 800, height: 600)
        let oversized = SettingsWindowPersistence.centeredFrame(size: NSSize(width: 2000, height: 1500), in: smallScreen)
        #expect(oversized.size == smallScreen.size)
        #expect(oversized.origin == smallScreen.origin)

        let undersized = SettingsWindowPersistence.centeredFrame(size: NSSize(width: 300, height: 200), in: smallScreen)
        #expect(undersized.size == SettingsWindowPersistence.minSize)
        #expect(abs(undersized.midX - smallScreen.midX) <= 1)
        #expect(abs(undersized.midY - smallScreen.midY) <= 1)
    }

    @Test("SettingsWindowPersistence.initialSwiftUIPlacement: центр экрана для дефолта, сохранённого размера и клампа")
    @MainActor
    func settingsInitialSwiftUIPlacement() throws {
        let suite = "SettingsPlacement-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultRect = SettingsWindowPersistence.initialSwiftUIPlacement(
            defaults: defaults, storageKey: "test.settings.placement", displayBounds: bounds
        )
        #expect(defaultRect.size == SettingsWindowPersistence.defaultSize)
        #expect(abs(defaultRect.midX - bounds.midX) <= 1)
        #expect(abs(defaultRect.midY - bounds.midY) <= 1)

        let data = try JSONEncoder().encode(SettingsWindowSizeRecord(size: NSSize(width: 960, height: 680)))
        defaults.set(data, forKey: "test.settings.placement")
        let savedRect = SettingsWindowPersistence.initialSwiftUIPlacement(
            defaults: defaults, storageKey: "test.settings.placement", displayBounds: bounds
        )
        #expect(savedRect.size == CGSize(width: 960, height: 680))
        #expect(abs(savedRect.midX - bounds.midX) <= 1)
        #expect(abs(savedRect.midY - bounds.midY) <= 1)

        let compactBounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let clampedRect = SettingsWindowPersistence.initialSwiftUIPlacement(
            defaults: defaults, storageKey: "test.settings.placement", displayBounds: compactBounds
        )
        #expect(clampedRect.size == compactBounds.size)
        #expect(clampedRect.origin == compactBounds.origin)
    }
}
