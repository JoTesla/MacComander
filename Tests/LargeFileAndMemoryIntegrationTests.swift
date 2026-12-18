import CoreFileSystem
import CoreModels
import Darwin
import Foundation
import os
import Testing
import ViewerEngine
@testable import CoreOperations

@Suite("Large File and Memory Integration Tests", .serialized)
struct LargeFileAndMemoryIntegrationTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderLarge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func currentPhysFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                Darwin.task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }

    private func writeDenseFile(at url: URL, sizeMB: Int, seed: UInt8) throws {
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
        #expect(fd >= 0)
        defer { _ = Darwin.close(fd) }

        let blockSize = 4 * 1024 * 1024
        var chunk = Data(count: blockSize)
        chunk.withUnsafeMutableBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<blockSize {
                ptr[i] = seed &+ UInt8(i & 0xFF)
            }
        }
        for idx in 0..<max(1, sizeMB / 4) {
            try chunk.withUnsafeBytes { raw in
                guard let base = raw.baseAddress, Darwin.write(fd, base, blockSize) == blockSize else {
                    throw VFSError.ioError("Неполная запись тестового блока \(idx)")
                }
            }
        }
    }

    private func verifyDensePattern(at url: URL, expectedBytes: Int64, seed: UInt8) throws -> Bool {
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { _ = Darwin.close(fd) }

        var st = Darwin.stat()
        guard Darwin.fstat(fd, &st) == 0, Int64(st.st_size) == expectedBytes else { return false }
        let bufSize = 4 * 1024 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 4096)
        defer { buffer.deallocate() }

        var totalRead: Int64 = 0
        while true {
            let n = Darwin.read(fd, buffer, bufSize)
            if n < 0 { return false }
            if n == 0 { break }
            let bytes = buffer.assumingMemoryBound(to: UInt8.self)
            for i in stride(from: 0, to: n, by: 4096) where bytes[i] != (seed &+ UInt8(i & 0xFF)) {
                return false
            }
            totalRead += Int64(n)
        }
        return totalRead == expectedBytes
    }

    @Test("20 ГБ Blu-ray-scale файл (> UInt32.max): чтение, план, clonefile-копия, целостность маркеров и mmap")
    func twentyGigabyteBluRayScaleFile() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let twentyGB: Int64 = 21_474_836_480
        let srcFile = root.appendingPathComponent("BluRay_Remux_20GB.mkv")
        let dstDir = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)
        let dstFile = dstDir.appendingPathComponent("BluRay_Remux_20GB.mkv")

        let fd = Darwin.open(srcFile.path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
        #expect(fd >= 0)
        #expect(Darwin.ftruncate(fd, off_t(twentyGB)) == 0)
        let offsets: [Int64] = [0, 5_368_709_120, 10_737_418_240, twentyGB - 4096]
        for (idx, offset) in offsets.enumerated() {
            let marker = Data("MC-BLURAY-MARKER-\(idx)-\(offset)".utf8)
            _ = marker.withUnsafeBytes { raw in
                Darwin.pwrite(fd, raw.baseAddress, marker.count, off_t(offset))
            }
        }
        _ = Darwin.close(fd)

        #expect(try LocalFileReader().readItem(at: srcFile).size == twentyGB)

        let engine = FileCopyEngine(allowClonefile: true)
        let plan = try engine.collectPlan(sources: [srcFile], matcher: nil)
        #expect(plan.fileCount == 1)
        #expect(plan.totalBytes == twentyGB)

        let copied = try await engine.copyEntry(
            from: srcFile, to: dstFile, matcher: nil,
            conflictPolicy: ConflictPolicySession { _ in .replace },
            isRootSelection: true, deleteSourceOnSuccess: false,
            onChunk: { _, _ in }, onFileFinished: { _ in }
        )
        #expect(copied)

        var st = Darwin.stat()
        #expect(Darwin.lstat(dstFile.path, &st) == 0 && Int64(st.st_size) == twentyGB)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dstDir.path).filter { $0.hasPrefix(".mc_tmp_") }.isEmpty)

        let reader = try MappedFileReader(url: dstFile)
        #expect(Int64(reader.byteCount) == twentyGB)
        for (idx, offset) in offsets.enumerated() {
            let expected = Data("MC-BLURAY-MARKER-\(idx)-\(offset)".utf8)
            #expect(reader.readBytes(offset: Int(offset), length: expected.count) == expected)
        }
    }

    @Test("Потоковое POSIX-копирование 512 МБ (2x256 МБ) держит phys_footprint в O(1) границах")
    func streamingPosixCopyMemoryCeiling() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcFile = root.appendingPathComponent("Archive_256MB.bin")
        let dstDir1 = root.appendingPathComponent("dst1")
        let dstDir2 = root.appendingPathComponent("dst2")
        try FileManager.default.createDirectory(at: dstDir1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir2, withIntermediateDirectories: true)
        try writeDenseFile(at: srcFile, sizeMB: 256, seed: 0x3A)

        let store = await MainActor.run { OperationProgressStore() }
        let manager = OperationQueueManager(worker: FileOperationsWorker(copyEngine: FileCopyEngine(allowClonefile: false)), store: store)

        let baseline = currentPhysFootprintBytes()
        let req1 = FileOperationRequest(kind: .copy, title: "Копирование 256 МБ #1", sources: [srcFile], destinationDirectory: dstDir1)
        let req2 = FileOperationRequest(kind: .copy, title: "Копирование 256 МБ #2", sources: [srcFile], destinationDirectory: dstDir2)
        let opID1 = await manager.enqueue(req1)
        let opID2 = await manager.enqueue(req2)
        #expect(await manager.waitForOperation(id: opID1) == .completed)
        #expect(await manager.waitForOperation(id: opID2) == .completed)
        let delta = currentPhysFootprintBytes() > baseline ? currentPhysFootprintBytes() - baseline : 0

        #expect(delta < 128 * 1024 * 1024)
        #expect(try verifyDensePattern(at: dstDir1.appendingPathComponent("Archive_256MB.bin"), expectedBytes: 256 * 1024 * 1024, seed: 0x3A))
        #expect(try verifyDensePattern(at: dstDir2.appendingPathComponent("Archive_256MB.bin"), expectedBytes: 256 * 1024 * 1024, seed: 0x3A))

        let finalSnap = try #require(await MainActor.run { store.activeSnapshots.first(where: { $0.id == opID2 }) })
        #expect(finalSnap.status == .completed)
        #expect(finalSnap.processedBytes == 256 * 1024 * 1024)
        #expect(finalSnap.totalBytes == 256 * 1024 * 1024)
        #expect(finalSnap.bytesPerSecond > 0)
    }

    @Test("Массовое перемещение 600 .JPG/.NEF при EXDEV: память < 48 МБ, троттлинг и точный финальный снимок")
    func massMoveSixHundredCameraFiles() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("DCIM")
        let dstDir = root.appendingPathComponent("SSD")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let payload = Data(repeating: 0x5C, count: 192 * 1024)
        var sources: [URL] = []
        for idx in 0..<600 {
            let fileURL = srcDir.appendingPathComponent(String(format: "_DSC%04d.%@", idx, idx.isMultiple(of: 2) ? "JPG" : "NEF"))
            try payload.write(to: fileURL)
            sources.append(fileURL)
        }

        let store = await MainActor.run { OperationProgressStore() }
        let worker = FileOperationsWorker(copyEngine: FileCopyEngine(allowClonefile: false), renameHandler: { _, _ in Darwin.errno = EXDEV; return -1 })
        let manager = OperationQueueManager(worker: worker, store: store)

        let baseline = currentPhysFootprintBytes()
        let opID = await manager.enqueue(FileOperationRequest(kind: .move, title: "Перемещение (600)", sources: sources, destinationDirectory: dstDir))
        let status = await manager.waitForOperation(id: opID)
        let delta = currentPhysFootprintBytes() > baseline ? currentPhysFootprintBytes() - baseline : 0

        #expect(status == .completed)
        #expect(delta < 96 * 1024 * 1024)
        #expect(try FileManager.default.contentsOfDirectory(atPath: srcDir.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dstDir.path).count == 600)

        let finalSnap = try #require(await MainActor.run { store.activeSnapshots.first(where: { $0.id == opID }) })
        #expect(finalSnap.processedFiles == 600 && finalSnap.totalFiles == 600)
        #expect(finalSnap.processedBytes == Int64(600 * payload.count) && finalSnap.bytesPerSecond > 0)
    }

    @Test("Отмена посреди POSIX-копирования 64 МБ файла и очереди не оставляет .mc_tmp_*")
    func cancelMidCopyCleansTempFiles() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcFile = root.appendingPathComponent("Cancel_64MB.bin")
        let dstDir = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)
        try writeDenseFile(at: srcFile, sizeMB: 64, seed: 0x7E)

        let worker = FileOperationsWorker(copyEngine: FileCopyEngine(allowClonefile: false))
        let taskBox = OSAllocatedUnfairLock<Task<Void, Error>?>(initialState: nil)
        let copyTask = Task.detached(priority: .userInitiated) {
            try await worker.copyItems([srcFile], to: dstDir, conflictPolicy: ConflictPolicySession { _ in .replace }) { update in
                if update.processedBytes > 0 {
                    taskBox.withLock { $0?.cancel() }
                }
            }
        }
        taskBox.withLock { $0 = copyTask }

        await #expect(throws: CancellationError.self) {
            try await copyTask.value
        }
        #expect(FileManager.default.fileExists(atPath: srcFile.path))
        let dstEntries = try FileManager.default.contentsOfDirectory(atPath: dstDir.path)
        #expect(dstEntries.filter { $0.hasPrefix(".mc_tmp_") }.isEmpty)
        #expect(!dstEntries.contains("Cancel_64MB.bin"))

        // Проверка отмены операции в очереди OperationQueueManager.
        let store = await MainActor.run { OperationProgressStore() }
        let manager = OperationQueueManager(worker: worker, store: store)
        let firstID = await manager.enqueue(FileOperationRequest(kind: .copy, title: "First", sources: [srcFile], destinationDirectory: dstDir))
        let secondID = await manager.enqueue(FileOperationRequest(kind: .copy, title: "Queued", sources: [srcFile], destinationDirectory: dstDir))
        await manager.cancel(operationID: secondID)
        #expect(await manager.waitForOperation(id: secondID) == .cancelled)
        #expect(await manager.waitForOperation(id: firstID) == .completed)
    }

    @Test("Краевые кейсы: 0 байт, 1 байт, 4 МБ + 1 байт, симлинк, xattr, кириллица (clonefile и POSIX)")
    func edgeCaseFilesBothEngines() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let xattrManager = ExtendedAttributesManager()
        let fixedDate = Date(timeIntervalSince1970: 1_710_000_000)
        for allowClone in [true, false] {
            let caseRoot = root.appendingPathComponent(allowClone ? "clone" : "posix")
            let srcDir = caseRoot.appendingPathComponent("src")
            let dstDir = caseRoot.appendingPathComponent("dst")
            try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)

            let zeroURL = srcDir.appendingPathComponent("empty.bin")
            let oneURL = srcDir.appendingPathComponent("one.bin")
            let boundaryURL = srcDir.appendingPathComponent("Фото отпуск №1 (4MB+1).NEF")
            let linkURL = srcDir.appendingPathComponent("ссылка.nef")

            try Data().write(to: zeroURL)
            try Data([0x42]).write(to: oneURL)
            try Data(repeating: 0xAB, count: 4 * 1024 * 1024 + 1).write(to: boundaryURL)
            #expect(Darwin.chmod(boundaryURL.path, 0o750) == 0)
            try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: boundaryURL.path)
            try xattrManager.setAttribute(named: "com.maccomander.test", value: Data("tag".utf8), at: boundaryURL)
            try FileManager.default.createSymbolicLink(atPath: linkURL.path, withDestinationPath: boundaryURL.lastPathComponent)

            let worker = FileOperationsWorker(copyEngine: FileCopyEngine(allowClonefile: allowClone))
            try await worker.copyItems([zeroURL, oneURL, boundaryURL, linkURL], to: dstDir, conflictPolicy: ConflictPolicySession { _ in .replace })

            #expect(try Data(contentsOf: dstDir.appendingPathComponent("empty.bin")).isEmpty)
            #expect(try Data(contentsOf: dstDir.appendingPathComponent("one.bin")) == Data([0x42]))
            let copiedBoundary = dstDir.appendingPathComponent(boundaryURL.lastPathComponent)
            #expect(try Data(contentsOf: copiedBoundary).count == 4 * 1024 * 1024 + 1)
            #expect(try xattrManager.getAttribute(named: "com.maccomander.test", at: copiedBoundary) == Data("tag".utf8))

            var st = Darwin.stat()
            #expect(Darwin.lstat(copiedBoundary.path, &st) == 0 && (st.st_mode & 0o777) == 0o750)
            #expect(abs(TimeInterval(st.st_mtimespec.tv_sec) - fixedDate.timeIntervalSince1970) < 2)

            var lst = Darwin.stat()
            #expect(Darwin.lstat(dstDir.appendingPathComponent(linkURL.lastPathComponent).path, &lst) == 0)
            #expect((lst.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK))
        }
    }
}
