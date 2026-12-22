import CoreFileSystem
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Progressive Disk Scan Tests", .serialized)
struct ProgressiveDiskScanTests {
    @Test("FolderSizeCache отдаёт живые промежуточные снимки с pendingPaths до завершения скана")
    func emitsLiveSnapshotsBeforeCompletion() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MC-LiveScan-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data(repeating: 0xAA, count: 1000).write(to: root.appendingPathComponent("root_file.bin"))
        let expectedSubdirs = ["alpha", "beta", "gamma"]
        for (idx, name) in expectedSubdirs.enumerated() {
            let sub = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data(repeating: UInt8(idx + 1), count: (idx + 1) * 2048).write(to: sub.appendingPathComponent("payload.bin"))
        }

        let cache = FolderSizeCache()
        let stream = await cache.scanDirectoryTree(at: root, forceRefresh: true)
        var updates: [FolderScanProgress] = []
        for try await progress in stream {
            updates.append(progress)
        }

        let liveUpdates = updates.filter { !$0.isComplete && $0.rootSnapshot != nil }
        #expect(!liveUpdates.isEmpty)
        #expect(liveUpdates.contains { !$0.scanningPaths.isEmpty })

        let final = try #require(updates.last)
        #expect(final.isComplete)
        #expect(final.scanningPaths.isEmpty)
        #expect(final.scannedFiles == 4)
        #expect(final.scannedBytes == 1000 + 2048 + 4096 + 6144)

        let rootNode = try #require(final.rootSnapshot)
        #expect(rootNode.children.count == 4)
        #expect(rootNode.children.first?.name == "gamma")
    }

    @Test("DiskAnalyzerViewModel очищает scanningPaths и сортирует папки по убыванию после скана")
    @MainActor
    func viewModelCompletesProgressiveScanCleanly() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MC-LiveVM-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let small = root.appendingPathComponent("small", isDirectory: true)
        let large = root.appendingPathComponent("large", isDirectory: true)
        try fm.createDirectory(at: small, withIntermediateDirectories: true)
        try fm.createDirectory(at: large, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 512).write(to: small.appendingPathComponent("s.bin"))
        try Data(repeating: 2, count: 8192).write(to: large.appendingPathComponent("l.bin"))

        let vm = DiskAnalyzerViewModel(cache: FolderSizeCache())
        vm.open(rootURL: root)
        for _ in 0..<80 {
            if !vm.isScanning && vm.currentNode != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!vm.isScanning)
        #expect(vm.scanningPaths.isEmpty)
        #expect(vm.currentNode?.children.map(\.name) == ["large", "small"])
    }
}
