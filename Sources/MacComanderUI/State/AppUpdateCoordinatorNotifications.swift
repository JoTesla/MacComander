import AppKit
import CoreModels
import Foundation

extension AppUpdateCoordinator {
    @MainActor
    public static func defaultIsAppWindowVisibleAndActive() -> Bool {
        NSApp.isActive && NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized }
    }

    func configureNotificationInteractions() {
        notificationService.setInteractionHandler { [weak self] interaction in
            Task { @MainActor [weak self] in
                self?.handleNotificationInteraction(interaction)
            }
        }
    }

    func installLifecycleObservers() {
        guard lifecycleObservers.isEmpty else { return }
        let didBecomeActive = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppDidBecomeActive()
            }
        }
        let didWake = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemDidWake()
            }
        }
        lifecycleObservers = [didBecomeActive, didWake]
    }

    func syncBackgroundScheduler() {
        guard let settings,
              settings.updateNotificationDelivery == .systemPush,
              settings.updateInstallMode == .automatic || settings.showUpdateNotifications else {
            backgroundScheduler.invalidate()
            return
        }
        let interval = settings.updateCheckInterval.timeInterval
        backgroundScheduler.schedule(interval: interval) { [weak self] in
            await MainActor.run {
                guard let self else { return }
                Task { @MainActor in
                    await self.checkForUpdates(userInitiated: false)
                }
            }
        }
    }

    public func verifySystemNotificationPermissionOnLaunch() async {
        let status = await notificationService.authorizationStatus()
        notificationPermissionStatus = status
        guard let settings,
              settings.updateNotificationDelivery == .systemPush,
              settings.updateInstallMode == .automatic || settings.showUpdateNotifications else {
            isNotificationResetBannerVisible = false
            return
        }
        isNotificationResetBannerVisible = (status == .notDetermined || status == .denied)
    }

    public func refreshNotificationPermissionStatus() async {
        let status = await notificationService.authorizationStatus()
        notificationPermissionStatus = status
        if status == .authorized || settings?.updateNotificationDelivery != .systemPush {
            isNotificationResetBannerVisible = false
        }
    }

    public func handleNotificationDeliveryChanged() {
        syncBackgroundScheduler()
        guard let settings else { return }
        if settings.updateNotificationDelivery == .systemPush {
            Task { [weak self] in
                guard let self else { return }
                var status = await self.notificationService.authorizationStatus()
                if status == .notDetermined {
                    status = await self.notificationService.requestAuthorization()
                }
                self.notificationPermissionStatus = status
                if status == .authorized {
                    self.isNotificationResetBannerVisible = false
                }
            }
        } else {
            isNotificationResetBannerVisible = false
            testPushStatusMessage = nil
            Task { [notificationService] in
                await notificationService.setDockBadge(nil)
            }
        }
    }

    public func requestSystemNotificationPermissionAgain() async {
        let current = await notificationService.authorizationStatus()
        if current == .denied || current == .unavailable {
            await notificationService.openSystemNotificationSettings()
            return
        }
        let updated = await notificationService.requestAuthorization()
        notificationPermissionStatus = updated
        if updated == .authorized {
            isNotificationResetBannerVisible = false
        } else if updated == .denied {
            isNotificationResetBannerVisible = true
        }
    }

    public func dismissNotificationResetBanner() {
        isNotificationResetBannerVisible = false
    }

    public func openSystemNotificationSettings() {
        Task { [notificationService] in
            await notificationService.openSystemNotificationSettings()
        }
    }

    public func sendTestPushNotification() async {
        let sent = await notificationService.deliverTestNotification()
        testPushStatusMessage = sent
            ? L10n.t("update.push.test_sent", "Тестовое уведомление отправлено")
            : L10n.t("update.push.test_failed", "Не удалось отправить пуш — проверьте разрешение в macOS")
    }

    public func handleAppDidBecomeActive() {
        Task { [weak self] in
            await self?.performAppDidBecomeActive()
        }
    }

    func performAppDidBecomeActive() async {
        await notificationService.setDockBadge(nil)
        await refreshNotificationPermissionStatus()
        refreshFullDiskAccessStatus()
        await checkInstallLocationAndMountedDMGOnLaunch()
        if isCheckOverdue() {
            await checkForUpdates(userInitiated: false)
        }
    }

    public func handleSystemDidWake() {
        Task { [weak self] in
            await self?.performSystemDidWake()
        }
    }

    func performSystemDidWake() async {
        guard isCheckOverdue() else { return }
        await checkForUpdates(userInitiated: false)
    }

    func deliverSystemPushIfNeeded(for release: AppReleaseInfo) async {
        guard let settings,
              settings.updateNotificationDelivery == .systemPush,
              settings.updateInstallMode == .automatic || settings.showUpdateNotifications else {
            return
        }
        let status = await notificationService.authorizationStatus()
        notificationPermissionStatus = status
        guard status == .authorized else {
            if status == .notDetermined || status == .denied {
                isNotificationResetBannerVisible = true
            }
            return
        }
        isNotificationResetBannerVisible = false
        guard !isAppActiveProvider(), lastPushedVersion != release.version else { return }
        lastPushedVersion = release.version
        await notificationService.deliverUpdateNotification(release: release)
        await notificationService.setDockBadge("1")
    }

    func handleNotificationInteraction(_ interaction: UpdateNotificationInteraction) {
        Task { [notificationService] in
            await notificationService.setDockBadge(nil)
        }
        switch interaction {
        case .openUpdates:
            onRequestOpenUpdatesSettings?()
        case .installRelease:
            if availableRelease != nil {
                installAvailableUpdate()
            } else {
                onRequestOpenUpdatesSettings?()
            }
        }
    }

    private func isCheckOverdue() -> Bool {
        guard let settings else { return false }
        guard let lastCheckedAt else { return true }
        return nowProvider().timeIntervalSince(lastCheckedAt) >= settings.updateCheckInterval.timeInterval
    }
}
