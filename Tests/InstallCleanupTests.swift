import CoreModels
import Foundation
@testable import MacComanderUI
import os
import Testing

private final class MockInstallCleanupService: AppInstallCleanupManaging, @unchecked Sendable {
    struct State: Sendable {
        var runningFromDMG = false
        var installedInApps = true
        var mountedDMG: MountedInstallerImage?
        var ejectCalls: [MountedInstallerImage] = []
        var trashedURLs: [URL] = []
        var moveCalls = 0
        var errorToThrow: String?
    }

    let state: OSAllocatedUnfairLock<State>

    init(
        runningFromDMG: Bool = false,
        installedInApps: Bool = true,
        mountedDMG: MountedInstallerImage? = nil
    ) {
        self.state = OSAllocatedUnfairLock(
            initialState: State(runningFromDMG: runningFromDMG, installedInApps: installedInApps, mountedDMG: mountedDMG)
        )
    }

    func isRunningFromDiskImageOrTranslocation() -> Bool { state.withLock { $0.runningFromDMG } }
    func isInstalledInApplications() -> Bool { state.withLock { $0.installedInApps } }
    func detectMountedInstallerDMG() async -> MountedInstallerImage? { state.withLock { $0.mountedDMG } }

    func ejectMountedImage(_ image: MountedInstallerImage) async throws {
        if let msg = state.withLock({ $0.errorToThrow }) {
            throw VFSError.ioError(msg)
        }
        state.withLock { $0.ejectCalls.append(image) }
    }

    func trashInstallerFile(_ fileURL: URL) async throws {
        if let msg = state.withLock({ $0.errorToThrow }) {
            throw VFSError.ioError(msg)
        }
        state.withLock { $0.trashedURLs.append(fileURL) }
    }

    func moveCurrentAppToApplicationsAndRelaunch() async throws {
        if let msg = state.withLock({ $0.errorToThrow }) {
            throw VFSError.ioError(msg)
        }
        state.withLock { $0.moveCalls += 1 }
    }
}

private final class StubScheduler: UpdateBackgroundScheduling {
    func schedule(interval: TimeInterval, handler: @escaping @Sendable () async -> Void) {}
    func invalidate() {}
}

