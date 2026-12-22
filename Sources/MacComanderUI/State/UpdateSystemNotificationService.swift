import AppKit
import CoreModels
import Foundation
import os
@preconcurrency import UserNotifications

/// Действие пользователя при взаимодействии с системным пуш-уведомлением об обновлении.
public enum UpdateNotificationInteraction: Equatable, Sendable {
    case openUpdates
    case installRelease
}

/// Контракт доставки системных пуш-уведомлений macOS и бейджа Dock.
public protocol UpdateSystemNotificationManaging: Sendable {
    func authorizationStatus() async -> SystemNotificationPermissionStatus
    func requestAuthorization() async -> SystemNotificationPermissionStatus
    func deliverUpdateNotification(release: AppReleaseInfo) async
    func deliverTestNotification() async -> Bool
    func setDockBadge(_ label: String?) async
    func openSystemNotificationSettings() async
    func setInteractionHandler(_ handler: @escaping @Sendable (UpdateNotificationInteraction) -> Void)
}

/// Контракт системного фонового планировщика проверок (для свёрнутого приложения).
public protocol UpdateBackgroundScheduling: Sendable {
    func schedule(interval: TimeInterval, handler: @escaping @Sendable () async -> Void)
    func invalidate()
}

/// Реализация системных уведомлений macOS через `UNUserNotificationCenter` с безопасной защитой вне `.app`.
public final class MacOSUpdateNotificationService: NSObject, UpdateSystemNotificationManaging, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private static let categoryID = "MACCOMANDER_UPDATE"
    private static let installActionID = "INSTALL_UPDATE"
    private static let openActionID = "OPEN_UPDATES"
    private static let updateRequestID = "com.maccomander.app.update-available"
    private static let testRequestID = "com.maccomander.app.update-test"

    private let handlerLock = OSAllocatedUnfairLock<(@Sendable (UpdateNotificationInteraction) -> Void)?>(initialState: nil)
    private let delegateConfigured = OSAllocatedUnfairLock<Bool>(initialState: false)

    public static var isRunningInsideAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public override init() {
        super.init()
    }

    public func setInteractionHandler(_ handler: @escaping @Sendable (UpdateNotificationInteraction) -> Void) {
        handlerLock.withLock { $0 = handler }
        configureCenterIfPossible()
    }

    public func authorizationStatus() async -> SystemNotificationPermissionStatus {
        guard Self.isRunningInsideAppBundle else { return .unavailable }
        configureCenterIfPossible()
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .unavailable
        }
    }

    public func requestAuthorization() async -> SystemNotificationPermissionStatus {
        guard Self.isRunningInsideAppBundle else { return .unavailable }
        configureCenterIfPossible()
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return await authorizationStatus()
    }

    public func deliverUpdateNotification(release: AppReleaseInfo) async {
        guard Self.isRunningInsideAppBundle else { return }
        configureCenterIfPossible()
        let content = UNMutableNotificationContent()
        content.title = L10n.f("update.push.title", "Доступен MacComander v%@", release.version.description)
        content.body = release.name.isEmpty
            ? L10n.t("update.push.body_default", "Нажмите, чтобы открыть раздел обновлений или установить новую версию.")
            : L10n.f("update.push.body_named", "%@ — нажмите, чтобы обновить приложение.", release.name)
        content.sound = .default
        content.categoryIdentifier = Self.categoryID

        let request = UNNotificationRequest(identifier: Self.updateRequestID, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    public func deliverTestNotification() async -> Bool {
        guard Self.isRunningInsideAppBundle else { return false }
        let status = await authorizationStatus()
        guard status == .authorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = L10n.t("update.push.test_title", "MacComander: уведомления работают")
        content.body = L10n.t("update.push.test_body", "Вы будете получать системные уведомления о новых версиях даже при свёрнутом окне.")
        content.sound = .default
        content.categoryIdentifier = Self.categoryID
        let request = UNNotificationRequest(identifier: Self.testRequestID, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    public func setDockBadge(_ label: String?) async {
        guard Self.isRunningInsideAppBundle else { return }
        await MainActor.run {
            NSApp.dockTile.badgeLabel = label
        }
    }

    public func openSystemNotificationSettings() async {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }
        await MainActor.run {
            _ = NSWorkspace.shared.open(url)
        }
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionID = response.actionIdentifier
        let interaction: UpdateNotificationInteraction = actionID == Self.installActionID
            ? .installRelease
            : .openUpdates
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.canBecomeMain {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            }
        }
        let handler = handlerLock.withLock { $0 }
        handler?(interaction)
    }

    private func configureCenterIfPossible() {
        guard Self.isRunningInsideAppBundle else { return }
        let alreadyConfigured = delegateConfigured.withLock { configured -> Bool in
            if configured { return true }
            configured = true
            return false
        }
        guard !alreadyConfigured else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let installAction = UNNotificationAction(
            identifier: Self.installActionID,
            title: L10n.t("settings.themes.install", "Установить"),
            options: [.foreground]
        )
        let openAction = UNNotificationAction(
            identifier: Self.openActionID,
            title: L10n.t("ctx.open", "Открыть"),
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [installAction, openAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }
}

private struct BackgroundActivityToken: @unchecked Sendable {
    let raw: NSObjectProtocol
}

/// Фоновый планировщик проверок обновлений через `NSBackgroundActivityScheduler` (пробуждение из App Nap).
public final class MacOSBackgroundUpdateScheduler: UpdateBackgroundScheduling, @unchecked Sendable {
    private static let activityIdentifier = "com.maccomander.app.update-check"

    private let lock = NSLock()
    private var scheduler: NSBackgroundActivityScheduler?
    private var scheduledInterval: TimeInterval = 0

    public init() {}

    public func schedule(interval: TimeInterval, handler: @escaping @Sendable () async -> Void) {
        let normalizedInterval = max(60, interval)
        lock.lock()
        if scheduler != nil, abs(scheduledInterval - normalizedInterval) < 1 {
            lock.unlock()
            return
        }
        scheduler?.invalidate()
        let activity = NSBackgroundActivityScheduler(identifier: Self.activityIdentifier)
        activity.repeats = true
        activity.interval = normalizedInterval
        activity.tolerance = min(300, max(30, normalizedInterval * 0.1))
        activity.qualityOfService = .utility
        scheduler = activity
        scheduledInterval = normalizedInterval
        lock.unlock()

        activity.schedule { completion in
            Task {
                let token = BackgroundActivityToken(
                    raw: ProcessInfo.processInfo.beginActivity(
                        options: .background,
                        reason: "MacComander Update Check"
                    )
                )
                defer { ProcessInfo.processInfo.endActivity(token.raw) }
                await handler()
                completion(.finished)
            }
        }
    }

    public func invalidate() {
        lock.lock()
        let current = scheduler
        scheduler = nil
        scheduledInterval = 0
        lock.unlock()
        current?.invalidate()
    }
}
