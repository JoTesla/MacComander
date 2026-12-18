import CoreModels
import Darwin
import Foundation

extension AppUpdateCoordinator {
    private static let lastSeenVersionKey = "com.maccomander.updater.lastSeenVersion"
    private static let lastSeenExecutableStampKey = "com.maccomander.updater.lastSeenExecutableStamp"
    private static let pendingPostUpdateFDACheckKey = "com.maccomander.fda.pendingPostUpdateCheck"
    private static let lastAutoOpenedFDAVersionKey = "com.maccomander.fda.lastAutoOpenedVersion"
    private static let lastAutoOpenedFDAStampKey = "com.maccomander.fda.lastAutoOpenedStamp"

    public nonisolated static func defaultExecutableStamp(version: SemanticVersion, bundle: Bundle = .main) -> String {
        guard let execPath = bundle.executableURL?.path else {
            return version.description
        }
        var st = Darwin.stat()
        guard Darwin.lstat(execPath, &st) == 0 else {
            return version.description
        }
        return "\(version.description)@\(st.st_mtimespec.tv_sec)"
    }

    /// Проверяет, не сбросила ли macOS «Полный доступ к диску» после обновления версии или переустановки бинарника.
    public func verifyFullDiskAccessOnLaunch() {
        let status = fdaManager.checkStatus()
        fullDiskAccessStatus = status

        let currentVer = currentVersion.description
        let currentStamp = executableStampProvider()
        let previousVer = defaults.string(forKey: Self.lastSeenVersionKey)
        let previousStamp = defaults.string(forKey: Self.lastSeenExecutableStampKey)
        let versionChanged = previousVer != nil && previousVer != currentVer
        let binaryChanged = previousStamp != nil && previousStamp != currentStamp
        let pendingCheck = defaults.bool(forKey: Self.pendingPostUpdateFDACheckKey)
        let previouslyGranted = defaults.bool(forKey: FullDiskAccessService.previouslyGrantedKey)
        defaults.set(currentVer, forKey: Self.lastSeenVersionKey)
        defaults.set(currentStamp, forKey: Self.lastSeenExecutableStampKey)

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
        let alreadyAutoOpened = defaults.string(forKey: Self.lastAutoOpenedFDAVersionKey) == currentVer
            && defaults.string(forKey: Self.lastAutoOpenedFDAStampKey) == currentStamp
        if (versionChanged || binaryChanged || pendingCheck) && isRunningInAppBundleProvider() && !alreadyAutoOpened {
            defaults.set(currentVer, forKey: Self.lastAutoOpenedFDAVersionKey)
            defaults.set(currentStamp, forKey: Self.lastAutoOpenedFDAStampKey)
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