@Suite("Install Cleanup and Move Tests")
struct InstallCleanupTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "MacComanderInstallCleanup-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test("parseMountedMacComanderImages принимает MacComander*.dmg из любых пользовательских папок и отсекает сторонние и системные")
    func parsesHdiutilPlistSafely() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let downloads = home.appendingPathComponent("Downloads")
        let desktop = home.appendingPathComponent("Desktop")
        let customInstallers = home.appendingPathComponent("Documents/Installers")
        let downloadsDMG = downloads.appendingPathComponent("MacComander.dmg").resolvingSymlinksInPath().path
        let desktopDMG = desktop.appendingPathComponent("MacComander-1.3.3.dmg").resolvingSymlinksInPath().path
        let customDMG = customInstallers.appendingPathComponent("MacComander-Custom.dmg").resolvingSymlinksInPath().path
        let distDMG = "/Users/jake/Projects/MacComander/dist/MacComander.dmg"

        let plist: [String: Any] = [
            "images": [
                [
                    "image-path": downloadsDMG,
                    "system-entities": [["mount-point": "/Volumes/MacComander"]]
                ],
                [
                    "image-path": desktopDMG,
                    "system-entities": [["mount-point": "/Volumes/MacComander 1"]]
                ],
                [
                    "image-path": customDMG,
                    "system-entities": [["mount-point": "/Volumes/MacComander 2"]]
                ],
                [
                    "image-path": distDMG,
                    "system-entities": [["mount-point": "/Volumes/MacComander Build"]]
                ],
                [
                    "image-path": "/System/Library/CoreServices/MacComander.dmg",
                    "system-entities": [["mount-point": "/Volumes/MacComander System"]]
                ],
                [
                    "image-path": "/Applications/MacComander.dmg",
                    "system-entities": [["mount-point": "/Volumes/MacComander Apps"]]
                ],
                [
                    "image-path": downloads.appendingPathComponent("OtherApp.dmg").path,
                    "system-entities": [["mount-point": "/Volumes/OtherApp"]]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)

        let parsedAll = MacOSAppInstallCleanupService.parseMountedMacComanderImages(from: data)
        #expect(parsedAll.count == 4)
        #expect(parsedAll.map(\.imagePath.lastPathComponent) == [
            "MacComander.dmg",
            "MacComander-1.3.3.dmg",
            "MacComander-Custom.dmg",
            "MacComander.dmg"
        ])

        let parsedFiltered = MacOSAppInstallCleanupService.parseMountedMacComanderImages(
            from: data,
            allowedDirectories: [downloads, desktop]
        )
        #expect(parsedFiltered.count == 2)
        #expect(parsedFiltered[0].mountPoint.path == "/Volumes/MacComander")
        #expect(parsedFiltered[1].imagePath.lastPathComponent == "MacComander-1.3.3.dmg")
    }

    @Test("shouldOfferMoveToApplications и isApplicationsBundle корректно классифицируют пути")
    func bundlePathClassification() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        #expect(MacOSAppInstallCleanupService.shouldOfferMoveToApplications(
            bundleURL: URL(fileURLWithPath: "/Volumes/MacComander/MacComander.app"),
            homeDirectory: home
        ))
        #expect(MacOSAppInstallCleanupService.shouldOfferMoveToApplications(
            bundleURL: URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/UUID/d/MacComander.app"),
            homeDirectory: home
        ))
        #expect(!MacOSAppInstallCleanupService.shouldOfferMoveToApplications(
            bundleURL: URL(fileURLWithPath: "/Applications/MacComander.app"),
            homeDirectory: home
        ))
        #expect(!MacOSAppInstallCleanupService.shouldOfferMoveToApplications(
            bundleURL: URL(fileURLWithPath: "/Users/jake/Projects/MacComander/dist/MacComander.app"),
            homeDirectory: home
        ))
        #expect(MacOSAppInstallCleanupService.isApplicationsBundle(
            bundleURL: URL(fileURLWithPath: "/Applications/MacComander.app"),
            homeDirectory: home
        ))
        #expect(MacOSAppInstallCleanupService.isApplicationsBundle(
            bundleURL: URL(fileURLWithPath: "/Users/tester/Applications/MacComander.app"),
            homeDirectory: home
        ))
    }

    @Test("При запуске из DMG предлагается перенос в «Программы» и выполняется перезапуск")
    @MainActor
    func runningFromDMGOffersMoveToApplications() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = MountedInstallerImage(
            imagePath: URL(fileURLWithPath: "/Users/tester/Downloads/MacComander.dmg"),
            mountPoint: URL(fileURLWithPath: "/Volumes/MacComander")
        )
        let cleanup = MockInstallCleanupService(runningFromDMG: true, installedInApps: false, mountedDMG: image)
        var terminated = 0
        let coord = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 3, patch: 3),
            onTerminateApp: { terminated += 1 },
            defaults: defaults,
            notificationService: MacOSUpdateNotificationService(),
            backgroundScheduler: StubScheduler(),
            installCleanupService: cleanup
        )

        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        #expect(coord.isMoveToApplicationsPromptVisible)
        #expect(coord.pendingDMGCleanupImage == nil)

        await coord.confirmMoveToApplications()
        #expect(cleanup.state.withLock { $0.moveCalls } == 1)
        #expect(terminated == 1)
        #expect(!coord.isMoveToApplicationsPromptVisible)
    }

    @Test("Извлечение и удаление DMG в Корзину, только извлечение, отмена и обработка ошибки")
    @MainActor
    func dmgCleanupWorkflowsAndErrorPropagation() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = MountedInstallerImage(
            imagePath: URL(fileURLWithPath: "/Users/tester/Downloads/MacComander.dmg"),
            mountPoint: URL(fileURLWithPath: "/Volumes/MacComander")
        )
        let cleanup = MockInstallCleanupService(runningFromDMG: false, installedInApps: true, mountedDMG: image)
        let coord = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 3, patch: 3),
            defaults: defaults,
            notificationService: MacOSUpdateNotificationService(),
            backgroundScheduler: StubScheduler(),
            installCleanupService: cleanup
        )

        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        #expect(coord.pendingDMGCleanupImage == image)

        // Извлечь и в Корзину
        await coord.ejectAndTrashInstallerDMG(trashFile: true)
        #expect(coord.pendingDMGCleanupImage == nil)
        #expect(cleanup.state.withLock { $0.ejectCalls } == [image])
        #expect(cleanup.state.withLock { $0.trashedURLs } == [image.imagePath])

        // Только извлечь
        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        await coord.ejectAndTrashInstallerDMG(trashFile: false)
        #expect(cleanup.state.withLock { $0.ejectCalls.count } == 2)
        #expect(cleanup.state.withLock { $0.trashedURLs.count } == 1)

        // Повторная проверка после «Только извлечь» (путь запомнен) не переоткрывает баннер.
        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        #expect(coord.pendingDMGCleanupImage == nil)

        // Ошибка пробрасывается в UI без молчаливого проглатывания.
        defaults.removePersistentDomain(forName: suite)
        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        cleanup.state.withLock { $0.errorToThrow = "Образ занят процессом" }
        await coord.ejectAndTrashInstallerDMG(trashFile: true)
        #expect(coord.installCleanupErrorMessage?.contains("Образ занят процессом") == true)
        coord.dismissInstallCleanupError()
        #expect(coord.installCleanupErrorMessage == nil)
    }

    @Test("После скрытия баннер не появляется повторно пока DMG смонтирован, но сбрасывается после размонтирования")
    @MainActor
    func dismissedDMGPathResetsAfterUnmount() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = MountedInstallerImage(
            imagePath: URL(fileURLWithPath: "/Users/jake/Projects/MacComander/dist/MacComander.dmg"),
            mountPoint: URL(fileURLWithPath: "/Volumes/MacComander")
        )
        let cleanup = MockInstallCleanupService(runningFromDMG: false, installedInApps: true, mountedDMG: image)
        let coord = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 3, patch: 3),
            defaults: defaults,
            notificationService: MacOSUpdateNotificationService(),
            backgroundScheduler: StubScheduler(),
            installCleanupService: cleanup
        )

        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        #expect(coord.pendingDMGCleanupImage == image)

        coord.dismissDMGCleanupPrompt()
        #expect(coord.pendingDMGCleanupImage == nil)

        // Пока образ всё ещё смонтирован, повторная проверка при активации не открывает баннер.
        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        #expect(coord.pendingDMGCleanupImage == nil)

        // После извлечения/размонтирования сохранённый путь сбрасывается.
        cleanup.state.withLock { $0.mountedDMG = nil }
        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        #expect(coord.pendingDMGCleanupImage == nil)

        // При новом монтировании того же файла баннер снова появляется.
        cleanup.state.withLock { $0.mountedDMG = image }
        await coord.checkInstallLocationAndMountedDMGOnLaunch()
        #expect(coord.pendingDMGCleanupImage == image)
    }
}
