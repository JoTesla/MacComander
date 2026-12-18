import CoreModels
@testable import CoreNetwork
import Foundation
@testable import MacComanderUI
import os
import Testing

private final class MockHTTPTransport: UpdateHTTPTransport {
    private let releaseJSON: Data
    private let dmgData: Data
    private let checksumsText: String
    private let statusCode: Int

    init(releaseJSON: Data, dmgData: Data = Data("dmg-payload".utf8), checksumsText: String = "", statusCode: Int = 200) {
        self.releaseJSON = releaseJSON
        self.dmgData = dmgData
        self.checksumsText = checksumsText
        self.statusCode = statusCode
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw AppUpdateError.invalidReleaseResponse }
        let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
        if url.lastPathComponent == "SHA256SUMS.txt" {
            return (Data(checksumsText.utf8), response)
        }
        return (releaseJSON, response)
    }

    func download(from url: URL, to destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        try dmgData.write(to: destinationURL)
        onProgress(0.5)
        onProgress(1.0)
    }
}

private final class MockProcessRunner: UpdateProcessRunner {
    let recordedCommands = OSAllocatedUnfairLock<[String]>(initialState: [])
    let detachedLaunches = OSAllocatedUnfairLock<[(String, [String])]>(initialState: [])

    func run(executable: String, arguments: [String]) throws -> ProcessCommandResult {
        recordedCommands.withLock { $0.append(([executable] + arguments).joined(separator: " ")) }
        if executable == "/usr/bin/hdiutil", arguments.first == "attach",
           let mpIdx = arguments.firstIndex(of: "-mountpoint"), mpIdx + 1 < arguments.count {
            let mountDir = URL(fileURLWithPath: arguments[mpIdx + 1])
            let appContents = mountDir.appendingPathComponent("MacComander.app/Contents")
            try FileManager.default.createDirectory(at: appContents, withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": "com.maccomander.app", "CFBundleShortVersionString": "1.2.0"]
            let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try plistData.write(to: appContents.appendingPathComponent("Info.plist"))
        } else if executable == "/usr/bin/ditto", arguments.count == 2 {
            let dst = URL(fileURLWithPath: arguments[1])
            try FileManager.default.createDirectory(at: dst.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        }
        return ProcessCommandResult(exitCode: 0)
    }

    func launchDetached(executable: String, arguments: [String], logFileURL: URL) throws {
        detachedLaunches.withLock { $0.append((executable, arguments)) }
    }
}

@Suite("App Auto-Update Tests")
struct AppAutoUpdateTests {
    private func makeReleaseJSON(
        tag: String = "v1.2.0",
        prerelease: Bool = false,
        dmgURL: String = "https://github.com/JoTesla/MacComander/releases/download/v1.2.0/MacComander.dmg",
        withChecksums: Bool = true
    ) -> Data {
        let checksumAsset = withChecksums
            ? ",{\"name\":\"SHA256SUMS.txt\",\"size\":128,\"browser_download_url\":\"https://github.com/JoTesla/MacComander/releases/download/v1.2.0/SHA256SUMS.txt\"}"
            : ""
        let json = """
        {"tag_name":"\(tag)","name":"MacComander \(tag)","body":"Исправления и улучшения","draft":false,"prerelease":\(prerelease),"published_at":"2026-12-15T10:00:00Z","html_url":"https://github.com/JoTesla/MacComander/releases/tag/\(tag)","assets":[{"name":"MacComander.dmg","size":1024,"browser_download_url":"\(dmgURL)"}\(checksumAsset)]}
        """
        return Data(json.utf8)
    }

    @Test("SemanticVersion: парсинг и сравнение версий с пререлиз-тегами")
    func semanticVersionParsingAndComparison() {
        let v110 = SemanticVersion(string: "v1.1.0")
        let v111 = SemanticVersion(string: "1.1.1")
        let v120Short = SemanticVersion(string: "1.2")
        let v120RC = SemanticVersion(string: "v1.2.0-rc.1")
        #expect(v110 != nil && v111 != nil && v120Short != nil && v120RC != nil)
        #expect(v110! < v111!)
        #expect(v111! < v120RC!)
        #expect(v120RC! < v120Short!)
        #expect(SemanticVersion(string: "invalid") == nil)
        #expect(UpdateCheckInterval.hourly.timeInterval == 3600)
        #expect(UpdateCheckInterval.every15Minutes.timeInterval == 900)
        #expect(UpdateCheckInterval.daily.timeInterval == 86400)
        #expect(UpdateCheckInterval.weekly.timeInterval == 604800)
    }

    @Test("GitHubReleaseClient: загрузка релиза, проверка SHA-256 и защита от невалидных ответов")
    func gitHubReleaseClientAndChecksumVerification() async throws {
        let dmgData = Data("fake-maccomander-dmg-content".utf8)
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("MCUpdateClient-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let refFile = staging.appendingPathComponent("ref.dmg")
        try dmgData.write(to: refFile)
        let validHash = try GitHubReleaseClient.computeSHA256(for: refFile)

        let transport = MockHTTPTransport(
            releaseJSON: makeReleaseJSON(),
            dmgData: dmgData,
            checksumsText: "\(validHash)  MacComander.dmg\n"
        )
        let client = GitHubReleaseClient(transport: transport)
        let release = try await client.fetchLatestRelease()
        #expect(release.version == SemanticVersion(string: "1.2.0"))
        #expect(release.dmgFileName == "MacComander.dmg")

        let verifiedDMG = try await client.downloadAndVerifyDMG(for: release, in: staging) { _ in }
        #expect(FileManager.default.fileExists(atPath: verifiedDMG.path))

        let badClient = GitHubReleaseClient(transport: MockHTTPTransport(
            releaseJSON: makeReleaseJSON(),
            dmgData: dmgData,
            checksumsText: "\(String(repeating: "0", count: 64))  MacComander.dmg\n"
        ))
        await #expect(throws: AppUpdateError.checksumMismatch(expected: String(repeating: "0", count: 64), actual: validHash)) {
            _ = try await badClient.downloadAndVerifyDMG(for: release, in: staging) { _ in }
        }

        let preClient = GitHubReleaseClient(transport: MockHTTPTransport(releaseJSON: makeReleaseJSON(prerelease: true)))
        await #expect(throws: AppUpdateError.noStableRelease) { _ = try await preClient.fetchLatestRelease() }

        let httpClient = GitHubReleaseClient(transport: MockHTTPTransport(releaseJSON: makeReleaseJSON(dmgURL: "http://insecure.example/MacComander.dmg")))
        await #expect(throws: AppUpdateError.insecureDownloadURL) { _ = try await httpClient.fetchLatestRelease() }
    }

    @Test("AppUpdateInstaller: проверка пути, генерация swap-скрипта без /dev/null и запуск")
    func installerValidationSwapScriptAndSchedule() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MCUpdaterInst-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let runner = MockProcessRunner()
        let installer = AppUpdateInstaller(runner: runner)
        #expect(throws: AppUpdateError.notRunningFromAppBundle) {
            try installer.validateInstallTarget(root.appendingPathComponent("Binary"))
        }
        let targetApp = root.appendingPathComponent("MacComander.app")
        try installer.validateInstallTarget(targetApp)

        let dmgURL = root.appendingPathComponent("MacComander.dmg")
        try Data("dmg".utf8).write(to: dmgURL)
        let stagedApp = try await installer.extractVerifiedApp(from: dmgURL, stagingDir: root)
        #expect(stagedApp.lastPathComponent == "MacComander.app")

        let logURL = root.appendingPathComponent("updater.log")
        let script = AppUpdateInstaller.buildSwapScript(oldPID: 4242, stagingApp: stagedApp, targetApp: targetApp, stagingDir: root, logFile: logURL)
        #expect(!script.contains("/dev/null"))
        #expect(script.contains("kill -0"))
        #expect(script.contains("open -n"))

        try installer.scheduleReplaceAndRelaunch(stagingApp: stagedApp, targetApp: targetApp, stagingDir: root, currentPID: 4242, logFileURL: logURL)
        let launched = runner.detachedLaunches.withLock { $0 }
        #expect(launched.count == 1)
        #expect(launched.first?.0 == "/bin/sh")
    }

