import CoreModels
import Darwin
import Foundation
import os
import Testing
@testable import CoreFileSystem

@Suite("CoreFileSystem Tests")
struct CoreFileSystemTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderFS-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("VolumeInfoReader возвращает корневой том и ненулевое место на диске")
    func volumeInfoReaderRoot() throws {
        let reader = VolumeInfoReader()
        let volumes = reader.availableVolumes()
        #expect(!volumes.isEmpty)
        let root = try #require(volumes.first(where: { $0.url.path == "/" }))
        #expect(root.totalBytes > 0)
        #expect(root.availableBytes > 0)
    }

    @Test("LocalFileReader читает файлы, папки, права lstat, симлинки, скрытые и строку ..")
    func localFileReaderListingsAndMetadata() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let subDir = tempDir.appendingPathComponent("SubFolder")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let scriptURL = tempDir.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: scriptURL)
        #expect(Darwin.chmod(scriptURL.path, 0o755) == 0)

        let hiddenURL = tempDir.appendingPathComponent(".secret")
        try Data("hidden".utf8).write(to: hiddenURL)

        let linkURL = tempDir.appendingPathComponent("link_to_script")
        try FileManager.default.createSymbolicLink(atPath: linkURL.path, withDestinationPath: scriptURL.path)

        let reader = LocalFileReader()
        let visible = try await reader.readDirectory(at: tempDir, includeHidden: false)
        let visibleNames = Set(visible.map(\.name))

        #expect(visibleNames.contains(".."))
        #expect(visibleNames.contains("SubFolder"))
        #expect(visibleNames.contains("run.sh"))
        #expect(visibleNames.contains("link_to_script"))
        #expect(!visibleNames.contains(".secret"))

        let scriptItem = try #require(visible.first(where: { $0.name == "run.sh" }))
        #expect(scriptItem.permissions.isExecutable)
        #expect(scriptItem.size == 18)

        let linkItem = try #require(visible.first(where: { $0.name == "link_to_script" }))
        #expect(linkItem.isSymlink)
        #expect(linkItem.symlinkTarget == scriptURL.path)

        let all = try await reader.readDirectory(at: tempDir, includeHidden: true)
        #expect(all.contains(where: { $0.name == ".secret" && $0.isHidden }))

        let rootItems = try await reader.readDirectory(at: URL(fileURLWithPath: "/"), includeHidden: false)
        #expect(!rootItems.contains(where: { $0.isParentEntry }))
    }

    @Test("DirectorySizeCalculator считает размер папки, стрим и поддерживает отмену")
    func directorySizeCalculatorAndCancellation() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dirA = tempDir.appendingPathComponent("DirA")
        let dirB = tempDir.appendingPathComponent("DirB")
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        try Data(repeating: 1, count: 1024).write(to: dirA.appendingPathComponent("a.bin"))
        try Data(repeating: 2, count: 512).write(to: dirA.appendingPathComponent("b.bin"))
        try Data(repeating: 3, count: 2048).write(to: dirB.appendingPathComponent("c.bin"))

        // Симлинк на dirB не должен дублировать размер dirA.
        try FileManager.default.createSymbolicLink(
            atPath: dirA.appendingPathComponent("loop_link").path,
            withDestinationPath: dirB.path
        )

        let calculator = DirectorySizeCalculator()
        let sizeA = try await calculator.calculateSize(of: dirA)
        #expect(sizeA == 1536)

        var streamResults: [String: Int64] = [:]
        for try await (url, bytes) in calculator.calculateAllSizes(in: [dirA, dirB]) {
            streamResults[url.lastPathComponent] = bytes
        }
        #expect(streamResults["DirA"] == 1536)
        #expect(streamResults["DirB"] == 2048)

        let cancelledBeforeStart = Task<Int64, Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await calculator.calculateSize(of: dirA)
        }
        await #expect(throws: CancellationError.self) {
            _ = try await cancelledBeforeStart.value
        }

        // Проверка проброса отмены внутрь detached-задачи в процессе обхода большого дерева.
        let largeTree = tempDir.appendingPathComponent("LargeTree")
        try FileManager.default.createDirectory(at: largeTree, withIntermediateDirectories: true)
        let payload = Data(repeating: 7, count: 64)
        for folderIndex in 0..<25 {
            let sub = largeTree.appendingPathComponent("sub_\(folderIndex)")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            for fileIndex in 0..<100 {
                try payload.write(to: sub.appendingPathComponent("f_\(fileIndex).dat"))
            }
        }

        let inFlightTask = Task<Int64, Error> {
            try await calculator.calculateSize(of: largeTree)
        }
        try await Task.sleep(for: .milliseconds(2))
        inFlightTask.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await inFlightTask.value
        }
    }

    @Test("ExtendedAttributesManager записывает, читает и копирует xattr")
    func extendedAttributesRoundTrip() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let src = tempDir.appendingPathComponent("src.txt")
        let dst = tempDir.appendingPathComponent("dst.txt")
        try Data("hello".utf8).write(to: src)
        try Data("world".utf8).write(to: dst)

        let manager = ExtendedAttributesManager()
        let key = "com.maccommander.test.tag"
        let value = Data("important-value".utf8)

        try manager.setAttribute(named: key, value: value, at: src)
        let names = try manager.listAttributes(at: src)
        #expect(names.contains(key))
        #expect(try manager.getAttribute(named: key, at: src) == value)

        try manager.copyAttributes(from: src, to: dst)
        #expect(try manager.getAttribute(named: key, at: dst) == value)
    }

    @Test("WildcardMaskMatcher поддерживает несколько масок, * и ?")
    func wildcardMaskMatching() {
        let matcher = WildcardMaskMatcher(pattern: "*.mkv; invoice_*; log_?.txt")
        #expect(matcher.matches("movie.MKV"))
        #expect(matcher.matches("invoice_2026_01.pdf"))
        #expect(matcher.matches("log_1.txt"))
        #expect(!matcher.matches("log_12.txt"))
        #expect(!matcher.matches("notes.md"))

        let caseSensitive = WildcardMaskMatcher(pattern: "*.MKV", caseSensitive: true)
        #expect(caseSensitive.matches("video.MKV"))
        #expect(!caseSensitive.matches("video.mkv"))

        let emptyMatcher = WildcardMaskMatcher(pattern: "   ; ")
        #expect(emptyMatcher.matches("anything.dat"))
    }

    @Test("DirectoryWatcher реагирует на создание файла и корректно останавливается")
    func directoryWatcherDetectsChanges() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let eventCount = OSAllocatedUnfairLock<Int>(initialState: 0)
        let watcher = DirectoryWatcher(directoryURL: tempDir, debounceInterval: 0.05) {
            eventCount.withLock { $0 += 1 }
        }
        try watcher.start()
        defer { watcher.stop() }

        let fileURL = tempDir.appendingPathComponent("created.txt")
        try Data("trigger".utf8).write(to: fileURL)

        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if eventCount.withLock({ $0 > 0 }) {
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }

        #expect(eventCount.withLock { $0 > 0 })
        watcher.stop()
    }
}
