import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Tab Switch Shortcut Tests")
struct TabSwitchShortcutTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderTabSwitch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func waitUntil(timeoutMs: Int = 2000, _ condition: @MainActor () -> Bool) async throws {
        let steps = max(1, timeoutMs / 15)
        for _ in 0..<steps {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        Issue.record("Превышено время ожидания состояния")
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView { result.append(table) }
        for subview in view.subviews { result.append(contentsOf: findTables(in: subview)) }
        return result
    }

    @Test("selectNextTab и selectPreviousTab циклически переключают вкладки и не падают при одной вкладке")
    @MainActor
    func cyclicTabSelectionInViewModel() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dir1 = root.appendingPathComponent("One")
        let dir2 = root.appendingPathComponent("Two")
        let dir3 = root.appendingPathComponent("Three")
        for d in [dir1, dir2, dir3] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }

        let pane = FilePaneViewModel(initialURL: dir1)
        pane.selectNextTab()
        pane.selectPreviousTab()
        #expect(pane.activeTabIndex == 0)

        pane.addTab(url: dir2)
        pane.addTab(url: dir3)
        pane.selectTab(at: 0)
        #expect(pane.tabs.count == 3)
        #expect(pane.activeTabIndex == 0)

        pane.selectNextTab()
        #expect(pane.activeTabIndex == 1)
        pane.selectNextTab()
        #expect(pane.activeTabIndex == 2)
        pane.selectNextTab()
        #expect(pane.activeTabIndex == 0)

        pane.selectPreviousTab()
        #expect(pane.activeTabIndex == 2)
        pane.selectPreviousTab()
        #expect(pane.activeTabIndex == 1)
    }

    @Test("Ctrl+Tab и Ctrl+Shift+Tab переключают вкладки без смены панели, а Tab переключает панель")
    @MainActor
    func ctrlTabCyclesTabsAndRegularTabSwitchesPanel() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let tab1 = root.appendingPathComponent("Tab1")
        let tab2 = root.appendingPathComponent("Tab2")
        let tab3 = root.appendingPathComponent("Tab3")
        for d in [tab1, tab2, tab3] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }

        let suiteName = "MacComanderTabSwitchUI.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: tab1)
        workspace.leftPane.addTab(url: tab2)
        workspace.leftPane.addTab(url: tab3)
        workspace.leftPane.selectTab(at: 0)
        _ = workspace.rightPane.navigate(to: root)

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 500),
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
        let sortedTables = Self.findTables(in: try #require(window.contentView))
            .sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }
        let leftTable = sortedTables[0]
        let rightTable = sortedTables[1]
        window.makeFirstResponder(leftTable)

        let ctrlTab = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))
        let ctrlShiftTab = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control, .shift],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))
        let plainTab = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))

        // Ctrl+Tab: 0 -> 1 -> 2 -> 0, панель остаётся .left, фокус на leftTable
        leftTable.keyDown(with: ctrlTab)
        #expect(workspace.leftPane.activeTabIndex == 1)
        #expect(workspace.activePanel == .left)

        leftTable.keyDown(with: ctrlTab)
        #expect(workspace.leftPane.activeTabIndex == 2)
        #expect(workspace.activePanel == .left)

        leftTable.keyDown(with: ctrlTab)
        #expect(workspace.leftPane.activeTabIndex == 0)
        #expect(workspace.activePanel == .left)

        // Ctrl+Shift+Tab: 0 -> 2, панель остаётся .left
        leftTable.keyDown(with: ctrlShiftTab)
        #expect(workspace.leftPane.activeTabIndex == 2)
        #expect(workspace.activePanel == .left)

        // Обычный Tab без Control переключает панель в .right
        leftTable.keyDown(with: plainTab)
        try await waitUntil { workspace.activePanel == .right && window.firstResponder === rightTable }
        #expect(workspace.activePanel == .right)

        // При 1 вкладке в правой панели Ctrl+Tab не перебрасывает обратно в левую
        rightTable.keyDown(with: ctrlTab)
        #expect(workspace.rightPane.activeTabIndex == 0)
        #expect(workspace.activePanel == .right)

        // Классификация глобального монитора
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 48, charactersIgnoringModifiers: "\t", modifierFlags: [.control], isTextInputFocused: false) == .selectNextTab)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 48, charactersIgnoringModifiers: "\t", modifierFlags: [.control, .shift], isTextInputFocused: false) == .selectPreviousTab)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 48, charactersIgnoringModifiers: "\t", modifierFlags: [], isTextInputFocused: false) == nil)
    }
}
