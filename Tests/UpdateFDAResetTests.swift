import CoreModels
import Foundation
@testable import MacComanderUI
import os
import Testing

private final class MockFullDiskAccessManager: FullDiskAccessManaging, @unchecked Sendable {
    private struct State: Sendable {
        var status: FullDiskAccessStatus
        var resetCalls = 0
        var openCalls = 0
        var revealCalls = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    init(status: FullDiskAccessStatus) {
        self.state = OSAllocatedUnfairLock(initialState: State(status: status))
    }

    func setStatus(_ newStatus: FullDiskAccessStatus) {
        state.withLock { $0.status = newStatus }
    }

    func checkStatus() -> FullDiskAccessStatus {
        state.withLock { $0.status }
    }

    @discardableResult
    func resetSystemPermissionEntry() -> Bool {
        state.withLock { $0.resetCalls += 1 }
        return true
    }

    @MainActor
    @discardableResult
    func openSystemSettings() -> Bool {
        state.withLock { $0.openCalls += 1 }
        return true
    }

    @MainActor
    func revealAppInFinder() {
        state.withLock { $0.revealCalls += 1 }
    }

    var resetCalls: Int { state.withLock { $0.resetCalls } }
    var openCalls: Int { state.withLock { $0.openCalls } }
    var revealCalls: Int { state.withLock { $0.revealCalls } }
}

private final class NoopBackgroundScheduler: UpdateBackgroundScheduling {
    func schedule(interval: TimeInterval, handler: @escaping @Sendable () async -> Void) {}
    func invalidate() {}
}

@Suite("Update FDA Reset Tests")
struct UpdateFDAResetTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "MacComanderFDAReset-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @MainActor
    private func makeCoordinator(
        version: SemanticVersion,
        defaults: UserDefaults,
        fda: MockFullDiskAccessManager,
        inAppBundle: Bool = true,
        executableStamp: String? = nil
    ) -> AppUpdateCoordinator {
        let stampProvider: (@Sendable () -> String)? = executableStamp.map { stamp in
            { @Sendable in stamp }
        }
        return AppUpdateCoordinator(
            currentVersion: version,
            defaults: defaults,
            notificationService: MacOSUpdateNotificationService(),
            backgroundScheduler: NoopBackgroundScheduler(),
            fdaManager: fda,
            isRunningInAppBundleProvider: { inAppBundle },
            executableStampProvider: stampProvider
        )
    }

