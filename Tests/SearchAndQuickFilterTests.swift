import AppKit
import CoreModels
import Foundation
import SwiftUI
import Testing
@testable import MacComanderUI

@Suite("SearchAndQuickFilter Tests")
struct SearchAndQuickFilterTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderSearchUI-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Быстрый фильтр фильтрует регистронезависимо, сохраняет .. и сбрасывается")
    @MainActor
    func quickFilterBehavior() {
        let base = URL(fileURLWithPath: "/tmp/qf")
        let pane = FilePaneViewModel(initialURL: base)
        let parent = FileItem.parentEntry(at: .local(base))
        let f1 = FileItem(name: "Report_2026.pdf", isDirectory: false, size: 100, location: .local(base.appendingPathComponent("Report_2026.pdf")))
        let f2 = FileItem(name: "notes.txt", isDirectory: false, size: 50, location: .local(base.appendingPathComponent("notes.txt")))
        let f3 = FileItem(name: "daily_report.md", isDirectory: false, size: 70, location: .local(base.appendingPathComponent("daily_report.md")))

        pane.replaceItemsForTesting([parent, f1, f2, f3])
        #expect(pane.visibleItems.count == 4)

        pane.appendQuickFilterCharacter("rep")
        #expect(pane.isQuickFilterVisible)
        let filteredNames = pane.visibleItems.map(\.name)
        #expect(filteredNames.first == "..")
        #expect(Set(filteredNames) == Set(["..", "Report_2026.pdf", "daily_report.md"]))

        pane.clearQuickFilter()
        #expect(!pane.isQuickFilterVisible)
        #expect(pane.quickFilterText.isEmpty)
        #expect(pane.visibleItems.count == 4)
    }

    @Test("Вкладка поиска актуализируется после удаления, выходит при navigate и не сохраняется в сессию")
    @MainActor
    func searchTabLifecycleAndPersistence() async throws {
        let root = try makeTempDir()
        let otherDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: otherDir)
        }

        let keepFile = root.appendingPathComponent("keep.swift")
        let deleteFile = root.appendingPathComponent("gone.swift")
        let otherFile = otherDir.appendingPathComponent("real_dir_file.txt")
        try Data("a".utf8).write(to: keepFile)
        try Data("b".utf8).write(to: deleteFile)
        try Data("c".utf8).write(to: otherFile)

        let suiteName = "MacComanderSearchPersist.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: root)

        let vm = SearchSheetViewModel(initialRootURL: root)
        vm.namePattern = "*.swift"
        vm.startSearch()
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if !vm.isSearching && vm.results.count == 2 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(vm.results.count == 2)

        vm.feedResults(to: workspace.leftPane)
        #expect(workspace.leftPane.isActiveTabSearchResults)
        #expect(workspace.leftPane.items.count == 2)

        // Вкладка поиска не должна попадать в снимок сессии.
        let snapshot = try #require(WorkspaceSessionSnapshot.load(from: defaults))
        #expect(snapshot.leftTabs.allSatisfy { !$0.isSearchResults })

        // Удаление одного из найденных файлов + reload убирает его из панели.
        try FileManager.default.removeItem(at: deleteFile)
        workspace.leftPane.reload()
        let reloadDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < reloadDeadline {
            if workspace.leftPane.items.count == 1 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(workspace.leftPane.items.map(\.name) == ["keep.swift"])

        // Навигация из вкладки поиска сбрасывает searchResultsID и открывает реальную папку.
        _ = workspace.leftPane.navigate(to: otherDir)
        #expect(!workspace.leftPane.isActiveTabSearchResults)
        let navDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < navDeadline {
            if workspace.leftPane.items.contains(where: { $0.name == "real_dir_file.txt" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(workspace.leftPane.items.contains(where: { $0.name == "real_dir_file.txt" }))
    }

    @Test("FilePaneViewModel: Backspace удаляет символ фильтра и уважает настройку goUpOnBackspace")
    @MainActor
    func quickFilterBackspaceDeletesCharacterAndRespectsSetting() async throws {
        let parent = try makeTempDir().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: parent) }
        let child = parent.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: child.appendingPathComponent("alpha.txt"))

        let pane = FilePaneViewModel(initialURL: child)
        _ = pane.navigate(to: child)
        for _ in 0..<40 {
            if pane.visibleItems.contains(where: { $0.name == "alpha.txt" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        pane.appendQuickFilterCharacter("ab")
        pane.handleBackspace(allowGoUp: true)
        #expect(pane.quickFilterText == "a")
        #expect(pane.isQuickFilterVisible)
        #expect(pane.currentURL.resolvingSymlinksInPath().path == child.path)

        pane.handleBackspace(allowGoUp: true)
        #expect(pane.quickFilterText.isEmpty)
        #expect(!pane.isQuickFilterVisible)
        #expect(pane.currentURL.resolvingSymlinksInPath().path == child.path)

        pane.handleBackspace(allowGoUp: false)
        #expect(pane.currentURL.resolvingSymlinksInPath().path == child.path)

        pane.handleBackspace(allowGoUp: true)
        #expect(pane.currentURL.resolvingSymlinksInPath().path == parent.path)
    }

    @Test("AppSettingsStore: goUpOnBackspace по умолчанию выключен и сохраняется")
    @MainActor
    func goUpOnBackspaceSettingDefaultAndPersistence() throws {
        let suiteName = "MC-BackspaceSetting-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.backspace")
        #expect(store.goUpOnBackspace == false)

        store.goUpOnBackspace = true
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.backspace")
        #expect(reloaded.goUpOnBackspace == true)

        defaults.set(Data(#"{"showTabCloseButtons":true}"#.utf8), forKey: "test.backspace.legacy")
        let migrated = AppSettingsStore(defaults: defaults, storageKey: "test.backspace.legacy")
        #expect(migrated.goUpOnBackspace == false)
    }

    @Test("NSWindow: плашка быстрого фильтра появляется сразу при наборе, а Backspace стирает символы")
    @MainActor
    func quickFilterBarAppearsImmediatelyAndBackspaceEditsInWindow() async throws {
        let parent = try makeTempDir().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: parent) }
        let child = parent.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("r".utf8).write(to: child.appendingPathComponent("report.txt"))
        try Data("n".utf8).write(to: child.appendingPathComponent("notes.txt"))

        let suiteName = "MC-QFWindow-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettingsStore(defaults: defaults, storageKey: "test.qf.window")
        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: child)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.count >= 3 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(workspace.leftPane.visibleItems.count >= 3)

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 960, height: 500),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let contentView = NSHostingView(
            rootView: WorkspaceRootView(interfaceScale: .constant(.standard), workspace: workspace, settings: settings)
        )
        window.contentView = contentView
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        let tables = Self.findViews(CommanderTableView.self, in: contentView)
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
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }

        try await sendKey(keyCode: 15, chars: "r")
        try await sendKey(keyCode: 14, chars: "e")
        #expect(workspace.leftPane.quickFilterText == "re")
        #expect(workspace.leftPane.isQuickFilterVisible)
        let renderedFields = Self.findViews(NSTextField.self, in: contentView)
        #expect(renderedFields.contains { $0.stringValue == "re" })

        try await sendKey(keyCode: 51, chars: "\u{7F}") // Backspace -> "r"
        #expect(workspace.leftPane.quickFilterText == "r")
        #expect(workspace.leftPane.currentURL.resolvingSymlinksInPath().path == child.path)

        try await sendKey(keyCode: 51, chars: "\u{7F}") // Backspace -> ""
        #expect(workspace.leftPane.quickFilterText.isEmpty)
        #expect(!workspace.leftPane.isQuickFilterVisible)
        #expect(workspace.leftPane.currentURL.resolvingSymlinksInPath().path == child.path)

        try await sendKey(keyCode: 51, chars: "\u{7F}") // Выключено по умолчанию: не выходит
        #expect(workspace.leftPane.currentURL.resolvingSymlinksInPath().path == child.path)

        settings.goUpOnBackspace = true
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        try await sendKey(keyCode: 51, chars: "\u{7F}") // Включено: выходит на уровень вверх
        #expect(workspace.leftPane.currentURL.resolvingSymlinksInPath().path == parent.path)
    }

    @MainActor
    private static func findViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var result: [T] = []
        if let typed = view as? T { result.append(typed) }
        for subview in view.subviews { result.append(contentsOf: findViews(type, in: subview)) }
        return result
    }
}
