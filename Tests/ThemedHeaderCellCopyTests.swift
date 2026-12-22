import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("ThemedHeaderCell Copy Safety Tests")
struct ThemedHeaderCellCopyTests {
    @Test("ThemedTableHeaderCell: многократное NSCell.copy() и удаление ThemedTableRowView не вызывают over-release")
    @MainActor
    func headerCellCopyWithHeapAllocatedThemeIsMemorySafe() throws {
        // Формируем длинные heap-строки через JSONSerialization (включая __NSCFString),
        // аналогично реально импортированным темам из онлайн-каталогов.
        let jsonText = """
        {
          "name": "Dynamic Heap Allocated Theme Name For MacComander Regression Check",
          "type": "dark",
          "colors": {
            "editor.background": "#1E222A",
            "editor.foreground": "#E5E9F0",
            "statusBar.background": "#2E3440"
          }
        }
        """
        let dynamicTheme = try ExternalThemeImporter.importTheme(
            from: Data(jsonText.utf8),
            fallbackName: "Fallback Heap Theme Name",
            fileExtension: "json"
        )

        let cell = ThemedTableHeaderCell(textCell: "Имя")
        cell.theme = dynamicTheme
        cell.sortAscending = false
        #expect(cell.theme.id == dynamicTheme.id)
        #expect(cell.theme.name == dynamicTheme.name)
        #expect(cell.sortAscending == false)

        var copies: [ThemedTableHeaderCell] = []
        for _ in 0..<200 {
            try autoreleasepool {
                let copied = try #require(cell.copy() as? ThemedTableHeaderCell)
                #expect(copied.theme.id == dynamicTheme.id)
                #expect(copied.theme.name == dynamicTheme.name)
                #expect(copied.sortAscending == false)
                copies.append(copied)
            }
        }
        copies.removeAll()

        autoreleasepool {
            let rowView = ThemedTableRowView()
            rowView.theme = dynamicTheme
            rowView.isActivePanel = true
            rowView.isMarkedItem = true
            #expect(rowView.theme == dynamicTheme)
        }

        // Проверяем, что исходный экземпляр ячейки и после уничтожения всех копий хранит неповреждённую тему.
        #expect(cell.theme.id == dynamicTheme.id)
        #expect(cell.theme.name == dynamicTheme.name)
    }
}
