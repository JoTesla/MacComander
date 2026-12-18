import AppKit
import CoreModels
import Foundation
import SwiftUI
import Testing
@testable import MacComanderUI

@Suite("PaneNavigation Tests")
struct PaneNavigationTests {
    @Test("PaneTabState поддерживает историю путей и блокировку Locked Tabs")
    func tabStateHistoryAndLock() {
        let root = URL(fileURLWithPath: "/Users/demo/Projects")
        let sub = root.appendingPathComponent("MacComander")
        let deep = sub.appendingPathComponent("Sources")
        let outside = URL(fileURLWithPath: "/Users/demo")

        var tab = PaneTabState(currentURL: root)
        #expect(!tab.isLocked)
        #expect(!tab.canGoBack)

        let navSub = tab.navigate(to: sub)
        #expect(navSub)
        let navDeep = tab.navigate(to: deep)
        #expect(navDeep)
        #expect(tab.canGoBack)

        let wentBack = tab.goBack()
        #expect(wentBack)
        #expect(tab.currentURL.path == sub.path)
        #expect(tab.canGoForward)

        let wentForward = tab.goForward()
        #expect(wentForward)
        #expect(tab.currentURL.path == deep.path)

        // Закрепляем вкладку на /Users/demo/Projects/MacComander
        let wentBackToSub = tab.goBack()
        #expect(wentBackToSub)
        tab.toggleLock()
        #expect(tab.isLocked)
        #expect(tab.rootLockURL?.path == sub.path)

        // Внутрь идти можно, выше rootLockURL — нельзя.
        let allowedDeep = tab.navigate(to: deep)
        #expect(allowedDeep)
        let blockedRoot = tab.navigate(to: root)
        #expect(!blockedRoot)
        let blockedOutside = tab.navigate(to: outside)
        #expect(!blockedOutside)
        #expect(tab.currentURL.path == deep.path)

        // После снятия блокировки переход наружу разрешён.
        tab.toggleLock()
        #expect(!tab.isLocked)
        let unlockedRoot = tab.navigate(to: root)
        #expect(unlockedRoot)
        #expect(tab.currentURL.path == root.path)
    }

    @Test("Сохранение и восстановление сессии вкладок и Locked Tabs в UserDefaults")
    func sessionPersistenceRoundTrip() throws {
        let suiteName = "MacComanderSessionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let key = "test.session.key"
        let lockedURL = URL(fileURLWithPath: "/tmp/locked")
        var lockedTab = PaneTabState(currentURL: lockedURL)
        lockedTab.toggleLock()

        let snapshot = WorkspaceSessionSnapshot(
            leftTabs: [lockedTab, PaneTabState(currentURL: URL(fileURLWithPath: "/tmp/other"))],
            leftActiveIndex: 0,
            rightTabs: [PaneTabState(currentURL: URL(fileURLWithPath: "/Applications"))],
            rightActiveIndex: 0,
            activePanel: .right,
            showHiddenFiles: true
        )
        snapshot.save(to: defaults, key: key)

        let loaded = try #require(WorkspaceSessionSnapshot.load(from: defaults, key: key))
        #expect(loaded.activePanel == .right)
        #expect(loaded.showHiddenFiles)
        #expect(loaded.leftTabs.count == 2)
        #expect(loaded.leftTabs[0].isLocked)
        #expect(loaded.leftTabs[0].rootLockURL?.path == "/tmp/locked")
        #expect(loaded.rightTabs[0].currentURL.path == "/Applications")
    }

    @Test("FilePaneViewModel: выделение по маске, снятие, инверсия и Cmd+A без ..")
    @MainActor
    func paneSelectionOperations() {
        let base = URL(fileURLWithPath: "/tmp/pane")
        let pane = FilePaneViewModel(initialURL: base)
        let parent = FileItem.parentEntry(at: .local(base))
        let txt1 = FileItem(name: "notes.txt", isDirectory: false, size: 100, location: .local(base.appendingPathComponent("notes.txt")))
        let txt2 = FileItem(name: "todo.txt", isDirectory: false, size: 200, location: .local(base.appendingPathComponent("todo.txt")))
        let mp4 = FileItem(name: "clip.mp4", isDirectory: false, size: 500, location: .local(base.appendingPathComponent("clip.mp4")))

        pane.replaceItemsForTesting([parent, txt1, txt2, mp4])

        pane.selectByMask("*.txt")
        #expect(pane.selectedIDs == Set([txt1.id, txt2.id]))
        #expect(pane.selectedBytes == 300)

        pane.invertSelection()
        #expect(pane.selectedIDs == Set([mp4.id]))

        pane.selectAll()
        #expect(pane.selectedIDs == Set([txt1.id, txt2.id, mp4.id]))
        #expect(!pane.selectedIDs.contains(parent.id))

        pane.deselectByMask("todo.*")
        #expect(pane.selectedIDs == Set([txt1.id, mp4.id]))
    }

