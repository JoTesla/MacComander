import CoreFileSystem
import CoreModels
import Darwin
import Foundation
import Testing
@testable import MacComanderUI

@Suite("DiskAnalyzerRefinementTests")
struct DiskAnalyzerRefinementTests {
    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mc-analyzer-ref-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeBytes(_ count: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: count).write(to: url)
    }

    @Test("Разрежённый файл учитывается по физическим блокам и раскрывает логический лимит")
    func sparseFileUsesPhysicalAllocatedSizeAndExposesLogicalSize() async throws {
        let root = try makeTempDir("sparse")
        defer { try? FileManager.default.removeItem(at: root) }

        let sparseURL = root.appendingPathComponent("Docker.raw")
        let regularURL = root.appendingPathComponent("regular.bin")
        let logicalLimit: Int64 = 16 * 1024 * 1024
        let fd = Darwin.open(sparseURL.path, O_CREAT | O_RDWR | O_TRUNC, 0o644)
        #expect(fd >= 0)
        let truncRC = Darwin.ftruncate(fd, off_t(logicalLimit))
        #expect(truncRC == 0)
        Darwin.close(fd)
        try writeBytes(4096, to: regularURL)

        var st = stat()
        #expect(Darwin.lstat(sparseURL.path, &st) == 0)
        let allocated = Int64(st.st_blocks) * 512
        #expect(allocated == 0)

        let cache = FolderSizeCache()
        var finalSnapshot: FolderSizeNode?
        for try await progress in await cache.scanDirectoryTree(at: root, forceRefresh: true) {
            if progress.isComplete { finalSnapshot = progress.rootSnapshot }
        }

        let snapshot = try #require(finalSnapshot)
        let fileNode = try #require(snapshot.children.first(where: { $0.name == "Docker.raw" }))
        let regularNode = try #require(snapshot.children.first(where: { $0.name == "regular.bin" }))
        #expect(fileNode.isSparse)
        #expect(fileNode.logicalSizeBytes == logicalLimit)
        #expect(fileNode.sizeBytes == 0)
        #expect(fileNode.sizeBytes < fileNode.logicalSizeBytes)
        #expect(!regularNode.isSparse)
        #expect(regularNode.sizeBytes == 4096)
        #expect(snapshot.sizeBytes == 4096)
    }

    @Test("Фильтр excludedPaths исключает указанные каталоги и включает их при снятии фильтра")
    func excludedPathsFiltersOutMountedDirectoriesAndIncludesWhenRemoved() async throws {
        let root = try makeTempDir("exclude")
        defer { try? FileManager.default.removeItem(at: root) }

        let localDir = root.appendingPathComponent("local", isDirectory: true)
        let fakeMount = root.appendingPathComponent("mounted_fake", isDirectory: true)
        try writeBytes(1024, to: localDir.appendingPathComponent("a.bin"))
        try writeBytes(8192, to: fakeMount.appendingPathComponent("big.bin"))

        let cache = FolderSizeCache()
        var excludedSnapshot: FolderSizeNode?
        for try await progress in await cache.scanDirectoryTree(
            at: root, forceRefresh: true, excludedPaths: [fakeMount.standardizedFileURL.path]
        ) {
            if progress.isComplete { excludedSnapshot = progress.rootSnapshot }
        }
        let exSnap = try #require(excludedSnapshot)
        #expect(exSnap.sizeBytes == 1024)
        #expect(!exSnap.children.contains(where: { $0.name == "mounted_fake" }))

        var includedSnapshot: FolderSizeNode?
        for try await progress in await cache.scanDirectoryTree(
            at: root, forceRefresh: true, excludedPaths: []
        ) {
            if progress.isComplete { includedSnapshot = progress.rootSnapshot }
        }
        let incSnap = try #require(includedSnapshot)
        #expect(incSnap.sizeBytes == 9216)
        #expect(incSnap.children.contains(where: { $0.name == "mounted_fake" }))
    }

    @Test("rescanBranch обновляет только выбранную ветку и предков, не пересканируя соседние папки")
    func rescanBranchUpdatesOnlyTargetBranchAndAncestors() async throws {
        let root = try makeTempDir("branch")
        defer { try? FileManager.default.removeItem(at: root) }

        let branchA = root.appendingPathComponent("branchA", isDirectory: true)
        let subA = branchA.appendingPathComponent("sub", isDirectory: true)
        let branchB = root.appendingPathComponent("branchB", isDirectory: true)
        let fileB = branchB.appendingPathComponent("keep_cached.bin")
        try writeBytes(1000, to: subA.appendingPathComponent("init.bin"))
        try writeBytes(4000, to: fileB)

        let cache = FolderSizeCache()
        for try await _ in await cache.scanDirectoryTree(at: root, forceRefresh: true) {}
        #expect(await cache.cachedSize(for: root) == 5000)

        try writeBytes(2500, to: subA.appendingPathComponent("added.bin"))
        try FileManager.default.removeItem(at: fileB)

        var branchSnapshot: FolderSizeNode?
        for try await progress in await cache.rescanBranch(at: subA, under: root) {
            if progress.isComplete { branchSnapshot = progress.rootSnapshot }
        }

        #expect(branchSnapshot?.sizeBytes == 3500)
        #expect(await cache.cachedSize(for: subA) == 3500)
        #expect(await cache.cachedSize(for: branchA) == 3500)
        #expect(await cache.cachedSize(for: branchB) == 4000)
        #expect(await cache.cachedSize(for: root) == 7500)
    }

    @Test("SunburstLayoutBuilder вычисляет цепочку предков и относительный путь")
    func sunburstAncestorChainAndRelativePath() {
        let now = Date()
        let raw = FolderSizeNode(url: URL(fileURLWithPath: "/vms/0/data/Docker.raw"), name: "Docker.raw", isDirectory: false, sizeBytes: 100, itemCount: 1, modificationDate: now)
        let data = FolderSizeNode(url: URL(fileURLWithPath: "/vms/0/data"), name: "data", isDirectory: true, sizeBytes: 100, itemCount: 1, modificationDate: now, children: [raw])
        let zero = FolderSizeNode(url: URL(fileURLWithPath: "/vms/0"), name: "0", isDirectory: true, sizeBytes: 100, itemCount: 1, modificationDate: now, children: [data])
        let vms = FolderSizeNode(url: URL(fileURLWithPath: "/vms"), name: "vms", isDirectory: true, sizeBytes: 100, itemCount: 1, modificationDate: now, children: [zero])

        let chain = SunburstLayoutBuilder.ancestorIDs(for: raw.id, in: vms)
        #expect(chain == Set([vms.id, zero.id, data.id, raw.id]))
        #expect(SunburstLayoutBuilder.relativePath(for: raw.id, in: vms) == "0 / data / Docker.raw")
        #expect(SunburstLayoutBuilder.relativePath(for: zero.id, in: vms) == nil)
    }

    @Test("Выбор вложенного файла на диаграмме открывает его родительскую папку и выделяет файл")
    @MainActor
    func chartSelectionOnNestedFileOpensParentAndSelectsFile() async throws {
        let root = try makeTempDir("chart-select")
        defer { try? FileManager.default.removeItem(at: root) }

        let sub = root.appendingPathComponent("sub", isDirectory: true)
        let deep = sub.appendingPathComponent("deep.bin")
        try writeBytes(2048, to: deep)

        let cache = FolderSizeCache()
        let vm = DiskAnalyzerViewModel(cache: cache)
        vm.open(rootURL: root)
        for _ in 0..<50 {
            if !vm.isScanning && vm.rootNode != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        let rootSnap = try #require(vm.rootNode)
        let subNode = try #require(rootSnap.children.first(where: { $0.name == "sub" }))
        let deepNode = try #require(subNode.children.first(where: { $0.name == "deep.bin" }))

        vm.handleChartSelection(deepNode)
        #expect(vm.currentURL.standardizedFileURL == sub.standardizedFileURL)
        #expect(vm.selectedNodeID == deepNode.id)
        #expect(vm.currentNode?.id == subNode.id)
    }

    @Test("Хлебные крошки всегда начинаются с / и позволяют перейти выше исходной папки")
    @MainActor
    func breadcrumbsAlwaysStartAtRootAndNavigateAboveInitialRoot() async throws {
        let root = try makeTempDir("crumbs")
        defer { try? FileManager.default.removeItem(at: root) }

        let dirA = root.appendingPathComponent("a", isDirectory: true)
        let dirB = dirA.appendingPathComponent("b", isDirectory: true)
        try writeBytes(512, to: dirB.appendingPathComponent("file.txt"))

        let cache = FolderSizeCache()
        let vm = DiskAnalyzerViewModel(cache: cache)
        vm.open(rootURL: dirB)
        for _ in 0..<50 {
            if !vm.isScanning && vm.rootNode != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(vm.breadcrumbs.first?.path == "/")
        #expect(vm.breadcrumbs.last?.standardizedFileURL == dirB.standardizedFileURL)
        #expect(vm.canNavigateUp)

        vm.navigateBreadcrumb(to: dirA)
        #expect(vm.currentURL.standardizedFileURL == dirA.standardizedFileURL)
        #expect(vm.scanRootURL.standardizedFileURL == dirA.standardizedFileURL)
    }

    @Test("AppSettingsPayload безопасно читает analyzerPathBarStyle со значением по умолчанию для старого JSON")
    func analyzerPathBarStylePersistenceAndBackwardCompatibility() throws {
        let legacyJSON = Data("{\"showTabCloseButtons\":true}".utf8)
        let decoded = try JSONDecoder().decode(AppSettingsPayload.self, from: legacyJSON)
        #expect(decoded.analyzerPathBarStyle == .compact)

        let custom = AppSettingsPayload(
            showTabCloseButtons: true,
            closeTabOnMiddleClick: true,
            restoreTabsOnLaunch: true,
            showToolbarButtonLabels: true,
            fastTooltipDelayMs: 250,
            defaultPaneViewMode: .table,
            iconsViewSize: 72,
            briefColumnWidth: 190,
            shortcuts: [:],
            activeThemeID: AppColorTheme.macComanderAdaptive.id,
            customThemes: [],
            analyzerPathBarStyle: .chips
        )
        let encoded = try JSONEncoder().encode(custom)
        let roundTrip = try JSONDecoder().decode(AppSettingsPayload.self, from: encoded)
        #expect(roundTrip.analyzerPathBarStyle == .chips)
    }

    @Test("removeDeletedEntry обновляет родителя и предков без пересканирования соседних веток")
    func removeDeletedEntryUpdatesParentAndAncestorsWithoutRescanningSiblings() async throws {
        let root = try makeTempDir("remove-entry")
        defer { try? FileManager.default.removeItem(at: root) }

        let appSupport = root.appendingPathComponent("appSupport", isDirectory: true)
        let nomic = appSupport.appendingPathComponent("nomic", isDirectory: true)
        let claude = appSupport.appendingPathComponent("claude", isDirectory: true)
        let other = root.appendingPathComponent("other", isDirectory: true)
        try writeBytes(2000, to: nomic.appendingPathComponent("a.bin"))
        try writeBytes(3000, to: claude.appendingPathComponent("b.bin"))
        try writeBytes(4000, to: other.appendingPathComponent("keep.bin"))

        let cache = FolderSizeCache()
        for try await _ in await cache.scanDirectoryTree(at: root, forceRefresh: true) {}
        #expect(await cache.cachedSize(for: root) == 9000)

        try FileManager.default.removeItem(at: other.appendingPathComponent("keep.bin"))
        try FileManager.default.removeItem(at: nomic)
        let updated = await cache.removeDeletedEntry(at: nomic, under: root)
        #expect(updated)
        #expect(await cache.cachedSize(for: appSupport) == 3000)
        #expect(await cache.cachedSize(for: other) == 4000)
        #expect(await cache.cachedSize(for: root) == 7000)
        let tree = try #require(await cache.buildTree(at: appSupport, maxDepth: 2))
        #expect(!tree.children.contains(where: { $0.name == "nomic" }))
    }

    @Test("Последовательное удаление обрабатывает оба запроса, не пересканируя соседнюю ветку, и обновляет объём диска")
    @MainActor
    func sequentialTrashHandlesBothDeletesWithoutIgnoringSecondAndUpdatesDiskSpace() async throws {
        let root = try makeTempDir("seq-trash")
        defer { try? FileManager.default.removeItem(at: root) }

        let appSupport = root.appendingPathComponent("appSupport", isDirectory: true)
        let nomic = appSupport.appendingPathComponent("nomic", isDirectory: true)
        let claude = appSupport.appendingPathComponent("claude", isDirectory: true)
        let sibling = root.appendingPathComponent("sibling", isDirectory: true)
        try writeBytes(2000, to: nomic.appendingPathComponent("a.bin"))
        try writeBytes(3000, to: claude.appendingPathComponent("b.bin"))
        try writeBytes(5000, to: sibling.appendingPathComponent("stay.bin"))

        let cache = FolderSizeCache()
        let vm = DiskAnalyzerViewModel(cache: cache)
        vm.deleteHandler = { urls, _ in
            for url in urls { try FileManager.default.removeItem(at: url) }
        }
        vm.open(rootURL: root)
        for _ in 0..<50 {
            if !vm.isScanning && vm.rootNode != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        let rootSnap = try #require(vm.rootNode)
        let appNode = try #require(rootSnap.children.first(where: { $0.name == "appSupport" }))
        vm.drillDown(to: appNode)
        let nomicNode = try #require(vm.currentNode?.children.first(where: { $0.name == "nomic" }))
        let claudeNode = try #require(vm.currentNode?.children.first(where: { $0.name == "claude" }))

        vm.refresh()
        vm.trashNode(nomicNode)
        vm.trashNode(claudeNode)
        for _ in 0..<100 {
            if vm.deletingNodeIDs.isEmpty && !vm.isScanning && vm.volumeTotalBytes > 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(!FileManager.default.fileExists(atPath: nomic.path))
        #expect(!FileManager.default.fileExists(atPath: claude.path))
        #expect(vm.currentNode?.children.isEmpty == true)
        #expect(vm.volumeTotalBytes > 0)
        #expect(vm.volumeAvailableBytes > 0)
        #expect(await cache.cachedSize(for: sibling) == 5000)
    }
}
