import CoreFileSystem
import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("FolderSizeCache & Disk Analyzer Tests", .serialized)
struct FolderSizeCacheTests {

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-FolderCache-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeBytes(_ count: Int, to url: URL) throws {
        try Data(repeating: 0x41, count: count).write(to: url)
    }

    @Test("Рекурсивное кэширование дерева 3 уровней и мгновенный доступ к вложенным папкам")
    func recursiveCachingAndInstantLookup() async throws {
        let root = try makeTempDir("Tree")
        defer { try? FileManager.default.removeItem(at: root) }

        let alpha = root.appendingPathComponent("alpha", isDirectory: true)
        let alphaSub = alpha.appendingPathComponent("sub", isDirectory: true)
        let beta = root.appendingPathComponent("beta", isDirectory: true)
        try FileManager.default.createDirectory(at: alphaSub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: beta, withIntermediateDirectories: true)

        try writeBytes(1_000, to: root.appendingPathComponent("root.bin"))
        try writeBytes(2_500, to: alpha.appendingPathComponent("a.bin"))
        try writeBytes(4_000, to: alphaSub.appendingPathComponent("deep.bin"))
        try writeBytes(500, to: beta.appendingPathComponent("b.bin"))

        let cache = FolderSizeCache()
        var finalNode: FolderSizeNode?
        for try await progress in await cache.scanDirectoryTree(at: root, forceRefresh: false) {
            if progress.isComplete {
                finalNode = progress.rootSnapshot
            }
        }

        let tree = try #require(finalNode)
        #expect(tree.sizeBytes == 8_000)
        #expect(tree.itemCount == 4)
        #expect(await cache.cachedSize(for: alpha) == 6_500)
        #expect(await cache.cachedSize(for: alphaSub) == 4_000)
        #expect(await cache.cachedSize(for: beta) == 500)

        let alphaTree = try #require(await cache.buildTree(at: alpha, maxDepth: 3))
        #expect(alphaTree.sizeBytes == 6_500)
        #expect(alphaTree.children.first?.name == "sub")
    }

    @Test("Инвалидация ветки, выборочное обновление mtime и invalidateAll")
    func invalidationAndSelectiveBranchRefresh() async throws {
        let root = try makeTempDir("Refresh")
        defer { try? FileManager.default.removeItem(at: root) }

        let branchA = root.appendingPathComponent("branchA", isDirectory: true)
        let branchB = root.appendingPathComponent("branchB", isDirectory: true)
        try FileManager.default.createDirectory(at: branchA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: branchB, withIntermediateDirectories: true)
        try writeBytes(1_000, to: branchA.appendingPathComponent("one.bin"))
        try writeBytes(2_000, to: branchB.appendingPathComponent("two.bin"))

        let cache = FolderSizeCache()
        for try await _ in await cache.scanDirectoryTree(at: root, forceRefresh: true) {}
        #expect(await cache.cachedSize(for: root) == 3_000)

        // Без изменений — пустая карта обновлений
        let untouched = try await cache.refreshChangedBranches(under: root)
        #expect(untouched.isEmpty)

        // Добавляем файл в branchA — mtime branchA меняется
        try await Task.sleep(for: .milliseconds(50))
        try writeBytes(3_000, to: branchA.appendingPathComponent("extra.bin"))
        let updated = try await cache.refreshChangedBranches(under: root)
        #expect(!updated.isEmpty)
        #expect(await cache.cachedSize(for: branchA) == 4_000)
        #expect(await cache.cachedSize(for: branchB) == 2_000)
        #expect(await cache.cachedSize(for: root) == 6_000)

        // Явная инвалидация сбрасывает ветку и предка, сохраняя соседнюю ветку
        await cache.invalidate(url: branchA)
        #expect(await cache.cachedSize(for: branchA) == nil)
        #expect(await cache.cachedSize(for: root) == nil)
        #expect(await cache.cachedSize(for: branchB) == 2_000)

        await cache.invalidateAll()
        #expect(await cache.cachedSize(for: branchB) == nil)
    }