    @Test("Новый пользователь без ранее выданного FDA не видит баннер и не получает автооткрытие настроек")
    @MainActor
    func freshUserWithoutPreviousFDA() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fda = MockFullDiskAccessManager(status: .notGranted)
        let coordinator = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 3), defaults: defaults, fda: fda)
        coordinator.verifyFullDiskAccessOnLaunch()

        #expect(!coordinator.isFullDiskAccessResetBannerVisible)
        #expect(fda.resetCalls == 0)
        #expect(fda.openCalls == 0)
    }

    @Test("Запуск с выданным FDA фиксирует previouslyGranted и lastSeenVersion")
    @MainActor
    func grantedFDAIsRecordedOnLaunch() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fda = MockFullDiskAccessManager(status: .granted)
        let coordinator = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 2), defaults: defaults, fda: fda)
        coordinator.verifyFullDiskAccessOnLaunch()

        #expect(coordinator.fullDiskAccessStatus == .granted)
        #expect(!coordinator.isFullDiskAccessResetBannerVisible)
        #expect(defaults.bool(forKey: FullDiskAccessService.previouslyGrantedKey))
        #expect(defaults.string(forKey: "com.maccomander.updater.lastSeenVersion") == "1.3.2")
    }

    @Test("Обновление версии при слетевшем FDA показывает баннер, но не сбрасывает TCC и не открывает настройки автоматически")
    @MainActor
    func versionUpdateWithLostFDAShowsBannerWithoutAutoOpen() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fda = MockFullDiskAccessManager(status: .granted)
        let oldCoord = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 2), defaults: defaults, fda: fda)
        oldCoord.verifyFullDiskAccessOnLaunch()

        fda.setStatus(.notGranted)
        let newCoord1 = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 3), defaults: defaults, fda: fda)
        newCoord1.verifyFullDiskAccessOnLaunch()

        #expect(newCoord1.isFullDiskAccessResetBannerVisible)
        #expect(fda.resetCalls == 0)
        #expect(fda.openCalls == 0)

        let newCoord2 = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 3), defaults: defaults, fda: fda)
        newCoord2.verifyFullDiskAccessOnLaunch()

        #expect(newCoord2.isFullDiskAccessResetBannerVisible)
        #expect(fda.resetCalls == 0)
        #expect(fda.openCalls == 0)
    }

    @Test("Флаг markPendingFDACheckBeforeInstallIfGranted показывает баннер без автооткрытия и очищается по кнопке")
    @MainActor
    func pendingFlagBeforeInstallShowsBannerUntilManualAction() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fda = MockFullDiskAccessManager(status: .granted)
        let preUpdateCoord = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 2), defaults: defaults, fda: fda)
        preUpdateCoord.markPendingFDACheckBeforeInstallIfGranted()

        fda.setStatus(.notGranted)
        let postUpdateCoord = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 3), defaults: defaults, fda: fda)
        postUpdateCoord.verifyFullDiskAccessOnLaunch()

        #expect(postUpdateCoord.isFullDiskAccessResetBannerVisible)
        #expect(fda.resetCalls == 0)
        #expect(fda.openCalls == 0)

        postUpdateCoord.resetAndOpenFullDiskAccessSettings()
        #expect(fda.resetCalls == 1)
        #expect(fda.openCalls == 1)
        #expect(!defaults.bool(forKey: "com.maccomander.fda.pendingPostUpdateCheck"))
    }

    @Test("Возврат из Системных настроек после выдачи FDA автоматически скрывает баннер")
    @MainActor
    func returningFromSettingsWithGrantedFDAClearsBanner() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fda = MockFullDiskAccessManager(status: .granted)
        let oldCoord = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 2), defaults: defaults, fda: fda)
        oldCoord.verifyFullDiskAccessOnLaunch()

        fda.setStatus(.notGranted)
        let coord = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 3), defaults: defaults, fda: fda)
        coord.verifyFullDiskAccessOnLaunch()
        #expect(coord.isFullDiskAccessResetBannerVisible)

        fda.setStatus(.granted)
        await coord.performAppDidBecomeActive()
        #expect(coord.fullDiskAccessStatus == .granted)
        #expect(!coord.isFullDiskAccessResetBannerVisible)
    }

    @Test("Ручные действия resetAndOpenFullDiskAccessSettings, revealAppInFinderForFDA и dismiss")
    @MainActor
    func manualBannerActions() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fda = MockFullDiskAccessManager(status: .notGranted)
        defaults.set(true, forKey: FullDiskAccessService.previouslyGrantedKey)
        let coord = makeCoordinator(version: SemanticVersion(major: 1, minor: 3, patch: 3), defaults: defaults, fda: fda, inAppBundle: false)
        coord.verifyFullDiskAccessOnLaunch()

        #expect(coord.isFullDiskAccessResetBannerVisible)
        #expect(fda.openCalls == 0)

        coord.resetAndOpenFullDiskAccessSettings()
        #expect(fda.resetCalls == 1)
        #expect(fda.openCalls == 1)

        coord.revealAppInFinderForFDA()
        #expect(fda.revealCalls == 1)

        coord.dismissFullDiskAccessResetBanner()
        #expect(!coord.isFullDiskAccessResetBannerVisible)
    }

    @Test("Переустановка той же версии с новым mtime бинарника показывает баннер без автооткрытия настроек")
    @MainActor
    func reinstallSameVersionWithNewExecutableStampShowsBannerWithoutAutoOpen() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fda = MockFullDiskAccessManager(status: .granted)
        let firstInstall = makeCoordinator(
            version: SemanticVersion(major: 1, minor: 3, patch: 2),
            defaults: defaults,
            fda: fda,
            executableStamp: "1.3.2@1000"
        )
        firstInstall.verifyFullDiskAccessOnLaunch()
        #expect(fda.openCalls == 0)

        fda.setStatus(.notGranted)
        let reinstall = makeCoordinator(
            version: SemanticVersion(major: 1, minor: 3, patch: 2),
            defaults: defaults,
            fda: fda,
            executableStamp: "1.3.2@2000"
        )
        reinstall.verifyFullDiskAccessOnLaunch()
        #expect(reinstall.isFullDiskAccessResetBannerVisible)
        #expect(fda.resetCalls == 0)
        #expect(fda.openCalls == 0)

        reinstall.verifyFullDiskAccessOnLaunch()
        #expect(fda.resetCalls == 0)
        #expect(fda.openCalls == 0)
    }
}
