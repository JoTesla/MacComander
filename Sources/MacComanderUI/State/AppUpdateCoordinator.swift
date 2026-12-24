import AppKit
import CoreModels
import CoreNetwork
import Foundation

/// Координатор проверки, уведомлений, загрузки и установки обновлений MacComander.
@MainActor
public final class AppUpdateCoordinator: ObservableObject {
    private static let lastCheckedKey = "com.maccomander.updater.lastCheckedAt"

    @Published public private(set) var state: AppUpdateState = .idle
    @Published public private(set) var availableRelease: AppReleaseInfo?
    @Published public private(set) var lastCheckedAt: Date?
    @Published public var isBannerVisible = false
    @Published public var isAutoInstallPromptVisible = false
    @Published public var notificationPermissionStatus: SystemNotificationPermissionStatus = .notDetermined
    @Published public var isNotificationResetBannerVisible = false
    @Published public var testPushStatusMessage: String?
    @Published public var fullDiskAccessStatus: FullDiskAccessStatus = .notGranted
    @Published public var isFullDiskAccessResetBannerVisible = false
    @Published public var isMoveToApplicationsPromptVisible = false
    @Published public var pendingDMGCleanupImage: MountedInstallerImage?
    @Published public var installCleanupErrorMessage: String?

    public var hasAvailableUpdate: Bool { availableRelease != nil }
    public let currentVersion: SemanticVersion
    public var onRequestOpenUpdatesSettings: (@MainActor () -> Void)?
    public var onRequestOpenPermissionsSettings: (@MainActor () -> Void)?

    weak var settings: AppSettingsStore?
    private let client: GitHubReleaseClient
    private let installer: AppUpdateInstaller
    private let targetAppURLProvider: @Sendable () -> URL
    let onTerminateApp: @MainActor () -> Void
    let nowProvider: @Sendable () -> Date
    let defaults: UserDefaults
    let notificationService: any UpdateSystemNotificationManaging
    nonisolated let backgroundScheduler: any UpdateBackgroundScheduling
    let isAppActiveProvider: @MainActor () -> Bool
    let fdaManager: any FullDiskAccessManaging
    let isRunningInAppBundleProvider: @Sendable () -> Bool
    let executableStampProvider: @Sendable () -> String
    let installCleanupService: any AppInstallCleanupManaging

    private var schedulerTask: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var schedulerStarted = false
    private var activeScheduledInterval: UpdateCheckInterval = .hourly
    private var dismissedBannerVersion: SemanticVersion?
    private var promptedVersion: SemanticVersion?
    var lastPushedVersion: SemanticVersion?
    private var lastNotificationDelivery: UpdateNotificationDelivery?
    nonisolated(unsafe) var lifecycleObservers: [NSObjectProtocol] = []

    public init(
        currentVersion: SemanticVersion = AppUpdateCoordinator.readBundleVersion(),
        client: GitHubReleaseClient = GitHubReleaseClient(),
        installer: AppUpdateInstaller = AppUpdateInstaller(),
        targetAppURLProvider: @escaping @Sendable () -> URL = { Bundle.main.bundleURL },
        onTerminateApp: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        defaults: UserDefaults = .standard,
        notificationService: any UpdateSystemNotificationManaging = MacOSUpdateNotificationService(),
        backgroundScheduler: any UpdateBackgroundScheduling = MacOSBackgroundUpdateScheduler(),
        isAppActiveProvider: @escaping @MainActor () -> Bool = { AppUpdateCoordinator.defaultIsAppWindowVisibleAndActive() },
        fdaManager: any FullDiskAccessManaging = SystemFullDiskAccessManager(),
        isRunningInAppBundleProvider: @escaping @Sendable () -> Bool = { MacOSUpdateNotificationService.isRunningInsideAppBundle },
        executableStampProvider: (@Sendable () -> String)? = nil,
        installCleanupService: any AppInstallCleanupManaging = MacOSAppInstallCleanupService()
    ) {
        self.currentVersion = currentVersion
        self.client = client
        self.installer = installer
        self.targetAppURLProvider = targetAppURLProvider
        self.onTerminateApp = onTerminateApp
        self.nowProvider = nowProvider
        self.defaults = defaults
        self.notificationService = notificationService
        self.backgroundScheduler = backgroundScheduler
        self.isAppActiveProvider = isAppActiveProvider
        self.fdaManager = fdaManager
        self.isRunningInAppBundleProvider = isRunningInAppBundleProvider
        self.executableStampProvider = executableStampProvider ?? { AppUpdateCoordinator.defaultExecutableStamp(version: currentVersion) }
        self.installCleanupService = installCleanupService
        if let ts = defaults.object(forKey: Self.lastCheckedKey) as? Double, ts > 0 {
            self.lastCheckedAt = Date(timeIntervalSince1970: ts)
        }
    }

