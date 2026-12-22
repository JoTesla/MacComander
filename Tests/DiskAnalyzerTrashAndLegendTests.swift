import CoreFileSystem
import CoreGraphics
import Foundation
import Testing
@testable import MacComanderUI

private final class TrashCallRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(urls: [URL], moveToTrash: Bool)] = []

    func record(urls: [URL], moveToTrash: Bool) {
        lock.lock()
        entries.append((urls, moveToTrash))
        lock.unlock()
    }

    var snapshot: [(urls: [URL], moveToTrash: Bool)] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

@Suite("DiskAnalyzerTrashAndLegendTests")
struct DiskAnalyzerTrashAndLegendTests {
    @Test("Файлы внутри Корзины удаляются безвозвратно, обычные — отправляются в Корзину")
    @MainActor
    func itemsInsideTrashDeletePermanentlyWhileRegularItemsMoveToTrash() async throws {
        let vm = DiskAnalyzerViewModel(cache: FolderSizeCache())
        let recorder = TrashCallRecorder()
        vm.deleteHandler = { urls, moveToTrash in
            recorder.record(urls: urls, moveToTrash: moveToTrash)
        }

        let trashChild = FolderSizeNode(
            url: DiskAnalyzerViewModel.userTrashURL.appendingPathComponent("demo_big_dir"),
            name: "demo_big_dir",
            isDirectory: true,
            sizeBytes: 100,
            itemCount: 1,
            modificationDate: Date()
        )
        let extTrashChild = FolderSizeNode(
            url: URL(fileURLWithPath: "/Volumes/External/.Trashes/501/old_dir"),
            name: "old_dir",
            isDirectory: true,
            sizeBytes: 100,
            itemCount: 1,
            modificationDate: Date()
        )
        let regularNode = FolderSizeNode(
            url: URL(fileURLWithPath: "/tmp/regular_demo_dir"),
            name: "regular_demo_dir",
            isDirectory: true,
            sizeBytes: 100,
            itemCount: 1,
            modificationDate: Date()
        )

        #expect(vm.isItemInTrash(trashChild))
        #expect(vm.isItemInTrash(extTrashChild))
        #expect(!vm.isItemInTrash(regularNode))

        vm.trashNode(trashChild)
        vm.trashNode(regularNode)
        for _ in 0..<50 {
            if vm.deletingNodeIDs.isEmpty && !vm.isScanning { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        let calls = recorder.snapshot
        #expect(calls.count == 2)
        #expect(calls[0].moveToTrash == false)
        #expect(calls[1].moveToTrash == true)
    }

    @Test("switchRoot сбрасывает старый currentNode при переходе на другую папку")
    @MainActor
    func switchRootClearsStaleCurrentNodeBeforeNewRootLoads() async throws {
        let dir1 = FileManager.default.temporaryDirectory.appendingPathComponent("mc-root1-\(UUID().uuidString)", isDirectory: true)
        let dir2 = FileManager.default.temporaryDirectory.appendingPathComponent("mc-root2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir2, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir1)
            try? FileManager.default.removeItem(at: dir2)
        }
        try Data(repeating: 1, count: 64).write(to: dir1.appendingPathComponent("a.bin"))

        let vm = DiskAnalyzerViewModel(cache: FolderSizeCache())
        vm.open(rootURL: dir1)
        for _ in 0..<50 {
            if !vm.isScanning && vm.currentNode != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(vm.currentNode?.url.standardizedFileURL == dir1.standardizedFileURL)

        vm.switchRoot(to: dir2)
        #expect(vm.currentNode == nil)
        vm.cancelScan()
    }

    @Test("canPlaceLabel отклоняет подписи, наезжающие на центральный круг Sunburst")
    func sunburstLabelRejectsOverlapWithCenterCircle() {
        let center = CGPoint(x: 200, y: 200)
        let exclusion: CGFloat = 70
        let overlapping = CGRect(x: 150, y: 190, width: 110, height: 18)
        let safeOuter = CGRect(x: 280, y: 190, width: 90, height: 18)

        #expect(!SunburstLayoutBuilder.canPlaceLabel(overlapping, among: [], center: center, centerExclusionRadius: exclusion))
        #expect(SunburstLayoutBuilder.canPlaceLabel(safeOuter, among: [], center: center, centerExclusionRadius: exclusion))
    }
}