    @Test("WorkspaceViewModel: Tab, Cmd+E уравнивание и Cmd+. скрытые файлы")
    @MainActor
    func workspaceCommands() throws {
        let suiteName = "MacComanderWorkspaceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        #expect(workspace.activePanel == .left)

        workspace.switchActivePanel()
        #expect(workspace.activePanel == .right)

        workspace.switchActivePanel()
        #expect(workspace.activePanel == .left)

        let targetURL = URL(fileURLWithPath: "/tmp")
        _ = workspace.leftPane.navigate(to: targetURL)
        workspace.equalizePanels()
        #expect(workspace.rightPane.currentURL.path == targetURL.path)

        #expect(!workspace.leftPane.showHiddenFiles)
        workspace.toggleHiddenFiles()
        #expect(workspace.leftPane.showHiddenFiles)
        #expect(workspace.rightPane.showHiddenFiles)
    }

    @Test("Tab переносит firstResponder и селектор строки между таблицами панелей")
    @MainActor
    func tabMovesFirstResponderAndRowSelectorBetweenTables() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MacComanderTabFocus.\(UUID().uuidString)")
        let leftDir = root.appendingPathComponent("left")
        let rightDir = root.appendingPathComponent("right")
        try fm.createDirectory(at: leftDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: rightDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        for name in ["alpha", "beta", "gamma"] {
            try fm.createDirectory(at: leftDir.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for name in ["one", "two", "three"] {
            try fm.createDirectory(at: rightDir.appendingPathComponent(name), withIntermediateDirectories: true)
        }

        let suiteName = "MacComanderTabFocusTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: leftDir)
        _ = workspace.rightPane.navigate(to: rightDir)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.contains(where: { $0.name == "beta" }),
               workspace.rightPane.visibleItems.contains(where: { $0.name == "one" }) {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let targetLeftIndex = try #require(workspace.leftPane.visibleItems.firstIndex(where: { $0.name == "beta" }))
        let targetLeftItem = workspace.leftPane.visibleItems[targetLeftIndex]

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 600),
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
        try await Task.sleep(for: .milliseconds(80))

        let tables = Self.findTables(in: try #require(window.contentView))
        try #require(tables.count == 2)
        let sorted = tables.sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }
        let leftTable = sorted[0]
        let rightTable = sorted[1]

        // Выбираем 2-ю папку в левой панели.
        leftTable.selectRowIndexes(IndexSet(integer: targetLeftIndex), byExtendingSelection: false)
        workspace.leftPane.cursorID = targetLeftItem.id
        try await Task.sleep(for: .milliseconds(50))

        let tabEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))
        leftTable.keyDown(with: tabEvent)
        for _ in 0..<30 {
            if workspace.activePanel == .right && window.firstResponder === rightTable { break }
            try await Task.sleep(for: .milliseconds(15))
        }

        #expect(workspace.activePanel == .right)
        #expect(window.firstResponder === rightTable)
        #expect(rightTable.selectionHighlightStyle == .regular)
        #expect(leftTable.selectionHighlightStyle == .none)
        #expect(workspace.rightPane.cursorID != nil)
        #expect(rightTable.selectedRow >= 0)

        let rightCursorBefore = workspace.rightPane.cursorID
        let downEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            charactersIgnoringModifiers: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            isARepeat: false, keyCode: 125
        ))
        window.firstResponder?.keyDown(with: downEvent)
        for _ in 0..<30 {
            if workspace.rightPane.cursorID != rightCursorBefore { break }
            try await Task.sleep(for: .milliseconds(15))
        }

        #expect(workspace.rightPane.cursorID != rightCursorBefore)
        #expect(workspace.leftPane.cursorID == targetLeftItem.id)

        let capsTabEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.capsLock],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))
        window.firstResponder?.keyDown(with: capsTabEvent)
        for _ in 0..<30 {
            if workspace.activePanel == .left && window.firstResponder === leftTable { break }
            try await Task.sleep(for: .milliseconds(15))
        }

        #expect(workspace.activePanel == .left)
        #expect(window.firstResponder === leftTable)
        #expect(leftTable.selectionHighlightStyle == .regular)
        #expect(rightTable.selectionHighlightStyle == .none)
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView {
            result.append(table)
        }
        for subview in view.subviews {
            result.append(contentsOf: findTables(in: subview))
        }
        return result
    }
}
