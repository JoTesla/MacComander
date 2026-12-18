import CoreModels
@testable import CoreNetwork
import Foundation
@testable import MacComanderUI
import os
import Testing

private final class StubHTTPTransport: UpdateHTTPTransport {
    private let releaseJSON: Data
    let requestCount = OSAllocatedUnfairLock<Int>(initialState: 0)

    init(tag: String = "v1.4.0") {
        let json = """
        {"tag_name":"\(tag)","name":"MacComander \(tag)","body":"Обновление","draft":false,"prerelease":false,"published_at":"2026-12-18T10:00:00Z","html_url":"https://github.com/JoTesla/MacComander/releases/tag/\(tag)","assets":[{"name":"MacComander.dmg","size":1024,"browser_download_url":"https://github.com/JoTesla/MacComander/releases/download/\(tag)/MacComander.dmg"}]}
        """
        self.releaseJSON = Data(json.utf8)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requestCount.withLock { $0 += 1 }
        let url = request.url ?? URL(string: "https://github.com/JoTesla/MacComander")!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (releaseJSON, response)
    }

    func download(from url: URL, to destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        try Data("dmg".utf8).write(to: destinationURL)
        onProgress(1.0)
    }
}

private final class MockSystemNotificationService: UpdateSystemNotificationManaging, @unchecked Sendable {
    private struct State: Sendable {
        var status: SystemNotificationPermissionStatus
        var requestResult: SystemNotificationPermissionStatus
        var deliveredVersions: [SemanticVersion] = []
        var badgeLabels: [String?] = []
        var openedSettingsCount = 0
        var requestCalls = 0
        var testNotifications = 0
        var interactionHandler: (@Sendable (UpdateNotificationInteraction) -> Void)?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(
        status: SystemNotificationPermissionStatus = .authorized,
        requestResult: SystemNotificationPermissionStatus = .authorized
    ) {
        self.state = OSAllocatedUnfairLock(initialState: State(status: status, requestResult: requestResult))
    }

    func setStatus(_ newStatus: SystemNotificationPermissionStatus) {
        state.withLock { $0.status = newStatus }
    }

    func authorizationStatus() async -> SystemNotificationPermissionStatus {
        state.withLock { $0.status }
    }

    func requestAuthorization() async -> SystemNotificationPermissionStatus {
        state.withLock {
            $0.requestCalls += 1
            $0.status = $0.requestResult
            return $0.status
        }
    }

    func deliverUpdateNotification(release: AppReleaseInfo) async {
        state.withLock { $0.deliveredVersions.append(release.version) }
    }

    func deliverTestNotification() async -> Bool {
        let ok = state.withLock { $0.status == .authorized }
        if ok { state.withLock { $0.testNotifications += 1 } }
        return ok
    }

    func setDockBadge(_ label: String?) async {
        state.withLock { $0.badgeLabels.append(label) }
    }

    func openSystemNotificationSettings() async {
        state.withLock { $0.openedSettingsCount += 1 }
    }

    func setInteractionHandler(_ handler: @escaping @Sendable (UpdateNotificationInteraction) -> Void) {
        state.withLock { $0.interactionHandler = handler }
    }

    func simulateClick(_ interaction: UpdateNotificationInteraction) {
        let handler = state.withLock { $0.interactionHandler }
        handler?(interaction)
    }

    var deliveredVersions: [SemanticVersion] { state.withLock { $0.deliveredVersions } }
    var badgeLabels: [String?] { state.withLock { $0.badgeLabels } }
    var openedSettingsCount: Int { state.withLock { $0.openedSettingsCount } }
    var requestCalls: Int { state.withLock { $0.requestCalls } }
}

private final class MockBackgroundScheduler: UpdateBackgroundScheduling, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock<(intervals: [TimeInterval], invalidations: Int)>(initialState: ([], 0))

    func schedule(interval: TimeInterval, handler: @escaping @Sendable () async -> Void) {
        state.withLock { $0.intervals.append(interval) }
    }

    func invalidate() {
        state.withLock { $0.invalidations += 1 }
    }

    var scheduledIntervals: [TimeInterval] { state.withLock { $0.intervals } }
    var invalidationCount: Int { state.withLock { $0.invalidations } }
}

