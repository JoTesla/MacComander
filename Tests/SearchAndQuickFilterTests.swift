import CoreModels
import Foundation
import Testing
@testable import MacCommanderUI

@Suite("SearchAndQuickFilter Tests")
struct SearchAndQuickFilterTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderSearchUI-\(UUID().uuidString)")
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

        let suiteName = "MacCommanderSearchPersist.\(UUID().uuidString)"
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
}
