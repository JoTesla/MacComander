import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Parent Navigation Cursor Restoration Tests")
struct ParentNavigationCursorTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderParentNav-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func waitUntil(
        timeoutMs: Int = 2000,
        _ condition: @MainActor () -> Bool
    ) async throws {
        let steps = max(1, timeoutMs / 15)
        for _ in 0..<steps {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        Issue.record("Превышено время ожидания состояния панели")
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView { result.append(table) }
        for subview in view.subviews { result.append(contentsOf: findTables(in: subview)) }
        return result
    }

    @Test("Выход через .. (openItem) и Backspace ставит курсор на покинутую папку в многоуровневой вложенности")
    @MainActor
    func localNavigationRestoresCursorOnExitedFolder() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        for name in ["Alpha", "Beta", "Telematics", "Zeta"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let nestedURL = root.appendingPathComponent("Telematics/Nested")
        try FileManager.default.createDirectory(at: nestedURL, withIntermediateDirectories: true)

        let pane = FilePaneViewModel(initialURL: root)
        pane.reload()
        try await waitUntil { !pane.isLoading && pane.items.contains(where: { $0.name == "Telematics" }) }

        let telematics = try #require(pane.items.first(where: { $0.name == "Telematics" }))
        pane.openItem(telematics)
        try await waitUntil { !pane.isLoading && pane.items.contains(where: { $0.name == "Nested" }) }

        let nested = try #require(pane.items.first(where: { $0.name == "Nested" }))
        pane.openItem(nested)
        try await waitUntil { !pane.isLoading && pane.currentURL.lastPathComponent == "Nested" }

        // Выход из Nested в Telematics по строке ".."
        let dotDotInNested = try #require(pane.items.first(where: { $0.isParentEntry }))
        pane.openItem(dotDotInNested)
        try await waitUntil { !pane.isLoading && pane.currentURL.lastPathComponent == "Telematics" }
        #expect(pane.cursorID == nested.id)

        // Выход из Telematics в root по строке ".."
        let dotDotInTelematics = try #require(pane.items.first(where: { $0.isParentEntry }))
        pane.openItem(dotDotInTelematics)
        try await waitUntil { !pane.isLoading && pane.currentURL.standardizedFileURL == root.standardizedFileURL }
        #expect(pane.cursorID == telematics.id)

        // Повторный заход в Telematics и выход по Backspace
        pane.openItem(telematics)
        try await waitUntil { !pane.isLoading && pane.currentURL.lastPathComponent == "Telematics" }
        pane.handleBackspace(allowGoUp: true)
        try await waitUntil { !pane.isLoading && pane.currentURL.standardizedFileURL == root.standardizedFileURL }
        #expect(pane.cursorID == telematics.id)
    }

    @Test("При внешнем удалении покинутой папки и при гонке reload() курсор ведёт себя корректно")
    @MainActor
    func deletedFolderAndConcurrentReloadEdgeCases() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: root.appendingPathComponent("Alpha"), withIntermediateDirectories: true)
        let telematicsDir = root.appendingPathComponent("Telematics")
        try FileManager.default.createDirectory(at: telematicsDir, withIntermediateDirectories: true)
        let transientDir = root.appendingPathComponent("TransientDir")
        try FileManager.default.createDirectory(at: transientDir, withIntermediateDirectories: true)

        let pane = FilePaneViewModel(initialURL: root)
        pane.reload()
        try await waitUntil { !pane.isLoading && pane.items.contains(where: { $0.name == "Telematics" }) }
        let telematics = try #require(pane.items.first(where: { $0.name == "Telematics" }))

        // Гонка с DirectoryWatcher: сразу после goUp() запускается reload(preservingSelection: true)
        pane.openItem(telematics)
        try await waitUntil { !pane.isLoading && pane.currentURL.lastPathComponent == "Telematics" }
        pane.goUp()
        pane.reload(preservingSelection: true)
        try await waitUntil { !pane.isLoading && pane.currentURL.standardizedFileURL == root.standardizedFileURL }
        #expect(pane.cursorID == telematics.id)

        // Внешнее удаление папки до выхода: фолбэк на первый элемент ("..") без nil и сбоев
        let transient = try #require(pane.items.first(where: { $0.name == "TransientDir" }))
        pane.openItem(transient)
        try await waitUntil { !pane.isLoading && pane.currentURL.lastPathComponent == "TransientDir" }
        try FileManager.default.removeItem(at: transientDir)
        pane.goUp()
        try await waitUntil { !pane.isLoading && pane.currentURL.standardizedFileURL == root.standardizedFileURL }
        #expect(pane.cursorID == pane.items.first?.id)
        #expect(pane.items.first?.isParentEntry == true)
    }

    @Test("NSWindow + NSTableView: Enter в папку и Enter на .. выделяют покинутую папку в длинном списке")
    @MainActor
    func tableViewWindowRestoresSelectedRowOnParentReturn() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        for i in 1...40 {
            let name = String(format: "Dir%02d", i)
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Dir35/Inside"), withIntermediateDirectories: true)

        let suiteName = "MacComanderParentNavUI.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: root)
        _ = workspace.rightPane.navigate(to: root)
        try await waitUntil { !workspace.leftPane.isLoading && workspace.leftPane.visibleItems.contains(where: { $0.name == "Dir35" }) }

        let dir35Index = try #require(workspace.leftPane.visibleItems.firstIndex(where: { $0.name == "Dir35" }))
        let dir35Item = workspace.leftPane.visibleItems[dir35Index]

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 420),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: WorkspaceRootView(interfaceScale: .constant(.standard), workspace: workspace))
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        try await waitUntil { Self.findTables(in: window.contentView!).count == 2 }
        let leftTable = Self.findTables(in: try #require(window.contentView))
            .sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }[0]

        // Ставим курсор на Dir35 и входим по Enter
        workspace.leftPane.cursorID = dir35Item.id
        try await waitUntil { leftTable.selectedRow == dir35Index }

        let enterEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        leftTable.keyDown(with: enterEvent)
        try await waitUntil { !workspace.leftPane.isLoading && workspace.leftPane.currentURL.lastPathComponent == "Dir35" }
        #expect(workspace.leftPane.items.first?.isParentEntry == true)

        // Выходим по Enter на первой строке ("..")
        try await waitUntil { leftTable.selectedRow == 0 }
        leftTable.keyDown(with: enterEvent)
        try await waitUntil {
            !workspace.leftPane.isLoading
                && workspace.leftPane.currentURL.standardizedFileURL == root.standardizedFileURL
                && workspace.leftPane.cursorID == dir35Item.id
                && leftTable.selectedRow == dir35Index
        }
        #expect(workspace.leftPane.cursorID == dir35Item.id)
        #expect(leftTable.selectedRow == dir35Index)
    }
}