@Suite("Update Notification and Scheduler Tests")
struct UpdateNotificationAndSchedulerTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "MacComanderUpdateNotif-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test("Настройка updateNotificationDelivery по умолчанию .inApp, мигрирует legacy JSON и сохраняет .systemPush")
    @MainActor
    func settingsMigrationAndPersistence() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacyJSON = #"{"showTabCloseButtons":true,"activeThemeID":"builtin.maccomander-adaptive"}"#
        defaults.set(Data(legacyJSON.utf8), forKey: AppSettingsStore.defaultStorageKey)

        let store = AppSettingsStore(defaults: defaults)
        #expect(store.updateNotificationDelivery == .inApp)

        store.updateNotificationDelivery = .systemPush
        let reloaded = AppSettingsStore(defaults: defaults)
        #expect(reloaded.updateNotificationDelivery == .systemPush)
    }

    @Test("Режим .inApp не планирует NSBackgroundActivityScheduler и не шлёт системный пуш")
    @MainActor
    func inAppModeDoesNotScheduleBackgroundOrPush() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let notif = MockSystemNotificationService(status: .authorized)
        let scheduler = MockBackgroundScheduler()
        let coordinator = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 3, patch: 2),
            client: GitHubReleaseClient(transport: StubHTTPTransport()),
            defaults: defaults,
            notificationService: notif,
            backgroundScheduler: scheduler,
            isAppActiveProvider: { false }
        )
        let store = AppSettingsStore(defaults: defaults, updater: coordinator)
        store.updateNotificationDelivery = .inApp

        coordinator.startSchedulerIfNeeded()
        await coordinator.checkForUpdates(userInitiated: false)
        try? await Task.sleep(for: .milliseconds(30))

        #expect(scheduler.scheduledIntervals.isEmpty)
        #expect(notif.deliveredVersions.isEmpty)
        #expect(coordinator.isBannerVisible)
    }

    @Test("Режим .systemPush при свёрнутом окне планирует фон, шлёт 1 пуш, ставит бейдж и снимает при активации")
    @MainActor
    func systemPushDeliversWhenMinimizedAndClearsBadgeOnActivate() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let notif = MockSystemNotificationService(status: .authorized)
        let scheduler = MockBackgroundScheduler()
        let nowBox = OSAllocatedUnfairLock<Date>(initialState: Date(timeIntervalSince1970: 1_700_000_000))
        let transport = StubHTTPTransport(tag: "v1.4.0")

        let coordinator = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 3, patch: 2),
            client: GitHubReleaseClient(transport: transport),
            nowProvider: { nowBox.withLock { $0 } },
            defaults: defaults,
            notificationService: notif,
            backgroundScheduler: scheduler,
            isAppActiveProvider: { false }
        )
        let store = AppSettingsStore(defaults: defaults, updater: coordinator)
        store.updateCheckInterval = .every15Minutes
        store.updateNotificationDelivery = .systemPush

        coordinator.startSchedulerIfNeeded()
        #expect(scheduler.scheduledIntervals.contains(900))

        await coordinator.checkForUpdates(userInitiated: false)
        await coordinator.checkForUpdates(userInitiated: false)

        #expect(notif.deliveredVersions == [SemanticVersion(major: 1, minor: 4, patch: 0)])
        #expect(notif.badgeLabels.contains("1"))

        await coordinator.performAppDidBecomeActive()
        #expect(notif.badgeLabels.last == .some(nil))
        #expect(transport.requestCount.withLock { $0 } == 2)

        nowBox.withLock { $0 = $0.addingTimeInterval(1000) }
        await coordinator.performSystemDidWake()
        #expect(transport.requestCount.withLock { $0 } == 3)
    }

    @Test("Детекция сброса разрешений macOS после автообновления и повторный запрос/открытие настроек")
    @MainActor
    func detectsPermissionResetAfterAutoUpdate() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let initialStore = AppSettingsStore(defaults: defaults)
        initialStore.updateNotificationDelivery = .systemPush

        let notif = MockSystemNotificationService(status: .notDetermined, requestResult: .authorized)
        let coordinator = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 3, patch: 2),
            client: GitHubReleaseClient(transport: StubHTTPTransport()),
            defaults: defaults,
            notificationService: notif,
            backgroundScheduler: MockBackgroundScheduler()
        )
        let store = AppSettingsStore(defaults: defaults, updater: coordinator)

        await coordinator.verifySystemNotificationPermissionOnLaunch()
        #expect(coordinator.isNotificationResetBannerVisible)
        #expect(coordinator.notificationPermissionStatus == .notDetermined)

        await coordinator.requestSystemNotificationPermissionAgain()
        #expect(notif.requestCalls == 1)
        #expect(coordinator.notificationPermissionStatus == .authorized)
        #expect(!coordinator.isNotificationResetBannerVisible)

        notif.setStatus(.denied)
        await coordinator.verifySystemNotificationPermissionOnLaunch()
        #expect(coordinator.isNotificationResetBannerVisible)
        await coordinator.requestSystemNotificationPermissionAgain()
        #expect(notif.openedSettingsCount == 1)

        store.updateNotificationDelivery = .inApp
        await coordinator.verifySystemNotificationPermissionOnLaunch()
        #expect(!coordinator.isNotificationResetBannerVisible)
    }

    @Test("Клик по пушу открывает настройки обновлений, а вне .app MacOSUpdateNotificationService не падает")
    @MainActor
    func notificationInteractionAndNonBundleSafety() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let notif = MockSystemNotificationService(status: .authorized)
        let coordinator = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 3, patch: 2),
            client: GitHubReleaseClient(transport: StubHTTPTransport()),
            defaults: defaults,
            notificationService: notif,
            backgroundScheduler: MockBackgroundScheduler()
        )
        _ = AppSettingsStore(defaults: defaults, updater: coordinator)

        var openedUpdates = 0
        coordinator.onRequestOpenUpdatesSettings = { openedUpdates += 1 }
        coordinator.startSchedulerIfNeeded()
        notif.simulateClick(.openUpdates)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(openedUpdates == 1)

        let realService = MacOSUpdateNotificationService()
        #expect(!MacOSUpdateNotificationService.isRunningInsideAppBundle)
        #expect(await realService.authorizationStatus() == .unavailable)
        #expect(await realService.requestAuthorization() == .unavailable)
        #expect(await realService.deliverTestNotification() == false)
    }
}
