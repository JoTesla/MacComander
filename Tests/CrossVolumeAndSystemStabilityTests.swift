import CoreModels
import Darwin
import Foundation
import os
import Testing
@testable import CoreFileSystem
@testable import CoreOperations
@testable import MacComanderUI

@Suite("Cross-Volume and System Stability Tests", .serialized)
struct CrossVolumeAndSystemStabilityTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderCross-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func runProcess(_ executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let errPipe = Pipe()
        process.standardOutput = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw VFSError.ioError("\(executable) failed (\(process.terminationStatus)): \(errText)")
        }
    }

    @Test("Межтомовый EXDEV batch-move 120 файлов: монотонный прогресс и защита пропущенных источников")
    func crossVolumeExdevBatchMoveAndConflicts() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src")
        let dstDir = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let payload = Data(repeating: 0x33, count: 64 * 1024)
        var sources: [URL] = []
        for idx in 0..<120 {
            let fileURL = srcDir.appendingPathComponent("file_\(idx).dat")
            try payload.write(to: fileURL)
            sources.append(fileURL)
        }

        let updatesBox = OSAllocatedUnfairLock<[OperationProgressUpdate]>(initialState: [])
        let worker = FileOperationsWorker(
            copyEngine: FileCopyEngine(allowClonefile: false),
            renameHandler: { _, _ in Darwin.errno = EXDEV; return -1 }
        )

        try await worker.moveItems(sources, to: dstDir, conflictPolicy: ConflictPolicySession { _ in .replace }) { update in
            updatesBox.withLock { $0.append(update) }
        }

        let updates = updatesBox.withLock { $0 }
        #expect(!updates.isEmpty)
        var prevFiles = 0
        var prevBytes: Int64 = 0
        for update in updates {
            #expect(update.totalFiles == 120)
            #expect(update.processedFiles >= prevFiles)
            #expect(update.processedBytes >= prevBytes)
            prevFiles = update.processedFiles
            prevBytes = update.processedBytes
        }
        #expect(prevFiles == 120)
        #expect(prevBytes == Int64(120 * payload.count))
        #expect(try FileManager.default.contentsOfDirectory(atPath: srcDir.path).isEmpty)

        // Проверка конфликтов при EXDEV move: skip сохраняет исходник, rename переименовывает, overwriteOlder заменяет по дате.
        let conflictSrc = root.appendingPathComponent("csrc")
        let conflictDst = root.appendingPathComponent("cdst")
        try FileManager.default.createDirectory(at: conflictSrc, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: conflictDst, withIntermediateDirectories: true)

        let skipSrc = conflictSrc.appendingPathComponent("keep.txt")
        let skipDst = conflictDst.appendingPathComponent("keep.txt")
        let renSrc = conflictSrc.appendingPathComponent("ren.txt")
        let renDst = conflictDst.appendingPathComponent("ren.txt")
        let oldSrc = conflictSrc.appendingPathComponent("older.txt")
        let oldDst = conflictDst.appendingPathComponent("older.txt")

        try Data("new-skip".utf8).write(to: skipSrc)
        try Data("existing".utf8).write(to: skipDst)
        try Data("new-ren".utf8).write(to: renSrc)
        try Data("existing-ren".utf8).write(to: renDst)
        try Data("newer-data".utf8).write(to: oldSrc)
        try Data("stale-data".utf8).write(to: oldDst)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: oldDst.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_750_000_000)], ofItemAtPath: oldSrc.path)

        try await worker.moveItems([skipSrc], to: conflictDst, conflictPolicy: ConflictPolicySession { _ in .skip })
        #expect(FileManager.default.fileExists(atPath: skipSrc.path))
        #expect(try Data(contentsOf: skipDst) == Data("existing".utf8))

        try await worker.moveItems([renSrc], to: conflictDst, conflictPolicy: ConflictPolicySession { _ in .rename("ren_2.txt") })
        #expect(!FileManager.default.fileExists(atPath: renSrc.path))
        #expect(try Data(contentsOf: conflictDst.appendingPathComponent("ren_2.txt")) == Data("new-ren".utf8))

        try await worker.moveItems([oldSrc], to: conflictDst, conflictPolicy: ConflictPolicySession { _ in .overwriteOlder })
        #expect(!FileManager.default.fileExists(atPath: oldSrc.path))
        #expect(try Data(contentsOf: oldDst) == Data("newer-data".utf8))
    }

    @Test("Реальный ExFAT том через hdiutil: diskSpace > 0 и межтомовый перенос APFS <-> ExFAT")
    func realMountedExFATVolumeSpaceAndMove() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dmgURL = root.appendingPathComponent("test_exfat.dmg")
        let mountURL = root.appendingPathComponent("exfat_mount")
        let apfsSrc = root.appendingPathComponent("apfs_src")
        let apfsReturn = root.appendingPathComponent("apfs_return")
        try FileManager.default.createDirectory(at: mountURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apfsSrc, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apfsReturn, withIntermediateDirectories: true)

        try runProcess("/usr/bin/hdiutil", arguments: ["create", "-size", "32m", "-fs", "ExFAT", "-volname", "MCExFATTest", "-ov", dmgURL.path])
        try runProcess("/usr/bin/hdiutil", arguments: ["attach", dmgURL.path, "-nobrowse", "-mountpoint", mountURL.path])
        defer {
            _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", mountURL.path, "-force"])
        }

        let space = VolumeInfoReader().diskSpace(at: mountURL)
        #expect(space.availableBytes > 0)
        #expect(space.totalBytes > 20_000_000)

        var sources: [URL] = []
        let payload = Data(repeating: 0x4D, count: 64 * 1024)
        for idx in 0..<20 {
            let fileURL = apfsSrc.appendingPathComponent("photo_\(idx).JPG")
            try payload.write(to: fileURL)
            sources.append(fileURL)
        }

        let updatesBox = OSAllocatedUnfairLock<[OperationProgressUpdate]>(initialState: [])
        let worker = FileOperationsWorker()
        try await worker.moveItems(sources, to: mountURL, conflictPolicy: ConflictPolicySession { _ in .replace }) { update in
            updatesBox.withLock { $0.append(update) }
        }

        let updates = updatesBox.withLock { $0 }
        #expect(updates.allSatisfy { $0.totalFiles == 20 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: apfsSrc.path).isEmpty)

        let exfatFiles = (0..<20).map { mountURL.appendingPathComponent("photo_\($0).JPG") }
        for file in exfatFiles {
            #expect(try Data(contentsOf: file) == payload)
        }

        try await worker.moveItems(exfatFiles, to: apfsReturn, conflictPolicy: ConflictPolicySession { _ in .replace })
        for idx in 0..<20 {
            #expect(!FileManager.default.fileExists(atPath: exfatFiles[idx].path))
            #expect(try Data(contentsOf: apfsReturn.appendingPathComponent("photo_\(idx).JPG")) == payload)
        }
    }

    @Test("VolumeInfoReader.resolveDiskSpace корректно обрабатывает нулевой importantUsage на exFAT")
    func resolveDiskSpaceEdgeCases() {
        let fromStandard = VolumeInfoReader.resolveDiskSpace(
            importantUsage: 0,
            standardAvailable: 123_456,
            totalCapacity: 1_000_000,
            statfsFallback: { (999, 999) }
        )
        #expect(fromStandard.available == 123_456)
        #expect(fromStandard.total == 1_000_000)

        let fromStatfs = VolumeInfoReader.resolveDiskSpace(
            importantUsage: 0,
            standardAvailable: 0,
            totalCapacity: 0,
            statfsFallback: { (456_789, 2_000_000) }
        )
        #expect(fromStatfs.available == 456_789)
        #expect(fromStatfs.total == 2_000_000)

        let actuallyFull = VolumeInfoReader.resolveDiskSpace(
            importantUsage: 0,
            standardAvailable: nil,
            totalCapacity: 500_000,
            statfsFallback: { (0, 500_000) }
        )
        #expect(actuallyFull.available == 0)
        #expect(actuallyFull.total == 500_000)
    }

    @Test("DirectoryWatcher коалесцирует шторм событий и не теряет O_EVTONLY FD")
    func directoryWatcherCoalescingAndFDStability() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let fireCount = OSAllocatedUnfairLock<Int>(initialState: 0)
        let watcher = DirectoryWatcher(directoryURL: root, debounceInterval: 0.2) {
            fireCount.withLock { $0 += 1 }
        }
        try watcher.start()

        for idx in 0..<150 {
            try Data([UInt8(idx & 0xFF)]).write(to: root.appendingPathComponent("f_\(idx).tmp"))
        }
        try await Task.sleep(for: .milliseconds(350))
        watcher.stop()
        #expect(fireCount.withLock { $0 } <= 8)

        let fdCountBefore = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0
        for _ in 0..<80 {
            let cycleWatcher = DirectoryWatcher(directoryURL: root, debounceInterval: 0.1) {}
            cycleWatcher.startAsync()
            cycleWatcher.stop()
        }
        try await Task.sleep(for: .milliseconds(100))
        let fdCountAfter = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0
        #expect(fdCountAfter - fdCountBefore <= 2)
    }

    @Test("BlockingIOExecutor ограничивает параллелизм пулом (<= 6)")
    func blockingIOExecutorConcurrencyLimit() async throws {
        let active = OSAllocatedUnfairLock<Int>(initialState: 0)
        let maxSeen = OSAllocatedUnfairLock<Int>(initialState: 0)

        try await withThrowingTaskGroup(of: Int.self) { group in
            for idx in 0..<40 {
                group.addTask {
                    try await BlockingIOExecutor.run(label: "test.pool.\(idx)") { _ in
                        let current = active.withLock { count -> Int in
                            count += 1
                            return count
                        }
                        maxSeen.withLock { peak in
                            if current > peak { peak = current }
                        }
                        Thread.sleep(forTimeInterval: 0.02)
                        active.withLock { $0 -= 1 }
                        return idx
                    }
                }
            }
            var total = 0
            for try await _ in group {
                total += 1
            }
            #expect(total == 40)
        }
        #expect(maxSeen.withLock { $0 } <= 6)
    }

    @MainActor
    @Test("FileIconCache возвращает тот же экземпляр NSImage, а OperationProgressStore ограничивает историю")
    func iconCacheReuseAndProgressStoreLimit() {
        let item = FileItem(
            name: "IMG_0001.NEF",
            isDirectory: false,
            isSymlink: false,
            isHidden: false,
            isParentEntry: false,
            size: 50_000_000,
            modificationDate: Date(),
            permissions: FilePermissions(mode: 0o644),
            location: .local(URL(fileURLWithPath: "/tmp/IMG_0001.NEF"))
        )
        let first = FileIconCache.shared.icon(for: item, size: 16)
        let second = FileIconCache.shared.icon(for: item, size: 16)
        #expect(first === second)

        let store = OperationProgressStore()
        for idx in 0..<2 {
            store.upsert(OperationProgressSnapshot(id: UUID(), kind: .copy, title: "Run \(idx)", status: .running))
        }
        for idx in 0..<35 {
            store.upsert(OperationProgressSnapshot(id: UUID(), kind: .move, title: "Done \(idx)", status: .completed))
        }
        #expect(store.activeSnapshots.count == 22)
        #expect(store.activeSnapshots.filter { $0.status == .running }.count == 2)
    }
}
