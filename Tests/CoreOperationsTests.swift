import CoreFileSystem
import CoreModels
import Darwin
import Foundation
import Testing
@testable import CoreOperations

@Suite("CoreOperations Tests")
struct CoreOperationsTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderOps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, text: String, mtime: Date? = nil) throws {
        try Data(text.utf8).write(to: url)
        if let mtime {
            try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
        }
    }

    @Test("Копирование сохраняет содержимое, права 0o755, дату, симлинк, xattr и фильтр по маске")
    func copyPreservesMetadataAndMask() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src")
        let dstDir = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let scriptURL = srcDir.appendingPathComponent("run.sh")
        let content = Data("#!/bin/sh\necho hi\n".utf8)
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        try content.write(to: scriptURL)
        #expect(Darwin.chmod(scriptURL.path, 0o755) == 0)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: scriptURL.path)

        let xattrManager = ExtendedAttributesManager()
        try xattrManager.setAttribute(named: "com.maccommander.ops", value: Data("meta".utf8), at: scriptURL)

        let linkURL = srcDir.appendingPathComponent("link.sh")
        try FileManager.default.createSymbolicLink(atPath: linkURL.path, withDestinationPath: scriptURL.path)
        try writeFile(srcDir.appendingPathComponent("notes.log"), text: "skip")

        let worker = FileOperationsWorker()
        try await worker.copyItems([srcDir], to: dstDir, mask: "*.sh", conflictPolicy: ConflictPolicySession { _ in .replace })

        let copiedScript = dstDir.appendingPathComponent("src/run.sh")
        #expect(try Data(contentsOf: copiedScript) == content)
        #expect(try xattrManager.getAttribute(named: "com.maccommander.ops", at: copiedScript) == Data("meta".utf8))

        var st = Darwin.stat()
        #expect(Darwin.lstat(copiedScript.path, &st) == 0)
        #expect((st.st_mode & 0o777) == 0o755)
        #expect(abs(TimeInterval(st.st_mtimespec.tv_sec) - fixedDate.timeIntervalSince1970) < 2)

        var lst = Darwin.stat()
        #expect(Darwin.lstat(dstDir.appendingPathComponent("src/link.sh").path, &lst) == 0)
        #expect((lst.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK))
        #expect(!FileManager.default.fileExists(atPath: dstDir.appendingPathComponent("src/notes.log").path))
    }

    @Test("Интеграционная проверка всех 6 режимов конфликтов на диске")
    func conflictModesOnDisk() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let src = root.appendingPathComponent("src")
        let dst = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)

        let worker = FileOperationsWorker()
        let oldDate = Date(timeIntervalSince1970: 1_000)
        let newDate = Date(timeIntervalSince1970: 2_000)
        let sFile = src.appendingPathComponent("doc.txt")
        let dFile = dst.appendingPathComponent("doc.txt")

        try writeFile(sFile, text: "NEW", mtime: newDate)
        try writeFile(dFile, text: "OLD", mtime: oldDate)
        try await worker.copyItems([sFile], to: dst, conflictPolicy: ConflictPolicySession { _ in .skip })
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "OLD")

        try await worker.copyItems([sFile], to: dst, conflictPolicy: ConflictPolicySession { _ in .replace })
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "NEW")

        try writeFile(dFile, text: "KEEP", mtime: newDate)
        try await worker.copyItems([sFile], to: dst, conflictPolicy: ConflictPolicySession { _ in .rename("renamed.txt") })
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "KEEP")
        #expect(try String(contentsOf: dst.appendingPathComponent("renamed.txt"), encoding: .utf8) == "NEW")

        // overwriteOlder: источник старше -> skip, источник новее -> replace
        try writeFile(sFile, text: "OLDER", mtime: oldDate)
        try writeFile(dFile, text: "NEWER", mtime: newDate)
        try await worker.copyItems([sFile], to: dst, conflictPolicy: ConflictPolicySession { _ in .overwriteOlder })
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "NEWER")

        try writeFile(sFile, text: "FRESH", mtime: newDate)
        try writeFile(dFile, text: "STALE", mtime: oldDate)
        try await worker.copyItems([sFile], to: dst, conflictPolicy: ConflictPolicySession { _ in .overwriteOlder })
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "FRESH")

        // skipAll и replaceAll на двух файлах
        let s2 = src.appendingPathComponent("two.txt")
        let d2 = dst.appendingPathComponent("two.txt")
        try writeFile(s2, text: "S2", mtime: newDate)
        try writeFile(d2, text: "D2", mtime: oldDate)
        try writeFile(dFile, text: "D1", mtime: oldDate)

        try await worker.copyItems([sFile, s2], to: dst, conflictPolicy: ConflictPolicySession { _ in .skipAll })
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "D1")
        #expect(try String(contentsOf: d2, encoding: .utf8) == "D2")

        try await worker.copyItems([sFile, s2], to: dst, conflictPolicy: ConflictPolicySession { _ in .replaceAll })
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "FRESH")
        #expect(try String(contentsOf: d2, encoding: .utf8) == "S2")
    }

    @Test("Move с конфликтом skip и overwriteOlder НЕ теряет источник")
    func movePreservesSourceOnSkip() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let src = root.appendingPathComponent("src")
        let dst = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)

        let sFile = src.appendingPathComponent("keep.txt")
        let dFile = dst.appendingPathComponent("keep.txt")
        try writeFile(sFile, text: "SRC_DATA", mtime: Date(timeIntervalSince1970: 1_000))
        try writeFile(dFile, text: "DST_DATA", mtime: Date(timeIntervalSince1970: 2_000))

        let worker = FileOperationsWorker()
        try await worker.moveItems([sFile], to: dst, conflictPolicy: ConflictPolicySession { _ in .skip })
        #expect(FileManager.default.fileExists(atPath: sFile.path))
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "DST_DATA")

        try await worker.moveItems([sFile], to: dst, conflictPolicy: ConflictPolicySession { _ in .overwriteOlder })
        #expect(FileManager.default.fileExists(atPath: sFile.path))
        #expect(try String(contentsOf: dFile, encoding: .utf8) == "DST_DATA")
    }

    @Test("Защита от копирования файла на себя и папки внутрь самой себя")
    func selfCopyAndRecursionGuard() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("self.txt")
        try writeFile(file, text: "SAFE")
        let worker = FileOperationsWorker()

        await #expect(throws: VFSError.self) {
            try await worker.copyItems([file], to: root, conflictPolicy: ConflictPolicySession { _ in .replace })
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "SAFE")

        let folder = root.appendingPathComponent("parent")
        let sub = folder.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        await #expect(throws: VFSError.self) {
            try await worker.copyItems([folder], to: sub, conflictPolicy: ConflictPolicySession { _ in .replace })
        }
    }

    @Test("Перемещение F6, вложенное создание F7, переименование и удаление")
    func moveCreateRenameDelete() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let worker = FileOperationsWorker()
        let nestedDir = try worker.createDirectory(named: "2026/12/Project_A", in: root)
        #expect(FileManager.default.fileExists(atPath: nestedDir.path))

        let fileURL = root.appendingPathComponent("alpha.txt")
        try writeFile(fileURL, text: "move me")

        try await worker.moveItems([fileURL], to: nestedDir, conflictPolicy: ConflictPolicySession { _ in .replace })
        let movedURL = nestedDir.appendingPathComponent("alpha.txt")
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(try String(contentsOf: movedURL, encoding: .utf8) == "move me")

        let renamedURL = try worker.renameItem(at: movedURL, toNewName: "beta.txt")
        #expect(FileManager.default.fileExists(atPath: renamedURL.path))
        try worker.deleteItems([renamedURL], moveToTrash: false)
        #expect(!FileManager.default.fileExists(atPath: renamedURL.path))
    }

    @Test("OperationQueueManager + OperationProgressStore выполняют копирование")
    @MainActor
    func queueManagerAndProgressStore() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcFile = root.appendingPathComponent("big.bin")
        let dstDir = root.appendingPathComponent("out")
        try Data(repeating: 42, count: 2_500_000).write(to: srcFile)

        let store = OperationProgressStore()
        let manager = OperationQueueManager(store: store)
        let request = FileOperationRequest(
            kind: .copy,
            title: "Копирование big.bin",
            sources: [srcFile],
            destinationDirectory: dstDir
        )
        let opID = await manager.enqueue(request)

        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if store.activeSnapshots.first(where: { $0.id == opID })?.status == .completed { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let snapshot = try #require(store.activeSnapshots.first(where: { $0.id == opID }))
        #expect(snapshot.status == .completed)
        #expect(snapshot.fractionCompleted == 1.0)
        #expect(FileManager.default.fileExists(atPath: dstDir.appendingPathComponent("big.bin").path))
    }
}
