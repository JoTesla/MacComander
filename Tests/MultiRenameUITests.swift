import CoreModels
import CoreOperations
import Foundation
import Testing
@testable import MacCommanderUI

@Suite("MultiRenameUI Tests")
struct MultiRenameUITests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderMRTUI-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("MultiRenameViewModel: фоновый live-предпросмотр, блокировка во время пересчёта, execute и Undo")
    @MainActor
    func viewModelExecuteAndUndo() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = root.appendingPathComponent("doc_a.txt")
        let f2 = root.appendingPathComponent("doc_b.txt")
        try Data("A".utf8).write(to: f1)
        try Data("B".utf8).write(to: f2)

        let items = [
            FileItem(name: "doc_a.txt", isDirectory: false, location: .local(f1)),
            FileItem(name: "doc_b.txt", isDirectory: false, location: .local(f2))
        ]

        let tools = ToolsCoordinator()
        tools.openMultiRename(items: items)
        #expect(tools.isMultiRenamePresented)

        var reloadCount = 0
        let vm = MultiRenameViewModel(
            items: items,
            lastTransaction: tools.lastRenameTransaction,
            onTransactionSaved: { tools.lastRenameTransaction = $0 },
            onReload: { reloadCount += 1 }
        )

        await vm.refreshPreviewNow()
        #expect(!vm.canExecute)

        // При изменении правила включается фоновый пересчёт, и canExecute временно false.
        vm.rule.nameTemplate = "same"
        #expect(vm.isRefreshingPreview)
        #expect(!vm.canExecute)
        await vm.refreshPreviewNow()
        #expect(vm.hasCollisionsOrErrors)
        #expect(!vm.canExecute)

        // Уникальное имя со счётчиком и верхним регистром.
        vm.rule.nameTemplate = "item_[C]"
        vm.rule.counterStart = 1
        vm.rule.counterDigits = 2
        vm.rule.caseMode = .uppercase
        await vm.refreshPreviewNow()
        #expect(!vm.hasCollisionsOrErrors)
        #expect(vm.canExecute)
        #expect(vm.previewItems[0].newName == "ITEM_01.TXT")
        #expect(vm.previewItems[1].newName == "ITEM_02.TXT")

        let ok = await vm.executeRename()
        #expect(ok)
        #expect(reloadCount == 1)
        #expect(tools.lastRenameTransaction != nil)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("ITEM_01.TXT").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("ITEM_02.TXT").path))

        // После переименования items обновлены на новые пути -> повторный запуск не падает на ENOENT.
        #expect(vm.items.map(\.name) == ["ITEM_01.TXT", "ITEM_02.TXT"])
        #expect(!vm.canExecute)

        // Повторное открытие VM с сохранённой транзакцией в ToolsCoordinator позволяет сделать Undo.
        let reopenedVM = MultiRenameViewModel(
            items: [],
            lastTransaction: tools.lastRenameTransaction,
            onTransactionSaved: { tools.lastRenameTransaction = $0 },
            onReload: { reloadCount += 1 }
        )
        #expect(reopenedVM.canUndo)
        let undone = await reopenedVM.undoLastRename()
        #expect(undone)
        #expect(reloadCount == 2)
        #expect(tools.lastRenameTransaction == nil)
        #expect(FileManager.default.fileExists(atPath: f1.path))
        #expect(FileManager.default.fileExists(atPath: f2.path))
    }
}