    @Test("AppSettingsStore: обратная миграция legacy JSON и сохранение параметров автообновления")
    @MainActor
    func settingsMigrationAndPersistence() throws {
        let suite = "AppAutoUpdateSettings-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacyPayload = Data("{\"showTabCloseButtons\":false}".utf8)
        defaults.set(legacyPayload, forKey: AppSettingsStore.defaultStorageKey)

        let store = AppSettingsStore(defaults: defaults)
        #expect(!store.showTabCloseButtons)
        #expect(store.updateCheckInterval == .hourly)
        #expect(store.updateInstallMode == .manual)
        #expect(store.showUpdateNotifications)

        store.updateCheckInterval = .every15Minutes
        store.updateInstallMode = .automatic
        store.showUpdateNotifications = false

        let reloaded = AppSettingsStore(defaults: defaults)
        #expect(reloaded.updateCheckInterval == .every15Minutes)
        #expect(reloaded.updateInstallMode == .automatic)
        #expect(!reloaded.showUpdateNotifications)
    }

    @Test("AppUpdateCoordinator: матрица режимов (ручной, тихий, автоматический) и полный цикл установки")
    @MainActor
    func coordinatorModesAndFullInstallCycle() async throws {
        let suite = "AppAutoUpdateCoord-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempApps = FileManager.default.temporaryDirectory.appendingPathComponent("MCApps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempApps) }
        let targetApp = tempApps.appendingPathComponent("MacComander.app")
        try FileManager.default.createDirectory(at: targetApp, withIntermediateDirectories: true)

        let dmgData = Data("valid-dmg".utf8)
        let ref = tempApps.appendingPathComponent("ref.dmg")
        try dmgData.write(to: ref)
        let hash = try GitHubReleaseClient.computeSHA256(for: ref)

        let runner = MockProcessRunner()
        let terminated = OSAllocatedUnfairLock<Bool>(initialState: false)
        let client = GitHubReleaseClient(transport: MockHTTPTransport(
            releaseJSON: makeReleaseJSON(tag: "v1.2.0"),
            dmgData: dmgData,
            checksumsText: "\(hash)  MacComander.dmg\n"
        ))
        let coord = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 1, patch: 0),
            client: client,
            installer: AppUpdateInstaller(runner: runner),
            targetAppURLProvider: { targetApp },
            onTerminateApp: { terminated.withLock { $0 = true } },
            defaults: defaults
        )
        let store = AppSettingsStore(defaults: defaults, updater: coord)

        // 1. Ручной + уведомления включены -> баннер виден
        await coord.checkForUpdates(userInitiated: false)
        #expect(coord.hasAvailableUpdate)
        #expect(coord.isBannerVisible)
        #expect(!coord.isAutoInstallPromptVisible)

        // 2. Ручной + уведомления выключены -> только значок в настройках, без баннера
        store.showUpdateNotifications = false
        await coord.checkForUpdates(userInitiated: false)
        #expect(coord.hasAvailableUpdate)
        #expect(!coord.isBannerVisible)
        #expect(!coord.isAutoInstallPromptVisible)

        // 3. Автоматический режим -> диалог установки и подавление дубля при откладывании
        store.updateInstallMode = .automatic
        await coord.checkForUpdates(userInitiated: false)
        #expect(coord.isAutoInstallPromptVisible)
        #expect(!coord.isBannerVisible)
        coord.deferAutoInstallPrompt()
        #expect(!coord.isAutoInstallPromptVisible)
        await coord.checkForUpdates(userInitiated: false)
        #expect(!coord.isAutoInstallPromptVisible)

        // 4. Полный цикл установки и перезапуска
        coord.installAvailableUpdate()
        await coord.waitForInstallCompletion()
        #expect(coord.state == .relaunching(release: try #require(coord.availableRelease)))
        #expect(terminated.withLock { $0 })
        #expect(runner.detachedLaunches.withLock { $0.count } == 1)

        // 5. Актуальная версия -> upToDate
        let sameCoord = AppUpdateCoordinator(
            currentVersion: SemanticVersion(major: 1, minor: 2, patch: 0),
            client: client,
            defaults: defaults
        )
        await sameCoord.checkForUpdates(userInitiated: true)
        #expect(!sameCoord.hasAvailableUpdate)
        if case .upToDate = sameCoord.state {} else { Issue.record("Expected .upToDate state") }
    }

    @Test("ReleaseNotesFormatter очищает markdown и формирует список Что нового для баннера и алерта")
    func releaseNotesFormatterBehavior() {
        let raw = """
        ## Что нового в MacComander v1.3.3

        - Курсор остаётся на папке при выходе вверх.
        * Добавлена страница «О программе».
        • Пункт 3
          Пункт 4
        """
        let lines = ReleaseNotesFormatter.cleanedLines(from: raw)
        #expect(lines == ["Курсор остаётся на папке при выходе вверх.", "Добавлена страница «О программе».", "Пункт 3", "Пункт 4"])

        func makeInfo(notes: String) -> AppReleaseInfo {
            AppReleaseInfo(
                tagName: "v1.3.3", version: SemanticVersion(major: 1, minor: 3, patch: 3),
                name: "MacComander v1.3.3", notes: notes, publishedAt: nil,
                htmlURL: URL(string: "https://example.com/releases/v1.3.3")!,
                dmgDownloadURL: URL(string: "https://example.com/MacComander.dmg")!,
                dmgFileName: "MacComander.dmg", dmgSize: 1024, checksumsDownloadURL: nil
            )
        }
        let msg = ReleaseNotesFormatter.alertMessage(for: makeInfo(notes: (1...10).map { "- Исправление \($0)" }.joined(separator: "\n")))
        #expect(msg.contains("Что нового в MacComander v1.3.3") && msg.contains("• Исправление 8") && !msg.contains("• Исправление 9"))

        let fallbackMsg = ReleaseNotesFormatter.alertMessage(for: makeInfo(notes: "\n  \n"))
        #expect(fallbackMsg.contains("Обнаружено новое обновление MacComander v1.3.3"))
    }
}
