import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Drag and Drop Tests")
struct DragAndDropTests {
    @Test("TableDragDropSupport: маски операций для внешнего и локального DnD включают .generic")
    @MainActor
    func dragOperationMasksIncludeGeneric() {
        #expect(TableDragDropSupport.externalDragMask.contains(.copy))
        #expect(TableDragDropSupport.externalDragMask.contains(.move))
        #expect(TableDragDropSupport.externalDragMask.contains(.link))
        #expect(TableDragDropSupport.externalDragMask.contains(.generic))

        #expect(TableDragDropSupport.localDragMask.contains(.copy))
        #expect(TableDragDropSupport.localDragMask.contains(.move))
        #expect(TableDragDropSupport.localDragMask.contains(.generic))
    }

    @Test("TableDragDropSupport: pasteboardWriter и populatePasteboard для файлов с пробелами и кириллицей")
    @MainActor
    func pasteboardWriterAndMultiFilePopulation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MCDrag-\(UUID().uuidString)")
        let v1 = dir.appendingPathComponent("1. Фундамент.mp4")
        let v2 = dir.appendingPathComponent("2. Аудио дорожка.mp3")
        let parentItem = FileItem(name: "..", isDirectory: true, isParentEntry: true, location: .local(dir))
        let localItem = FileItem(name: v1.lastPathComponent, isDirectory: false, isParentEntry: false, size: 100, location: .local(v1))
        let remoteItem = FileItem(name: "movie.mkv", isDirectory: false, isParentEntry: false, size: 100, location: .remote(profileID: UUID(), path: "/movie.mkv"))

        #expect(TableDragDropSupport.pasteboardWriter(for: parentItem) == nil)
        #expect(TableDragDropSupport.pasteboardWriter(for: remoteItem) == nil)
        let writer = TableDragDropSupport.pasteboardWriter(for: localItem) as? URL
        #expect(writer?.standardizedFileURL == v1.standardizedFileURL)

        let pb = NSPasteboard.withUniqueName()
        TableDragDropSupport.populatePasteboard(pb, with: [v1, v2])

        let readURLs = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(readURLs?.map(\.standardizedFileURL) == [v1.standardizedFileURL, v2.standardizedFileURL])

        let filenames = pb.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String]
        #expect(filenames == [v1.standardizedFileURL.path, v2.standardizedFileURL.path])
    }

    @Test("TableDragDropSupport.dragURLs: перетаскивание выделенной группы vs одиночного элемента и пропуска ..")
    @MainActor
    func dragURLsRespectSelection() {
        let dir = URL(fileURLWithPath: "/tmp/MCDragSelection")
        let parent = FileItem(name: "..", isDirectory: true, isParentEntry: true, location: .local(dir))
        let a = FileItem(name: "a.mp4", isDirectory: false, isParentEntry: false, location: .local(dir.appendingPathComponent("a.mp4")))
        let b = FileItem(name: "b.mp4", isDirectory: false, isParentEntry: false, location: .local(dir.appendingPathComponent("b.mp4")))
        let c = FileItem(name: "c.mp4", isDirectory: false, isParentEntry: false, location: .local(dir.appendingPathComponent("c.mp4")))
        let visible = [parent, a, b, c]
        let selected: Set<String> = [a.id, c.id]

        #expect(TableDragDropSupport.dragURLs(forInitiatingRow: 0, visibleItems: visible, selectedIDs: selected).isEmpty)
        #expect(TableDragDropSupport.dragURLs(forInitiatingRow: 1, visibleItems: visible, selectedIDs: selected) == [
            dir.appendingPathComponent("a.mp4").standardizedFileURL,
            dir.appendingPathComponent("c.mp4").standardizedFileURL
        ])
        #expect(TableDragDropSupport.dragURLs(forInitiatingRow: 2, visibleItems: visible, selectedIDs: selected) == [
            dir.appendingPathComponent("b.mp4").standardizedFileURL
        ])
    }

    @Test("CommanderTableView, CommanderCollectionView и CollectionDragSource настроены для внешнего DnD")
    @MainActor
    func viewsDisableWindowDragAndProvideExternalMask() {
        let table = CommanderTableView()
        let collection = CommanderCollectionView()
        #expect(!table.mouseDownCanMoveWindow)
        #expect(!collection.mouseDownCanMoveWindow)

        #expect(CollectionDragSource.operationMask(for: .outsideApplication) == TableDragDropSupport.externalDragMask)
        #expect(CollectionDragSource.operationMask(for: .withinApplication) == TableDragDropSupport.localDragMask)

        let items = TableDragDropSupport.makeDraggingItems(
            for: [URL(fileURLWithPath: "/tmp/a.mp4"), URL(fileURLWithPath: "/tmp/b.mp4")],
            at: NSPoint(x: 40, y: 40)
        )
        #expect(items.count == 2)
    }
}