    @Test("Отмена сканирования завершает стрим с CancellationError без зависания")
    func scanCancellation() async throws {
        let root = try makeTempDir("Cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        for i in 0..<40 {
            let sub = root.appendingPathComponent("dir_\(i)", isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            for j in 0..<10 {
                try writeBytes(32, to: sub.appendingPathComponent("f_\(j).txt"))
            }
        }

        let cache = FolderSizeCache()
        let task = Task {
            for try await _ in await cache.scanDirectoryTree(at: root, forceRefresh: true) {
                try Task.checkCancellation()
            }
        }
        task.cancel()
        do {
            try await task.value
        } catch is CancellationError {
            #expect(true)
        }
        #expect(task.isCancelled)
    }

    @Test("Симлинк на родительскую папку и файл не зацикливаются и дают 0 байт")
    func symlinkCycleSafety() async throws {
        let root = try makeTempDir("Symlink")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("real.bin")
        try writeBytes(1_024, to: file)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("loop"),
            withDestinationURL: root
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("file_link"),
            withDestinationURL: file
        )

        let cache = FolderSizeCache()
        for try await _ in await cache.scanDirectoryTree(at: root, forceRefresh: true) {}
        #expect(await cache.cachedSize(for: root) == 1_024)
    }

    @Test("SunburstLayoutBuilder.buildSegments, hitTest и ThemedTableViews.sizeBarFractions")
    @MainActor
    func sunburstAndSizeBars() {
        let now = Date()
        let small = FolderSizeNode(url: URL(fileURLWithPath: "/r/small"), name: "small", isDirectory: false, sizeBytes: 250, itemCount: 1, modificationDate: now)
        let bigChild = FolderSizeNode(url: URL(fileURLWithPath: "/r/big/c"), name: "c", isDirectory: false, sizeBytes: 750, itemCount: 1, modificationDate: now)
        let big = FolderSizeNode(url: URL(fileURLWithPath: "/r/big"), name: "big", isDirectory: true, sizeBytes: 750, itemCount: 1, modificationDate: now, children: [bigChild])
        let root = FolderSizeNode(url: URL(fileURLWithPath: "/r"), name: "r", isDirectory: true, sizeBytes: 1_000, itemCount: 2, modificationDate: now, children: [big, small])

        let segments = SunburstLayoutBuilder.buildSegments(root: root, maxRings: 4)
        #expect(segments.count == 3)
        let center = CGPoint(x: 200, y: 200)
        // Правая верхняя точка в первом кольце попадает в сектор "big" (0...270 град от -90 град)
        let hitBig = SunburstLayoutBuilder.hitTest(
            point: CGPoint(x: 280, y: 200),
            center: center,
            innerRadius: 60,
            ringWidth: 35,
            segments: segments
        )
        #expect(hitBig?.node.name == "big")

        let parentEntry = FileItem.parentEntry(at: .local(URL(fileURLWithPath: "/")))
        let f1 = FileItem(name: "huge.bin", isDirectory: false, size: 1_000, modificationDate: now, permissions: FilePermissions(mode: 0o644), location: .local(URL(fileURLWithPath: "/r/huge.bin")))
        let f2 = FileItem(name: "half.bin", isDirectory: false, size: 500, modificationDate: now, permissions: FilePermissions(mode: 0o644), location: .local(URL(fileURLWithPath: "/r/half.bin")))
        let disabled = ThemedTableViews.sizeBarFractions(for: [parentEntry, f1, f2], enabled: false)
        #expect(disabled.isEmpty)
        let fractions = ThemedTableViews.sizeBarFractions(for: [parentEntry, f1, f2], enabled: true)
        #expect(fractions[parentEntry.id] == nil)
        #expect(fractions[f1.id] == 1.0)
        #expect(fractions[f2.id] == 0.5)
    }

    @Test("FilePaneViewModel автосортирует по размеру по убыванию после получения размеров папок")
    @MainActor
    func autoSortBySizeDescending() async throws {
        let root = try makeTempDir("AutoSort")
        defer { try? FileManager.default.removeItem(at: root) }
        let smallDir = root.appendingPathComponent("a_small", isDirectory: true)
        let largeDir = root.appendingPathComponent("z_large", isDirectory: true)
        try FileManager.default.createDirectory(at: smallDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: largeDir, withIntermediateDirectories: true)
        try writeBytes(100, to: smallDir.appendingPathComponent("s.bin"))
        try writeBytes(10_000, to: largeDir.appendingPathComponent("l.bin"))

        let pane = FilePaneViewModel(initialURL: root)
        pane.sortDescriptor = FileSortDescriptor(column: .size, direction: .descending, foldersFirst: true)
        pane.autoCalculateFolderSizes = true
        pane.reload()

        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(25))
            let nonParent = pane.items.filter { !$0.isParentEntry }
            if nonParent.count == 2 && nonParent.allSatisfy({ $0.size != nil }) {
                break
            }
        }

        let orderedNames = pane.items.filter { !$0.isParentEntry }.map(\.name)
        #expect(orderedNames == ["z_large", "a_small"])
        pane.cancelAllSizeCalculations()
    }
}
