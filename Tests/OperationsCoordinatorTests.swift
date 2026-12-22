import CoreFileSystem
import CoreModels
import CoreOperations
import Darwin
import Foundation
import Testing
@testable import MacComanderUI

@Suite("OperationsCoordinator Tests")
struct OperationsCoordinatorTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderCoord-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Валидация имени файла при конфликте и переименовании")
    @MainActor
    func validateRenameNames() {
        #expect(OperationsCoordinator.validateRenameName("", originalName: "a.txt") != nil)
        #expect(OperationsCoordinator.validateRenameName("   ", originalName: "a.txt") != nil)
        #expect(OperationsCoordinator.validateRenameName(".", originalName: "a.txt") != nil)
        #expect(OperationsCoordinator.validateRenameName("..", originalName: "a.txt") != nil)
        #expect(OperationsCoordinator.validateRenameName("sub/a.txt", originalName: "a.txt") != nil)
        #expect(OperationsCoordinator.validateRenameName("sub\\a.txt", originalName: "a.txt") != nil)
        #expect(OperationsCoordinator.validateRenameName("a.txt", originalName: "a.txt") != nil)
        #expect(OperationsCoordinator.validateRenameName("b.txt", originalName: "a.txt") == nil)
    }

    @Test("Выбор следующего курсора после удаления F8 не теряется на ..")
    @MainActor
    func nextCursorAfterDelete() {
        let base = URL(fileURLWithPath: "/tmp/cursor")
        let parent = FileItem.parentEntry(at: .local(base))
        let f1 = FileItem(name: "one.txt", isDirectory: false, location: .local(base.appendingPathComponent("one.txt")))
        let f2 = FileItem(name: "two.txt", isDirectory: false, location: .local(base.appendingPathComponent("two.txt")))
        let f3 = FileItem(name: "three.txt", isDirectory: false, location: .local(base.appendingPathComponent("three.txt")))
        let list = [parent, f1, f2, f3]

        // Удаление среднего -> следующий
        #expect(OperationsCoordinator.nextCursorIDAfterDeleting(items: list, deletedIDs: [f2.id]) == f3.id)
        // Удаление последнего -> предыдущий файл (не ..)
        #expect(OperationsCoordinator.nextCursorIDAfterDeleting(items: list, deletedIDs: [f3.id]) == f2.id)
        // Удаление всех файлов -> ..
        #expect(OperationsCoordinator.nextCursorIDAfterDeleting(items: list, deletedIDs: [f1.id, f2.id, f3.id]) == parent.id)
    }

    @Test("F7 создание вложенного каталога и Shift+F6 переименование через OperationsCoordinator")
    @MainActor
    func createDirectoryAndRename() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let suiteName = "MacComanderCoordTest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: root)

        let coordinator = OperationsCoordinator(workspace: workspace)
        coordinator.requestCreateDirectory()
        coordinator.directoryName = "2026/12/Project_A"
        coordinator.confirmCreateDirectory()

        let created = root.appendingPathComponent("2026/12/Project_A")
        #expect(FileManager.default.fileExists(atPath: created.path))
        #expect(coordinator.activeDialog == nil)

        let fileURL = root.appendingPathComponent("draft.txt")
        try Data("hello".utf8).write(to: fileURL)
        let item = FileItem(name: "draft.txt", isDirectory: false, location: .local(fileURL))

        #expect(!coordinator.commitRename(item: item, newName: "../evil.txt"))
        #expect(coordinator.errorMessage != nil)
        #expect(coordinator.commitRename(item: item, newName: "final.txt"))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("final.txt").path))
    }

    @Test("F5 копирование через OperationsCoordinator завершает операцию в очереди")
    @MainActor
    func copyOperationThroughCoordinator() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src")
        let dstDir = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)
        let srcFile = srcDir.appendingPathComponent("report.txt")
        try Data("content".utf8).write(to: srcFile)

        let suiteName = "MacComanderCopyTest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: srcDir)
        _ = workspace.rightPane.navigate(to: dstDir)

        let item = FileItem(name: "report.txt", isDirectory: false, size: 7, location: .local(srcFile))
        workspace.leftPane.replaceItemsForTesting([item])
        workspace.leftPane.cursorID = item.id

        let coordinator = OperationsCoordinator(workspace: workspace)
        coordinator.requestCopy()
        #expect(coordinator.activeDialog == .copy)
        coordinator.confirmCopyOrMove(isMove: false)

        let targetURL = dstDir.appendingPathComponent("report.txt")
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if FileManager.default.fileExists(atPath: targetURL.path) { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(try String(contentsOf: targetURL, encoding: .utf8) == "content")
    }

    @Test("F8 confirmDelete удаляет в фоне через очередь и сдвигает курсор")
    @MainActor
    func confirmDeleteThroughQueue() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = root.appendingPathComponent("a.txt")
        let f2 = root.appendingPathComponent("b.txt")
        try Data("1".utf8).write(to: f1)
        try Data("2".utf8).write(to: f2)

        let suiteName = "MacComanderDelTest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: root)

        let item1 = FileItem(name: "a.txt", isDirectory: false, size: 1, location: .local(f1))
        let item2 = FileItem(name: "b.txt", isDirectory: false, size: 1, location: .local(f2))
        workspace.leftPane.replaceItemsForTesting([item1, item2])
        workspace.leftPane.cursorID = item1.id

        let coordinator = OperationsCoordinator(workspace: workspace)
        let tokenBefore = workspace.notificationToken
        coordinator.requestDelete(permanent: true)
        #expect(coordinator.activeDialog == .delete(permanent: true))
        coordinator.confirmDelete(permanent: true)

        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            let goneFromDisk = !FileManager.default.fileExists(atPath: f1.path)
            let goneFromPane = !workspace.leftPane.items.contains(where: { $0.name == "a.txt" })
            if goneFromDisk && goneFromPane && !workspace.lastNotification.isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!FileManager.default.fileExists(atPath: f1.path))
        #expect(FileManager.default.fileExists(atPath: f2.path))
        #expect(workspace.leftPane.cursorID == item2.id)
        #expect(workspace.notificationToken > tokenBefore)
    }

    @Test("Сетевой том переключает F8 в безвозвратное удаление с предупреждением, а локальный — в Корзину")
    @MainActor
    func networkVolumeDeleteSwitchesToPermanentWithWarning() throws {
        let suiteName = "MacComanderNetDel.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let netRoot = URL(fileURLWithPath: "/Volumes/AAA")
        let netFile = URL(fileURLWithPath: "/Volumes/AAA/Videos/canvas-bottom.png")
        let localFile = URL(fileURLWithPath: "/Users/test/local.txt")
        let volumes = [
            VolumeEntry(url: netRoot, name: "AAA", kind: .network, availableBytes: 0, totalBytes: 1_000_000_000, isEjectable: true)
        ]

        #expect(OperationsCoordinator.isOnNetworkVolume(netFile, volumes: volumes))
        #expect(!OperationsCoordinator.isOnNetworkVolume(localFile, volumes: volumes))

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        workspace.volumes = volumes
        let coordinator = OperationsCoordinator(workspace: workspace)

        let netItem = FileItem(name: "canvas-bottom.png", isDirectory: false, size: 10, location: .local(netFile))
        workspace.leftPane.replaceItemsForTesting([netItem])
        workspace.leftPane.cursorID = netItem.id

        coordinator.requestDelete(permanent: false)
        #expect(coordinator.activeDialog == .delete(permanent: true))
        #expect(coordinator.deleteTrashUnsupported == true)
        coordinator.dismissDialog()
        #expect(coordinator.deleteTrashUnsupported == false)

        let localItem = FileItem(name: "local.txt", isDirectory: false, size: 10, location: .local(localFile))
        workspace.leftPane.replaceItemsForTesting([localItem])
        workspace.leftPane.cursorID = localItem.id

        coordinator.requestDelete(permanent: false)
        #expect(coordinator.activeDialog == .delete(permanent: false))
        #expect(coordinator.deleteTrashUnsupported == false)
    }

    @Test("FileOperationsWorker распознаёт ошибки неподдержки Корзины")
    func trashUnsupportedErrorDetection() {
        let cocoaErr = NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError)
        let posixErr = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTSUP))
        let wrappedErr = NSError(domain: "TestDomain", code: 1, userInfo: [NSUnderlyingErrorKey: cocoaErr])
        let unrelatedErr = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))

        #expect(FileOperationsWorker.isTrashUnsupportedError(cocoaErr))
        #expect(FileOperationsWorker.isTrashUnsupportedError(posixErr))
        #expect(FileOperationsWorker.isTrashUnsupportedError(wrappedErr))
        #expect(!FileOperationsWorker.isTrashUnsupportedError(unrelatedErr))
    }

    @Test("Отмена задачи при открытом окне конфликта завершает continuation")
    @MainActor
    func conflictPromptCancellation() async throws {
        let coordinator = OperationsCoordinator()
        let conflict = FileConflict(
            sourceURL: URL(fileURLWithPath: "/tmp/src.txt"),
            destinationURL: URL(fileURLWithPath: "/tmp/dst.txt"),
            sourceSize: 1,
            destinationSize: 1,
            sourceDate: Date(),
            destinationDate: Date(),
            isDirectory: false
        )

        let task = Task {
            try await coordinator.presentConflictPrompt(conflict)
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(coordinator.activeConflict != nil)
        task.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        #expect(coordinator.activeConflict == nil)
    }

    @Test("WorkspaceFunctionKeyMonitor: F8 -> Корзина, Shift+F8 -> безвозвратно, игнор при вводе текста")
    func functionKeyMonitorDeleteClassification() {
        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 100, charactersIgnoringModifiers: "\u{F70B}", modifierFlags: [.function], isTextInputFocused: false
        ) == .deleteItems(permanent: false))

        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 100, charactersIgnoringModifiers: "\u{F70B}", modifierFlags: [.shift, .function], isTextInputFocused: false
        ) == .deleteItems(permanent: true))

        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 0, charactersIgnoringModifiers: "\u{F70B}", modifierFlags: [.shift], isTextInputFocused: false
        ) == .deleteItems(permanent: true))

        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 100, charactersIgnoringModifiers: "\u{F70B}", modifierFlags: [.shift, .function], isTextInputFocused: true
        ) == nil)
    }

    @Test("OperationsCoordinator: Shift+F8 открывает диалог безвозвратного удаления и удаляет файл напрямую")
    @MainActor
    func permanentDeleteViaCoordinator() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("MC-PermDelete-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let target = dir.appendingPathComponent("remove_me.bin")
        try Data("gone".utf8).write(to: target)

        let defaults = try #require(UserDefaults(suiteName: "MC-PermDel-\(UUID().uuidString)"))
        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        let coordinator = OperationsCoordinator()
        coordinator.attach(workspace: workspace)

        let item = FileItem(
            name: "remove_me.bin", isDirectory: false, size: 4,
            modificationDate: Date(), permissions: FilePermissions(mode: 0o644), location: .local(target)
        )
        workspace.leftPane.items = [item]
        workspace.leftPane.cursorID = item.id

        coordinator.requestDelete(permanent: true)
        #expect(coordinator.activeDialog == .delete(permanent: true))
        #expect(coordinator.deleteTrashUnsupported == false)

        coordinator.confirmDelete(permanent: true)
        for _ in 0..<40 {
            if !fm.fileExists(atPath: target.path) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!fm.fileExists(atPath: target.path))
    }
}
