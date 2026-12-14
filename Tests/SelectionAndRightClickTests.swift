import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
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
}
