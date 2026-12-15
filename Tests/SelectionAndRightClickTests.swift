import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Selection and Right Click Tests")
struct SelectionAndRightClickTests {
    private func makeItems(in dir: URL, names: [String]) -> [FileItem] {
        let parent = FileItem(name: "..", isDirectory: true, isParentEntry: true, location: .local(dir))
        let entries = names.map {
            FileItem(name: $0, isDirectory: false, size: 64, location: .local(dir.appendingPathComponent($0)))
        }
        return [parent] + entries
    }

    @Test("extendShiftSelection: расширение и сужение диапазона с сохранением выделения и пропуском ..")
    @MainActor
    func shiftRangeSelection() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MC-Shift-\(UUID().uuidString)")
        let pane = FilePaneViewModel(initialURL: dir)
        let items = makeItems(in: dir, names: ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"])
        pane.replaceItemsForTesting(items)

        // Заранее отмеченный файл сохраняется при начале Shift-выделения
        pane.toggleSelection(for: items[5]) // e.txt
        pane.cursorID = items[1].id // a.txt

        // Shift+Down до c.txt (индекс 3)
        pane.extendShiftSelection(to: 3)
        #expect(pane.cursorID == items[3].id)
        #expect(pane.selectedIDs == [items[1].id, items[2].id, items[3].id, items[5].id])

        // Сужение обратно вверх до b.txt (индекс 2)
        pane.extendShiftSelection(to: 2)
        #expect(pane.cursorID == items[2].id)
        #expect(pane.selectedIDs == [items[1].id, items[2].id, items[5].id])

        // Расширение вверх до .. (индекс 0): .. не попадает в selectedIDs
        pane.extendShiftSelection(to: 0)
        #expect(!pane.selectedIDs.contains(items[0].id))
        #expect(pane.selectedIDs.contains(items[1].id))

        // Сброс якоря начинает новый диапазон от нового курсора
        pane.clearShiftSelectionAnchor()
        pane.cursorID = items[3].id
        pane.extendShiftSelection(to: 4)
        #expect(pane.selectedIDs.contains(items[3].id))
        #expect(pane.selectedIDs.contains(items[4].id))
    }

    @Test("toggleSelection(at:forcedState:): переключение и принудительная прокраска для ПКМ")
    @MainActor
    func toggleSelectionAtIndex() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MC-RMB-\(UUID().uuidString)")
        let pane = FilePaneViewModel(initialURL: dir)
        let items = makeItems(in: dir, names: ["one.txt", "two.txt", "three.txt"])
        pane.replaceItemsForTesting(items)

        #expect(pane.toggleSelection(at: 0) == nil)
        #expect(pane.toggleSelection(at: 1) == true)
        #expect(pane.selectedIDs == [items[1].id])
        #expect(pane.cursorID == items[1].id)

        #expect(pane.toggleSelection(at: 2, forcedState: true) == true)
        #expect(pane.toggleSelection(at: 3, forcedState: true) == true)
        #expect(pane.selectedIDs == [items[1].id, items[2].id, items[3].id])

        #expect(pane.toggleSelection(at: 1, forcedState: false) == false)
        #expect(pane.selectedIDs == [items[2].id, items[3].id])
    }

    @Test("AppSettingsStore: rightClickMode и удаление ShortcutAction.saveTabsSession")
    @MainActor
    func rightClickSettingAndRemovedSaveTabsSession() {
        let suiteName = "MC-Settings-RMB-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(!ShortcutAction.allCases.map(\.rawValue).contains("saveTabsSession"))

        let legacyJSON = """
        {
          "showTabCloseButtons": true,
          "shortcuts": { "saveTabsSession": { "key": "s", "command": true, "shift": true, "option": false, "control": false } }
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "test.rmb")
        let migrated = AppSettingsStore(defaults: defaults, storageKey: "test.rmb")
        #expect(migrated.rightClickMode == .contextMenu)

        migrated.rightClickMode = .selectFiles
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.rmb")
        #expect(reloaded.rightClickMode == .selectFiles)
    }

    @Test("FileContextMenuBuilder: состав контекстного меню для файла и пустого места")
    @MainActor
    func contextMenuBuilderItems() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MC-Menu-\(UUID().uuidString)")
        let pane = FilePaneViewModel(initialURL: dir)
        let items = makeItems(in: dir, names: ["readme.md"])
        pane.replaceItemsForTesting(items)

        let callbacks = FilePaneActionCallbacks(
            onOpenLister: {},
            onEditFile: {},
            onOpenQuickLook: {},
            onCopy: {},
            onMove: {},
            onCreateDirectory: {},
            onDelete: { _ in },
            onStartInlineRename: {}
        )

        let fileMenu = FileContextMenuBuilder.makeMenu(pane: pane, targetRow: 1, callbacks: callbacks)
        let fileTitles = fileMenu.items.map(\.title)
        #expect(fileTitles.contains("Открыть"))
        #expect(fileTitles.contains("Просмотр (F3)"))
        #expect(fileTitles.contains("Правка (F4)"))
        #expect(fileTitles.contains("Копировать (F5)"))
        #expect(fileTitles.contains("Удалить в корзину (F8)"))
        #expect(fileTitles.contains("Показать в Finder"))

        let emptyMenu = FileContextMenuBuilder.makeMenu(pane: pane, targetRow: nil, callbacks: callbacks)
        let emptyTitles = emptyMenu.items.map(\.title)
        #expect(emptyTitles.contains("Новая папка (F7)"))
        #expect(emptyTitles.contains("Выделить всё (Cmd+A)"))
    }

    @Test("Space сохраняет курсор на строке, Insert сдвигает вниз, Shift+Down не сбрасывает в начало")
    @MainActor
    func spaceAndInsertKeepCursorInTable() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("MC-SpaceCursor-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let subDir = tempDir.appendingPathComponent("folderA")
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: subDir.appendingPathComponent("inside.txt"))
        for name in ["alpha.txt", "beta.txt", "delta.txt", "gamma.txt"] {
            try Data(name.utf8).write(to: tempDir.appendingPathComponent(name))
        }

        let suiteName = "MC-SpaceCursor-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: tempDir)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.count >= 6 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(workspace.leftPane.visibleItems.count >= 6)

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
        let leftTable = tables.sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }[0]
        window.makeFirstResponder(leftTable)

        let targetRow = 3
        let targetItem = workspace.leftPane.visibleItems[targetRow]
        leftTable.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
        workspace.leftPane.cursorID = targetItem.id
        try await Task.sleep(for: .milliseconds(50))

        let spaceEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        ))
        leftTable.keyDown(with: spaceEvent)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        #expect(workspace.leftPane.selectedIDs.contains(targetItem.id))
        #expect(leftTable.selectedRow == targetRow)
        #expect(workspace.leftPane.cursorID == targetItem.id)

        let insertEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 114
        ))
        leftTable.keyDown(with: insertEvent)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        #expect(!workspace.leftPane.selectedIDs.contains(targetItem.id))
        #expect(leftTable.selectedRow == targetRow + 1)
        #expect(workspace.leftPane.cursorID == workspace.leftPane.visibleItems[targetRow + 1].id)

        let shiftDownEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.shift, .numericPad, .function],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            charactersIgnoringModifiers: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            isARepeat: false, keyCode: 125
        ))
        leftTable.keyDown(with: shiftDownEvent)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        #expect(leftTable.selectedRow == targetRow + 2)
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView { result.append(table) }
        for subview in view.subviews { result.append(contentsOf: findTables(in: subview)) }
        return result
    }
}
