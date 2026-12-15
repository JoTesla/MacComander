import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import os
import QuartzCore
import Testing

private actor FolderSizeTestGate {
    private var continuations: [String: CheckedContinuation<Int64, Error>] = [:]
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]

    func awaitSize(for url: URL) async throws -> Int64 {
        let key = url.resolvingSymlinksInPath().path
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                continuations[key] = cont
                if let waiter = waiters.removeValue(forKey: key) {
                    waiter.resume()
                }
            }
        } onCancel: {
            Task { await self.cancel(key: key) }
        }
    }

    func waitUntilStarted(_ url: URL) async {
        let key = url.resolvingSymlinksInPath().path
        if continuations[key] != nil { return }
        await withCheckedContinuation { cont in
            waiters[key] = cont
        }
    }

    func resume(_ url: URL, with bytes: Int64) {
        let key = url.resolvingSymlinksInPath().path
        continuations.removeValue(forKey: key)?.resume(returning: bytes)
    }

    private func cancel(key: String) {
        continuations.removeValue(forKey: key)?.resume(throwing: CancellationError())
        waiters.removeValue(forKey: key)?.resume()
    }
}

@Suite("Directory Size Cache and FDA Tests")
struct DirectorySizeCacheAndFDATests {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.resolvingSymlinksInPath()
    }

    @Test("Снятие выделения не пересканирует папку, кэш живёт при reload и сбрасывается при смене папки")
    @MainActor
    func deselectingFolderDoesNotRescanAndCachePersistsUntilNavigation() async throws {
        let root = try makeTempDir("MC-SizeCache")
        let otherDir = try makeTempDir("MC-SizeOther")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: otherDir)
        }
        let targetDir = root.appendingPathComponent("Projects")
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let callCount = OSAllocatedUnfairLock(initialState: 0)
        let pane = FilePaneViewModel(initialURL: root)
        pane.directorySizeProvider = { _ in
            callCount.withLock { $0 += 1 }
            return 2048
        }

        _ = pane.navigate(to: root)
        for _ in 0..<40 {
            if pane.visibleItems.contains(where: { $0.name == "Projects" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let row = try #require(pane.visibleItems.firstIndex(where: { $0.name == "Projects" }))
        let folderItem = pane.visibleItems[row]

        // 1. Первое выделение -> сканирует (1 вызов).
        let wasSelected1 = pane.selectedIDs.contains(folderItem.id)
        pane.toggleSelection(for: folderItem)
        if !wasSelected1 { pane.calculateSizeIfNeeded(for: folderItem) }
        for _ in 0..<40 {
            if pane.items.first(where: { $0.id == folderItem.id })?.size == 2048 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(callCount.withLock { $0 } == 1)
        #expect(pane.items.first(where: { $0.id == folderItem.id })?.size == 2048)

        // 2. Снятие выделения -> НЕ запускает повторный подсчёт.
        let wasSelected2 = pane.selectedIDs.contains(folderItem.id)
        pane.toggleSelection(for: folderItem)
        if !wasSelected2 { pane.calculateSizeIfNeeded(for: folderItem) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(callCount.withLock { $0 } == 1)
        #expect(!pane.selectedIDs.contains(folderItem.id))

        // 3. Повторное выделение в той же папке -> берёт из кэша без сканирования.
        let wasSelected3 = pane.selectedIDs.contains(folderItem.id)
        pane.toggleSelection(for: folderItem)
        if !wasSelected3 { pane.calculateSizeIfNeeded(for: folderItem) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(callCount.withLock { $0 } == 1)
        #expect(pane.items.first(where: { $0.id == folderItem.id })?.size == 2048)

        // 4. Reload той же папки сохраняет размер из кэша.
        pane.reload(preservingSelection: true)
        for _ in 0..<40 {
            if !pane.isLoading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(pane.items.first(where: { $0.id == folderItem.id })?.size == 2048)
        #expect(callCount.withLock { $0 } == 1)

        // 5. Смена папки сбрасывает кэш -> при возврате считается заново.
        _ = pane.navigate(to: otherDir)
        #expect(pane.cachedDirectorySizes.isEmpty)
        for _ in 0..<40 {
            if !pane.isLoading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        _ = pane.navigate(to: root)
        for _ in 0..<40 {
            if !pane.isLoading && pane.visibleItems.contains(where: { $0.name == "Projects" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let reloadedItem = try #require(pane.visibleItems.first(where: { $0.name == "Projects" }))
        #expect(reloadedItem.size == nil)
        pane.calculateSizeIfNeeded(for: reloadedItem)
        for _ in 0..<40 {
            if pane.items.first(where: { $0.id == reloadedItem.id })?.size == 2048 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(callCount.withLock { $0 } == 2)
    }

    @Test("Shift-диапазон и ПКМ-выделение запускают подсчёт всех выделенных папок, но не снятие")
    @MainActor
    func shiftAndRightClickSelectionTriggerSizeCalculationForAllSelectedFolders() async throws {
        let root = try makeTempDir("MC-MultiFolder")
        defer { try? FileManager.default.removeItem(at: root) }
        let d1 = root.appendingPathComponent("Dir1")
        let d2 = root.appendingPathComponent("Dir2")
        let d3 = root.appendingPathComponent("Dir3")
        for url in [d1, d2, d3] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let item1 = FileItem(name: "Dir1", isDirectory: true, location: .local(d1))
        let item2 = FileItem(name: "Dir2", isDirectory: true, location: .local(d2))
        let item3 = FileItem(name: "Dir3", isDirectory: true, location: .local(d3))

        let gate = FolderSizeTestGate()
        let pane = FilePaneViewModel(initialURL: root)
        pane.directorySizeProvider = { url in try await gate.awaitSize(for: url) }
        pane.replaceItemsForTesting([item1, item2, item3])

        pane.cursorID = item1.id
        pane.extendShiftSelection(to: 1) // Dir1 и Dir2
        _ = pane.toggleSelection(at: 2, forcedState: true) // ПКМ/Cmd по Dir3
        await gate.waitUntilStarted(d1)
        await gate.waitUntilStarted(d2)
        await gate.waitUntilStarted(d3)

        #expect(pane.calculatingSizeIDs == Set([item1.id, item2.id, item3.id]))

        // Снятие выделения с Dir3 во время уже идущих задач не должно падать или мешать
        _ = pane.toggleSelection(at: 2, forcedState: false)
        await gate.resume(d1, with: 100)
        await gate.resume(d2, with: 200)
        await gate.resume(d3, with: 300)
        for _ in 0..<40 {
            if pane.calculatingSizeIDs.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pane.items.first(where: { $0.id == item1.id })?.size == 100)
        #expect(pane.items.first(where: { $0.id == item2.id })?.size == 200)
        #expect(pane.items.first(where: { $0.id == item3.id })?.size == 300)
    }

    @Test("RowProgressShimmer запускает синхронную анимацию на всех считающихся строках после попадания в NSWindow")
    @MainActor
    func shimmerAttachesToMultipleRowsAndRestartsOnWindowMove() {
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
        window.contentView = container

        let row1 = ThemedTableRowView(frame: NSRect(x: 0, y: 0, width: 400, height: 22))
        let row2 = ThemedTableRowView(frame: NSRect(x: 0, y: 22, width: 400, height: 22))
        row1.isCalculatingSize = true
        row2.isCalculatingSize = true
        row1.updateShimmer()
        row2.updateShimmer()

        container.addSubview(row1)
        container.addSubview(row2)
        window.layoutIfNeeded()

        #expect(RowProgressShimmer.hasActiveAnimation(on: row1))
        #expect(RowProgressShimmer.hasActiveAnimation(on: row2))
    }

    @Test("FullDiskAccessService формирует корректный URL настроек и определяет читаемость/недоступность путей")
    func fullDiskAccessServiceProbeAndSettingsURL() throws {
        #expect(FullDiskAccessService.systemSettingsURL.absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        let tempDir = try makeTempDir("MC-FDA")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let probeFile = tempDir.appendingPathComponent("probe.db")
        try Data("ok".utf8).write(to: probeFile)
        #expect(FullDiskAccessService.checkStatus(probePaths: [probeFile.path]) == .granted)
        #expect(FullDiskAccessService.checkStatus(probePaths: [tempDir.appendingPathComponent("missing.db").path]) == .notGranted)
    }

    @Test("FullDiskAccessService проверяет пользовательские FDA-каталоги и безопасные зонды по умолчанию")
    func fullDiskAccessServiceDirectoryProbesAndDefaults() throws {
        let probes = FullDiskAccessService.defaultProbes(homeDirectory: "/Users/demo")
        #expect(probes.contains(.file("/Library/Application Support/com.apple.TCC/TCC.db")))
        #expect(probes.contains(.file("/Users/demo/Library/Application Support/com.apple.TCC/TCC.db")))
        #expect(probes.contains(.file("/Users/demo/Library/Safari/Bookmarks.plist")))
        #expect(probes.contains(.directory("/Users/demo/Library/Safari")))
        #expect(probes.contains(.directory("/Users/demo/Library/Mail")))
        #expect(probes.contains(.directory("/Users/demo/Library/Messages")))

        let joinedPaths = probes.map { probe -> String in
            switch probe {
            case .file(let path), .directory(let path): return path
            }
        }.joined(separator: "\n")
        #expect(!joinedPaths.contains("Desktop"))
        #expect(!joinedPaths.contains("Documents"))
        #expect(!joinedPaths.contains("Downloads"))

        let tempDir = try makeTempDir("MC-FDA-Dir")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(FullDiskAccessService.checkStatus(probes: [.directory(tempDir.path)]) == .granted)
        #expect(
            FullDiskAccessService.checkStatus(
                probes: [
                    .file(tempDir.appendingPathComponent("missing.db").path),
                    .directory(tempDir.appendingPathComponent("missing-dir").path)
                ]
            ) == .notGranted
        )
        #expect(
            FullDiskAccessService.checkStatus(
                probes: [
                    .file(tempDir.appendingPathComponent("missing.db").path),
                    .directory(tempDir.path)
                ]
            ) == .granted
        )
    }

    @Test("FullDiskAccessService.resetSystemPermissionEntry вызывает tccutil и учитывает код возврата")
    func resetSystemPermissionEntryCallsTCCUtil() {
        var recordedExecutable: String?
        var recordedArguments: [String]?

        let ok = FullDiskAccessService.resetSystemPermissionEntry(bundleIdentifier: "com.maccomander.app") { exec, args in
            recordedExecutable = exec
            recordedArguments = args
            return 0
        }
        #expect(ok == true)
        #expect(recordedExecutable == "/usr/bin/tccutil")
        #expect(recordedArguments == ["reset", "SystemPolicyAllFiles", "com.maccomander.app"])

        let failed = FullDiskAccessService.resetSystemPermissionEntry(bundleIdentifier: "com.maccomander.app") { _, _ in 1 }
        #expect(failed == false)
    }
}
