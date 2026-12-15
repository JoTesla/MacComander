import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import QuartzCore
import SwiftUI
import Testing

private actor FolderSizeGate {
    private var continuations: [String: CheckedContinuation<Int64, Error>] = [:]
    private var startWaiters: [String: CheckedContinuation<Void, Never>] = [:]

    func awaitSize(for url: URL) async throws -> Int64 {
        let key = url.resolvingSymlinksInPath().path
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                continuations[key] = cont
                if let waiter = startWaiters.removeValue(forKey: key) {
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
            startWaiters[key] = cont
        }
    }

    func resume(_ url: URL, with bytes: Int64) {
        let key = url.resolvingSymlinksInPath().path
        continuations.removeValue(forKey: key)?.resume(returning: bytes)
    }

    private func cancel(key: String) {
        continuations.removeValue(forKey: key)?.resume(throwing: CancellationError())
        startWaiters.removeValue(forKey: key)?.resume()
    }
}

@Suite("Folder Size Shimmer and Escape Tests")
struct FolderSizeShimmerAndEscapeTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-ShimmerEscape-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.resolvingSymlinksInPath()
    }

    @Test("Параллельный подсчёт размеров нескольких папок не конфликтует и корректно обновляет calculatingSizeIDs")
    @MainActor
    func parallelFolderSizeCalculationsDoNotConflict() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let urlA = root.appendingPathComponent("FolderA")
        let urlB = root.appendingPathComponent("FolderB")
        try FileManager.default.createDirectory(at: urlA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: urlB, withIntermediateDirectories: true)

        let itemA = FileItem(name: "FolderA", isDirectory: true, location: .local(urlA))
        let itemB = FileItem(name: "FolderB", isDirectory: true, location: .local(urlB))

        let gate = FolderSizeGate()
        let pane = FilePaneViewModel(initialURL: root)
        pane.directorySizeProvider = { url in try await gate.awaitSize(for: url) }
        pane.replaceItemsForTesting([itemA, itemB])

        pane.calculateSizeForItem(itemA)
        pane.calculateSizeForItem(itemB)
        await gate.waitUntilStarted(urlA)
        await gate.waitUntilStarted(urlB)

        #expect(pane.calculatingSizeIDs == Set([itemA.id, itemB.id]))

        await gate.resume(urlA, with: 1024)
        for _ in 0..<40 {
            if !pane.calculatingSizeIDs.contains(itemA.id) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pane.calculatingSizeIDs == Set([itemB.id]))
        #expect(pane.items.first(where: { $0.id == itemA.id })?.size == 1024)
        #expect(pane.items.first(where: { $0.id == itemB.id })?.size == nil)

        await gate.resume(urlB, with: 4096)
        for _ in 0..<40 {
            if pane.calculatingSizeIDs.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pane.calculatingSizeIDs.isEmpty)
        #expect(pane.items.first(where: { $0.id == itemB.id })?.size == 4096)
    }

    @Test("Смена каталога отменяет незавершённые задачи подсчёта размеров")
    @MainActor
    func cancelSizeCalculationsOnNavigate() async throws {
        let root = try makeTempDir()
        let otherDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: otherDir)
        }
        let folderA = root.appendingPathComponent("FolderA")
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        let itemA = FileItem(name: "FolderA", isDirectory: true, location: .local(folderA))

        let gate = FolderSizeGate()
        let pane = FilePaneViewModel(initialURL: root)
        pane.directorySizeProvider = { url in try await gate.awaitSize(for: url) }
        pane.replaceItemsForTesting([itemA])

        pane.calculateSizeForItem(itemA)
        await gate.waitUntilStarted(folderA)
        #expect(pane.calculatingSizeIDs.contains(itemA.id))

        _ = pane.navigate(to: otherDir)
        #expect(pane.calculatingSizeIDs.isEmpty)
    }

    @Test("RowProgressShimmer: общая решётка синхронизации и жизненный цикл слоя строки")
    @MainActor
    func shimmerSynchronizationAndRowLifecycle() {
        let dummyLayer = CALayer()
        let dur = RowProgressShimmer.cycleDuration
        let b1 = RowProgressShimmer.synchronizedBeginTime(for: dummyLayer, now: 100.3, duration: dur)
        let b2 = RowProgressShimmer.synchronizedBeginTime(for: dummyLayer, now: 101.0, duration: dur)
        let diff = abs((b2 - b1).truncatingRemainder(dividingBy: dur))
        #expect(diff < 0.0001 || abs(diff - dur) < 0.0001)

        let rowView = ThemedTableRowView(frame: NSRect(x: 0, y: 0, width: 320, height: 22))
        rowView.isCalculatingSize = true
        rowView.updateShimmer()

        let shimmerLayer = rowView.layer?.sublayers?.first(where: { $0.name == RowProgressShimmer.layerName }) as? CAGradientLayer
        #expect(shimmerLayer != nil)
        #expect(shimmerLayer?.animation(forKey: RowProgressShimmer.animationKey) != nil)

        rowView.isCalculatingSize = false
        rowView.updateShimmer()
        let removedLayer = rowView.layer?.sublayers?.first(where: { $0.name == RowProgressShimmer.layerName })
        #expect(removedLayer == nil)
    }

    @Test("NSWindow: Escape и cancelOperation полностью очищают быстрый фильтр")
    @MainActor
    func escapeClearsQuickFilterInTableWindow() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("a".utf8).write(to: root.appendingPathComponent("report.txt"))
        try Data("b".utf8).write(to: root.appendingPathComponent("notes.txt"))

        let suiteName = "MC-EscapeQF-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettingsStore(defaults: defaults, storageKey: "test.escape.qf")
        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: root)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.count >= 3 { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 480),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(
            rootView: WorkspaceRootView(interfaceScale: .constant(.standard), workspace: workspace, settings: settings)
        )
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        let tables = Self.findTables(in: try #require(window.contentView))
        try #require(tables.count == 2)
        let leftTable = tables.sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }[0]
        window.makeFirstResponder(leftTable)

        func sendKey(keyCode: UInt16, chars: String) async throws {
            let ev = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode
            ))
            leftTable.keyDown(with: ev)
            try await Task.sleep(for: .milliseconds(50))
        }

        try await sendKey(keyCode: 15, chars: "r")
        try await sendKey(keyCode: 14, chars: "e")
        #expect(workspace.leftPane.quickFilterText == "re")
        #expect(workspace.leftPane.isQuickFilterVisible)

        try await sendKey(keyCode: 53, chars: "\u{1B}") // Escape
        #expect(workspace.leftPane.quickFilterText.isEmpty)
        #expect(!workspace.leftPane.isQuickFilterVisible)

        try await sendKey(keyCode: 45, chars: "n")
        try await sendKey(keyCode: 31, chars: "o")
        #expect(workspace.leftPane.quickFilterText == "no")
        leftTable.cancelOperation(nil)
        #expect(workspace.leftPane.quickFilterText.isEmpty)
        #expect(!workspace.leftPane.isQuickFilterVisible)
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView { result.append(table) }
        for subview in view.subviews { result.append(contentsOf: findTables(in: subview)) }
        return result
    }
}
