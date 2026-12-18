import Foundation

extension AppUpdateCoordinator {
    private static let lastSeenVersionKey = "com.maccomander.updater.lastSeenVersion"
    private static let pendingPostUpdateFDACheckKey = "com.maccomander.fda.pendingPostUpdateCheck"
    private static let lastAutoOpenedFDAVersionKey = "com.maccomander.fda.lastAutoOpenedVersion"

    /// Проверяет, не сбросила ли macOS «Полный доступ к диску» после обновления версии приложения.
    public func verifyFullDiskAccessOnLaunch() {
        let status = fdaManager.checkStatus()
        fullDiskAccessStatus = status

        let currentVer = currentVersion.description
        let previousVer = defaults.string(forKey: Self.lastSeenVersionKey)
        let versionChanged = previousVer != nil && previousVer != currentVer
        let pendingCheck = defaults.bool(forKey: Self.pendingPostUpdateFDACheckKey)
        let previouslyGranted = defaults.bool(forKey: FullDiskAccessService.previouslyGrantedKey)
        defaults.set(currentVer, forKey: Self.lastSeenVersionKey)

        if status == .granted {
            defaults.set(true, forKey: FullDiskAccessService.previouslyGrantedKey)
            defaults.set(false, forKey: Self.pendingPostUpdateFDACheckKey)
            isFullDiskAccessResetBannerVisible = false
            return
        }

        guard previouslyGranted || pendingCheck else {
            isFullDiskAccessResetBannerVisible = false
            return
        }

        isFullDiskAccessResetBannerVisible = true
        let alreadyAutoOpenedForCurrent = defaults.string(forKey: Self.lastAutoOpenedFDAVersionKey) == currentVer
        if (versionChanged || pendingCheck) && isRunningInAppBundleProvider() && !alreadyAutoOpenedForCurrent {
            defaults.set(currentVer, forKey: Self.lastAutoOpenedFDAVersionKey)
            defaults.set(false, forKey: Self.pendingPostUpdateFDACheckKey)
            _ = fdaManager.resetSystemPermissionEntry()
            _ = fdaManager.openSystemSettings()
        }
    }

    /// Перепроверяет статус FDA (например, при возврате пользователя из Системных настроек).
    public func refreshFullDiskAccessStatus() {
        let status = fdaManager.checkStatus()
        fullDiskAccessStatus = status
        if status == .granted {
            defaults.set(true, forKey: FullDiskAccessService.previouslyGrantedKey)
            defaults.set(false, forKey: Self.pendingPostUpdateFDACheckKey)
            isFullDiskAccessResetBannerVisible = false
        }
    }

    /// Сбрасывает устаревшую TCC-запись и открывает Системные настройки для повторной выдачи FDA.
    public func resetAndOpenFullDiskAccessSettings() {
        _ = fdaManager.resetSystemPermissionEntry()
        _ = fdaManager.openSystemSettings()
        refreshFullDiskAccessStatus()
    }

    /// Показывает текущий бандл `MacComander.app` в Finder для перетаскивания в список FDA.
    public func revealAppInFinderForFDA() {
        fdaManager.revealAppInFinder()
    }

    /// Скрывает баннер восстановления FDA до следующего обнаружения сброса.
    public func dismissFullDiskAccessResetBanner() {
        isFullDiskAccessResetBannerVisible = false
    }

    /// Фиксирует перед установкой обновления, что у пользователя уже был выдан FDA.
    func markPendingFDACheckBeforeInstallIfGranted() {
        guard fdaManager.checkStatus() == .granted else { return }
        defaults.set(true, forKey: FullDiskAccessService.previouslyGrantedKey)
        defaults.set(true, forKey: Self.pendingPostUpdateFDACheckKey)
    }
}
