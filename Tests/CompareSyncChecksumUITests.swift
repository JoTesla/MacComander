import CoreModels
import CoreOperations
import Foundation
import Testing
@testable import MacCommanderUI

@Suite("CompareSyncChecksumUI Tests")
struct CompareSyncChecksumUITests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderCSCUI-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("CompareFilesViewModel и ToolsCoordinator.openCompare (2 в одной панели vs по 1 в каждой)")
    @MainActor
    func compareViewModelAndCoordinator() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = root.appendingPathComponent("one.txt")
        let f2 = root.appendingPathComponent("two.txt")
        try Data("a\nhello\nc\nend".utf8).write(to: f1)
        try Data("a\nworld\nc\nextra".utf8).write(to: f2)

        let vm = CompareFilesViewModel(leftURL: f1, rightURL: f2)
        await vm.runCompare()
        #expect(vm.result?.totalDifferences == 2)
        let firstID = vm.currentDiffRowID
        vm.nextDifference()
        let secondID = vm.currentDiffRowID
        #expect(firstID != secondID)
        vm.previousDifference()
        #expect(vm.currentDiffRowID == firstID)

        let leftPane = FilePaneViewModel(initialURL: root)
        let rightPane = FilePaneViewModel(initialURL: root)
        let item1 = FileItem(name: "one.txt", isDirectory: false, location: .local(f1))
        let item2 = FileItem(name: "two.txt", isDirectory: false, location: .local(f2))
        leftPane.replaceItemsForTesting([item1, item2])
        rightPane.replaceItemsForTesting([item2])
        leftPane.selectedIDs = [item1.id, item2.id]

        let tools = ToolsCoordinator()
        tools.openCompare(activePane: leftPane, leftPane: leftPane, rightPane: rightPane)
        #expect(tools.isComparePresented)
        #expect(tools.comparePair?.left == f1)
        #expect(tools.comparePair?.right == f2)

        leftPane.selectedIDs.removeAll()
        leftPane.cursorID = item1.id
        rightPane.cursorID = item2.id
        tools.openCompare(activePane: leftPane, leftPane: leftPane, rightPane: rightPane)
        #expect(tools.comparePair?.left == f1)
        #expect(tools.comparePair?.right == f2)
    }

    @Test("SyncDirsViewModel: сканирование, фильтры, переключение действия и applySync")
    @MainActor
    func syncViewModelFlow() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)

        try Data("ONLY_L".utf8).write(to: left.appendingPathComponent("l.txt"))
        try Data("SAME".utf8).write(to: left.appendingPathComponent("s.txt"))
        try Data("SAME".utf8).write(to: right.appendingPathComponent("s.txt"))

        var reloaded = false
        let vm = SyncDirsViewModel(leftRoot: left, rightRoot: right, onReloadBoth: { reloaded = true })
        await vm.scan()
        #expect(vm.visibleEntries.count == 2)

        vm.showEqual = false
        #expect(vm.visibleEntries.count == 1)
        #expect(vm.visibleEntries[0].relativePath == "l.txt")

        let syncResult = await vm.applySync()
        #expect(syncResult?.copiedCount == 1)
        #expect(reloaded)
        #expect(FileManager.default.fileExists(atPath: right.appendingPathComponent("l.txt").path))
    }

    @Test("ChecksumViewModel: генерация .sha256 и верификация OK/MISMATCH")
    @MainActor
    func checksumViewModelFlow() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let sample = root.appendingPathComponent("data.txt")
        try Data("123456789".utf8).write(to: sample)

        let createVM = ChecksumViewModel(urls: [sample], baseDirectory: root)
        #expect(createVM.mode == .create)
        await createVM.generateManifest(saveToDisk: true)
        let manifestURL = root.appendingPathComponent("checksums.sha256")
        #expect(FileManager.default.fileExists(atPath: manifestURL.path))

        let verifyVM = ChecksumViewModel(urls: [manifestURL], baseDirectory: root)
        #expect(verifyVM.mode == .verify)
        await verifyVM.verify()
        #expect(verifyVM.verificationResults.first?.status == .ok)

        try Data("corrupted".utf8).write(to: sample)
        await verifyVM.verify()
        #expect(verifyVM.verificationResults.first?.status == .mismatch)

        // Повторное сохранение поверх существующего файла не перезаписывает без подтверждения.
        let overwriteVM = ChecksumViewModel(urls: [sample], baseDirectory: root)
        overwriteVM.manifestFileName = "checksums.sha256"
        await overwriteVM.generateManifest(saveToDisk: true)
        #expect(overwriteVM.pendingOverwriteURL == manifestURL)
        #expect(try String(contentsOf: manifestURL, encoding: .utf8).contains("15e2b0d3"))

        // Невалидное имя с path traversal отвергается.
        overwriteVM.manifestFileName = "../evil.sha256"
        await overwriteVM.generateManifest(saveToDisk: true)
        #expect(overwriteVM.errorMessage != nil)
        #expect(!FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("evil.sha256").path))

        // Явное подтверждение перезаписи обновляет манифест.
        overwriteVM.manifestFileName = "checksums.sha256"
        await overwriteVM.generateManifest(saveToDisk: true)
        await overwriteVM.confirmOverwriteManifest()
        #expect(overwriteVM.pendingOverwriteURL == nil)
        let updatedText = try String(contentsOf: manifestURL, encoding: .utf8)
        #expect(!updatedText.contains("15e2b0d3"))
    }
}
