import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Sorting Folders First & Header Indicator Tests", .serialized)
struct SortingAndHeaderIndicatorTests {
    private static func makeItem(
        _ name: String,
        isDirectory: Bool,
        size: Int64?,
        isParent: Bool = false
    ) -> FileItem {
        let loc = VFSLocation.local(URL(fileURLWithPath: "/tmp/\(name)"))
        if isParent { return FileItem.parentEntry(at: loc) }
        return FileItem(
            name: name,
            isDirectory: isDirectory,
            size: size,
            modificationDate: Date(timeIntervalSince1970: 1_700_000_000),
            permissions: FilePermissions(mode: isDirectory ? 0o040755 : 0o100644),
            location: loc
        )
    }

    @Test("foldersFirst: true держит папки сверху по размеру, а .app-приложения и файлы ниже по размеру")
    func foldersFirstSeparatesRealFoldersFromAppBundlesAndFiles() {
        let items = [
            Self.makeItem("big.iso", isDirectory: false, size: 500),
            Self.makeItem("MyApp.app", isDirectory: true, size: 400),
            Self.makeItem("small_dir", isDirectory: true, size: 10),
            Self.makeItem("..", isDirectory: true, size: nil, isParent: true),
            Self.makeItem("huge_dir", isDirectory: true, size: 100),
            Self.makeItem("tiny.txt", isDirectory: false, size: 5)
        ]

        let foldersOnTop = FileSortDescriptor(column: .size, direction: .descending, foldersFirst: true)
        let sortedTop = foldersOnTop.sort(items).map(\.name)
        #expect(sortedTop == ["..", "huge_dir", "small_dir", "big.iso", "MyApp.app", "tiny.txt"])

        let mixed = FileSortDescriptor(column: .size, direction: .descending, foldersFirst: false)
        let sortedMixed = mixed.sort(items).map(\.name)
        #expect(sortedMixed == ["..", "big.iso", "MyApp.app", "huge_dir", "small_dir", "tiny.txt"])
    }

    @Test("AppSettingsStore.foldersAlwaysOnTop: дефолт true, сохранение false и миграция legacy JSON")
    @MainActor
    func foldersAlwaysOnTopPersistenceAndMigration() throws {
        let suiteName = "MC-FoldersTop-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let key = "test.folders.top"
        let store = AppSettingsStore(defaults: defaults, storageKey: key)
        #expect(store.foldersAlwaysOnTop == true)

        store.foldersAlwaysOnTop = false
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: key)
        #expect(reloaded.foldersAlwaysOnTop == false)

        let legacyJSON = """
        { "showTabCloseButtons": true, "shortcuts": {} }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "test.folders.legacy")
        let migrated = AppSettingsStore(defaults: defaults, storageKey: "test.folders.legacy")
        #expect(migrated.foldersAlwaysOnTop == true)
    }

    @Test("FilePaneViewModel.setFoldersAlwaysOnTop пересортировывает список и наследуется новыми вкладками")
    @MainActor
    func paneToggleFoldersAlwaysOnTopAndNewTabInheritance() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-FoldersPane-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pane = FilePaneViewModel(initialURL: tempDir)
        pane.sortDescriptor = FileSortDescriptor(column: .size, direction: .descending, foldersFirst: true)
        pane.items = [
            Self.makeItem("..", isDirectory: true, size: nil, isParent: true),
            Self.makeItem("folder", isDirectory: true, size: 50),
            Self.makeItem("archive.zip", isDirectory: false, size: 500)
        ]

        pane.setFoldersAlwaysOnTop(true)
        #expect(pane.items.map(\.name) == ["..", "folder", "archive.zip"])

        pane.setFoldersAlwaysOnTop(false)
        #expect(pane.items.map(\.name) == ["..", "archive.zip", "folder"])
        #expect(pane.sortDescriptor.foldersFirst == false)

        pane.addTab(url: tempDir)
        #expect(pane.sortDescriptor.foldersFirst == false)
    }

    @Test("ThemedTableHeaderView.syncSortIndicator отображает индикатор ровно на одном активном столбце")
    @MainActor
    func headerSortIndicatorStrictlySingleColumn() throws {
        let tableView = NSTableView()
        tableView.headerView = ThemedTableHeaderView()
        ThemedTableViews.configureColumns(on: tableView)
        #expect(tableView.tableColumns.count == 5)

        func activeStates() -> [String: Bool?] {
            var map: [String: Bool?] = [:]
            for col in tableView.tableColumns {
                let cell = col.headerCell as? ThemedTableHeaderCell
                map[col.identifier.rawValue] = cell?.sortAscending
                #expect(tableView.indicatorImage(in: col) == nil)
            }
            return map
        }

        ThemedTableHeaderView.syncSortIndicator(
            sortDescriptor: FileSortDescriptor(column: .size, direction: .descending),
            on: tableView
        )
        let sizeState = activeStates()
        #expect(sizeState.values.compactMap { $0 }.count == 1)
        #expect(sizeState["size"] == false)

        ThemedTableHeaderView.syncSortIndicator(
            sortDescriptor: FileSortDescriptor(column: .modificationDate, direction: .ascending),
            on: tableView
        )
        let dateState = activeStates()
        #expect(dateState.values.compactMap { $0 }.count == 1)
        #expect(dateState["modificationDate"] == .some(true))
        #expect(dateState["size"] == .some(nil))

        let sourceCell = try #require(tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("modificationDate"))?.headerCell as? ThemedTableHeaderCell)
        let copiedCell = try #require(sourceCell.copy() as? ThemedTableHeaderCell)
        #expect(copiedCell.sortAscending == true)
    }
}