    deinit {
        schedulerTask?.cancel()
        installTask?.cancel()
        backgroundScheduler.invalidate()
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    public func attachSettings(_ settings: AppSettingsStore) {
        self.settings = settings
        self.activeScheduledInterval = settings.updateCheckInterval
        self.lastNotificationDelivery = settings.updateNotificationDelivery
    }

    /// Идемпотентно запускает фоновый планировщик периодических проверок.
    public func startSchedulerIfNeeded() {
        guard !schedulerStarted else { return }
        schedulerStarted = true
        configureNotificationInteractions()
        installLifecycleObservers()
        syncBackgroundScheduler()
        verifyFullDiskAccessOnLaunch()
        Task { [weak self] in
            await self?.verifySystemNotificationPermissionOnLaunch()
            await self?.checkInstallLocationAndMountedDMGOnLaunch()
        }
        restartSchedulerLoop(initialDelaySeconds: 3)
    }

    /// Реагирует на изменение настроек интервала, режима установки, способа и флага уведомлений.
    public func handleSettingsChanged() {
        guard let settings else { return }
        if lastNotificationDelivery != settings.updateNotificationDelivery {
            lastNotificationDelivery = settings.updateNotificationDelivery
            handleNotificationDeliveryChanged()
        } else {
            syncBackgroundScheduler()
        }
        if schedulerStarted && settings.updateCheckInterval != activeScheduledInterval {
            restartSchedulerLoop(initialDelaySeconds: nil)
        }
        if availableRelease != nil {
            if settings.updateInstallMode == .manual && !settings.showUpdateNotifications {
                isBannerVisible = false
                isAutoInstallPromptVisible = false
            } else if settings.updateInstallMode == .automatic {
                isBannerVisible = false
            }
        }
    }

    /// Проверяет GitHub Releases на наличие более новой стабильной версии.
    public func checkForUpdates(userInitiated: Bool) async {
        guard !state.isBusy else { return }
        state = .checking
        do {
            let release = try await client.fetchLatestRelease()
            let now = nowProvider()
            lastCheckedAt = now
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastCheckedKey)

            if release.version > currentVersion {
                availableRelease = release
                state = .available(release)
                presentAvailabilityUI(for: release, userInitiated: userInitiated)
                if !userInitiated {
                    await deliverSystemPushIfNeeded(for: release)
                }
            } else {
                availableRelease = nil
                isBannerVisible = false
                isAutoInstallPromptVisible = false
                state = .upToDate(checkedAt: now)
            }
        } catch is CancellationError {
            state = availableRelease.map { .available($0) } ?? .idle
        } catch {
            if userInitiated {
                state = .failed(message: error.localizedDescription)
            } else {
                state = availableRelease.map { .available($0) } ?? .idle
            }
        }
    }

    public func dismissBanner() {
        dismissedBannerVersion = availableRelease?.version
        isBannerVisible = false
    }

    public func deferAutoInstallPrompt() {
        promptedVersion = availableRelease?.version
        isAutoInstallPromptVisible = false
    }

