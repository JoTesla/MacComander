import CoreFileSystem
import CoreModels
import Foundation
@testable import MacComanderUI
import os
import Testing

@Suite("Pane Isolation and Non-Blocking IO Tests")
struct PaneIsolationAndNonBlockingIOTests {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.resolvingSymlinksInPath()
    }

    @Test("BlockingIOExecutor немедленно завершается CancellationError даже при зависшем syscall")
    func blockingIOExecutorCancelsImmediatelyEvenWhenWorkBlocks() async throws {
        let sem = DispatchSemaphore(value: 0)
        let startedLock = OSAllocatedUnfairLock(initialState: false)
        defer { sem.signal() }

        let clock = ContinuousClock()
        let task = Task {
            try await BlockingIOExecutor.run(label: "test.blocking.io") { _ in
                startedLock.withLock { $0 = true }
                _ = sem.wait(timeout: .now() + .seconds(10))
                return 42
            }
        }

        for _ in 0..<100 where !startedLock.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(startedLock.withLock { $0 })
        let cancelStart = clock.now
        task.cancel()

        var caughtCancellation = false
        do {
            _ = try await task.value
        } catch is CancellationError {
            caughtCancellation = true
        }
        let elapsed = clock.now - cancelStart

        #expect(caughtCancellation)
        #expect(elapsed < .milliseconds(500))
    }

    @Test("Зависшая загрузка в левой панели не блокирует правую панель, отмену и переключение вкладки")
    @MainActor
    func hungLeftTabDoesNotBlockRightPaneOrTabSwitch() async throws {
        let hungDir = try makeTempDir("MC-Hung")
        let rightDir = try makeTempDir("MC-Right")
        let secondDir = try makeTempDir("MC-Second")
        defer {
            try? FileManager.default.removeItem(at: hungDir)
            try? FileManager.default.removeItem(at: rightDir)
            try? FileManager.default.removeItem(at: secondDir)
        }
        try Data("r".utf8).write(to: rightDir.appendingPathComponent("right_file.txt"))
        try Data("s".utf8).write(to: secondDir.appendingPathComponent("second_file.txt"))

        let hangSem = DispatchSemaphore(value: 0)
        defer {
            hangSem.signal()
            hangSem.signal()
            hangSem.signal()
        }

        let suiteName = "MC-Isolation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false, restoreTabsOnLaunch: false)
        let hungPath = hungDir.standardizedFileURL.path
        workspace.leftPane.directoryReader = { url, includeHidden in
            if url.standardizedFileURL.resolvingSymlinksInPath().path == hungPath {
                return try await BlockingIOExecutor.run(label: "test.hung.left") { _ in
                    _ = hangSem.wait(timeout: .now() + .seconds(10))
                    return []
                }
            }
            return try await LocalFileReader().readDirectory(at: url, includeHidden: includeHidden)
        }

        _ = workspace.leftPane.navigate(to: hungDir)
        _ = workspace.rightPane.navigate(to: rightDir)

        for _ in 0..<40 {
            if workspace.rightPane.visibleItems.contains(where: { $0.name == "right_file.txt" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(workspace.rightPane.visibleItems.contains(where: { $0.name == "right_file.txt" }))
        #expect(!workspace.rightPane.isLoading)
        #expect(workspace.leftPane.isLoading)

        workspace.leftPane.cancelCurrentLoad()
        #expect(!workspace.leftPane.isLoading)
        #expect(workspace.leftPane.statusMessage == "Загрузка отменена")

        _ = workspace.leftPane.navigate(to: hungDir)
        #expect(workspace.leftPane.isLoading)
        workspace.leftPane.addTab(url: secondDir)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.contains(where: { $0.name == "second_file.txt" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(workspace.leftPane.visibleItems.contains(where: { $0.name == "second_file.txt" }))
        #expect(!workspace.leftPane.isLoading)

        _ = workspace.leftPane.navigate(to: hungDir)
        #expect(workspace.leftPane.isLoading)
        workspace.leftPane.navigateToHome()
        for _ in 0..<40 {
            if !workspace.leftPane.isLoading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let homePath = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        #expect(workspace.leftPane.currentURL.resolvingSymlinksInPath().path == homePath)
    }

    @Test("DirectoryWatcher.startAsync не блокирует поток и безопасно учитывает stop()")
    func directoryWatcherStartAsyncDoesNotBlockAndRespectsStop() async throws {
        let dir = try makeTempDir("MC-WatcherAsync")
        defer { try? FileManager.default.removeItem(at: dir) }

        let watcher = DirectoryWatcher(directoryURL: dir, debounceInterval: 0.05) {}
        watcher.startAsync()
        watcher.stop()
        try await Task.sleep(for: .milliseconds(50))

        watcher.startAsync()
        try await Task.sleep(for: .milliseconds(60))
        watcher.stop()
    }

    @Test("VolumeInfoReader.baseLocalVolumes и WorkspaceViewModel сразу отдают базовые тома без ожидания сети")
    @MainActor
    func workspaceBaseLocalVolumesAvailableImmediately() throws {
        let base = VolumeInfoReader().baseLocalVolumes()
        #expect(base.contains(where: { $0.kind == .home }))
        #expect(base.contains(where: { $0.kind == .root }))

        let suiteName = "MC-BaseVolumes-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: true, restoreTabsOnLaunch: false)
        #expect(workspace.volumes.contains(where: { $0.kind == .home }))
        #expect(workspace.volumes.contains(where: { $0.kind == .root }))
    }
}
