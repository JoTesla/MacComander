import Foundation

extension AppUpdateCoordinator {
    private static let dismissedMoveToAppsVersionKey = "com.maccomander.install.dismissedMoveToAppsVersion"
    private static let dismissedDMGPathKey = "com.maccomander.install.dismissedDMGPath"

    /// Проверяет расположение бандла: при запуске с DMG предлагает перенос в «Программы», иначе предлагает убрать DMG.
    public func checkInstallLocationAndMountedDMGOnLaunch() async {
        let currentVer = currentVersion.description
        if installCleanupService.isRunningFromDiskImageOrTranslocation() {
            let dismissedVer = defaults.string(forKey: Self.dismissedMoveToAppsVersionKey)
            isMoveToApplicationsPromptVisible = dismissedVer != currentVer
            pendingDMGCleanupImage = nil
            return
        }

        isMoveToApplicationsPromptVisible = false
        guard installCleanupService.isInstalledInApplications() else {
            pendingDMGCleanupImage = nil
            return
        }
        guard let mounted = await installCleanupService.detectMountedInstallerDMG() else {
            pendingDMGCleanupImage = nil
            defaults.removeObject(forKey: Self.dismissedDMGPathKey)
            return
        }

        let dismissedPath = defaults.string(forKey: Self.dismissedDMGPathKey)
        if dismissedPath != mounted.imagePath.path {
            pendingDMGCleanupImage = mounted
        }
    }

    /// Переносит приложение из DMG/AppTranslocation в «Программы» и перезапускает его оттуда.
    public func confirmMoveToApplications() async {
        installCleanupErrorMessage = nil
        isMoveToApplicationsPromptVisible = false
        do {
            try await installCleanupService.moveCurrentAppToApplicationsAndRelaunch()
            onTerminateApp()
        } catch {
            installCleanupErrorMessage = error.localizedDescription
        }
    }

    /// Скрывает предложение переноса в «Программы» для текущей версии.
    public func dismissMoveToApplicationsPrompt() {
        defaults.set(currentVersion.description, forKey: Self.dismissedMoveToAppsVersionKey)
        isMoveToApplicationsPromptVisible = false
    }

    /// Извлекает образ DMG и при `trashFile == true` отправляет установщик в Корзину.
    public func ejectAndTrashInstallerDMG(trashFile: Bool) async {
        guard let image = pendingDMGCleanupImage else { return }
        installCleanupErrorMessage = nil
        pendingDMGCleanupImage = nil
        do {
            try await installCleanupService.ejectMountedImage(image)
            if trashFile {
                try await installCleanupService.trashInstallerFile(image.imagePath)
            } else {
                defaults.set(image.imagePath.path, forKey: Self.dismissedDMGPathKey)
            }
        } catch {
            installCleanupErrorMessage = error.localizedDescription
        }
    }

    /// Скрывает предложение очистки для данного DMG.
    public func dismissDMGCleanupPrompt() {
        if let path = pendingDMGCleanupImage?.imagePath.path {
            defaults.set(path, forKey: Self.dismissedDMGPathKey)
        }
        pendingDMGCleanupImage = nil
    }

    /// Закрывает сообщение об ошибке установки/очистки.
    public func dismissInstallCleanupError() {
        installCleanupErrorMessage = nil
    }
}