    /// Запускает скачивание, верификацию и замену приложения для доступного релиза.
    public func installAvailableUpdate() {
        guard let release = availableRelease, !state.isInstallingOrDownloading else { return }
        isBannerVisible = false
        isAutoInstallPromptVisible = false
        installTask?.cancel()
        installTask = Task { [weak self] in
            await self?.performInstall(of: release)
        }
    }

    /// Ожидает завершения текущей установки (вспомогательно для детерминированных тестов).
    public func waitForInstallCompletion() async {
        await installTask?.value
    }

    public func cancelUpdate() {
        installTask?.cancel()
        installTask = nil
        state = availableRelease.map { .available($0) } ?? .idle
    }

    public static func readBundleVersion(bundle: Bundle = .main) -> SemanticVersion {
        if let raw = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let parsed = SemanticVersion(string: raw) {
            return parsed
        }
        return SemanticVersion(major: 1, minor: 3, patch: 7)
    }

    private func presentAvailabilityUI(for release: AppReleaseInfo, userInitiated: Bool) {
        let mode = settings?.updateInstallMode ?? .manual
        let showNotifications = settings?.showUpdateNotifications ?? true
        switch mode {
        case .automatic:
            isBannerVisible = false
            if userInitiated || promptedVersion != release.version {
                promptedVersion = release.version
                isAutoInstallPromptVisible = true
            }
        case .manual:
            isAutoInstallPromptVisible = false
            if showNotifications && (userInitiated || dismissedBannerVersion != release.version) {
                isBannerVisible = true
            } else {
                isBannerVisible = false
            }
        }
    }

    private func performInstall(of release: AppReleaseInfo) async {
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComander-Update-\(UUID().uuidString)")
        do {
            let targetApp = targetAppURLProvider()
            try installer.validateInstallTarget(targetApp)

            state = .downloading(release: release, progress: 0)
            let dmgURL = try await client.downloadAndVerifyDMG(for: release, in: stagingDir) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(let rel, _) = self.state {
                        self.state = .downloading(release: rel, progress: progress)
                    }
                }
            }

            try Task.checkCancellation()
            state = .verifying(release: release)
            let stagedApp = try await installer.extractVerifiedApp(from: dmgURL, stagingDir: stagingDir)

            try Task.checkCancellation()
            state = .installing(release: release)
            markPendingFDACheckBeforeInstallIfGranted()
            try installer.scheduleReplaceAndRelaunch(stagingApp: stagedApp, targetApp: targetApp, stagingDir: stagingDir)

            state = .relaunching(release: release)
            onTerminateApp()
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: stagingDir)
            state = availableRelease.map { .available($0) } ?? .idle
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            state = .failed(message: error.localizedDescription)
        }
    }

    private func restartSchedulerLoop(initialDelaySeconds: TimeInterval?) {
        schedulerTask?.cancel()
        let interval = settings?.updateCheckInterval ?? .hourly
        activeScheduledInterval = interval
        let lastChecked = self.lastCheckedAt
        let now = nowProvider()

        schedulerTask = Task { [weak self] in
            if let initialDelay = initialDelaySeconds {
                let elapsed = lastChecked.map { now.timeIntervalSince($0) } ?? interval.timeInterval
                let waitSeconds = elapsed >= interval.timeInterval ? initialDelay : max(initialDelay, interval.timeInterval - elapsed)
                try? await Task.sleep(for: .seconds(waitSeconds))
                if Task.isCancelled { return }
                await self?.checkForUpdates(userInitiated: false)
            }
            while !Task.isCancelled {
                let currentInterval = self?.settings?.updateCheckInterval.timeInterval ?? interval.timeInterval
                try? await Task.sleep(for: .seconds(currentInterval))
                if Task.isCancelled { break }
                await self?.checkForUpdates(userInitiated: false)
            }
        }
    }
}
