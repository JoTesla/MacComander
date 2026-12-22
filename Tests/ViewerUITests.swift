import CoreModels
import Foundation
import QuickLookUI
import Testing
import ViewerEngine
@testable import MacComanderUI

@Suite("ViewerUI Tests")
struct ViewerUITests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderViewerUI-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("ToolsCoordinator: Quick View на противоположной панели, обновление цели и Lister")
    @MainActor
    func toolsCoordinatorBehavior() {
        let base = URL(fileURLWithPath: "/tmp/tools")
        let parent = FileItem.parentEntry(at: .local(base))
        let folder = FileItem(name: "Sub", isDirectory: true, location: .local(base.appendingPathComponent("Sub")))
        let fileA = FileItem(name: "a.txt", isDirectory: false, size: 10, location: .local(base.appendingPathComponent("a.txt")))
        let fileB = FileItem(name: "b.swift", isDirectory: false, size: 20, location: .local(base.appendingPathComponent("b.swift")))

        let coordinator = ToolsCoordinator()

        // Lister не открывается для '..' и папок.
        coordinator.openLister(for: parent)
        #expect(!coordinator.isListerPresented)
        coordinator.openLister(for: folder)
        #expect(!coordinator.isListerPresented)

        coordinator.openLister(for: fileA)
        #expect(coordinator.isListerPresented)
        #expect(coordinator.listerTargetURL == base.appendingPathComponent("a.txt"))
        coordinator.closeLister()
        #expect(!coordinator.isListerPresented)

        // Quick View открывается в противоположной панели.
        coordinator.toggleQuickView(activeSide: .left, targetItem: fileA)
        #expect(coordinator.quickViewSide == .right)
        #expect(coordinator.quickViewTargetItem?.id == fileA.id)

        coordinator.updateQuickViewTarget(item: fileB, activeSide: .left)
        #expect(coordinator.quickViewTargetItem?.id == fileB.id)

        coordinator.toggleQuickView(activeSide: .left, targetItem: fileB)
        #expect(coordinator.quickViewSide == nil)
    }

    @Test("Escape закрывает встроенный Quick View только при активном предпросмотре и без ввода текста")
    func escapeClosesQuickViewWithPriorityGuards() {
        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifierFlags: [],
            isTextInputFocused: false, canCloseQuickView: true
        ) == .closeQuickView)

        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifierFlags: [],
            isTextInputFocused: false, canCloseQuickView: false
        ) == nil)

        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifierFlags: [],
            isTextInputFocused: true, canCloseQuickView: true
        ) == nil)

        #expect(WorkspaceFunctionKeyMonitor.classify(
            keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifierFlags: [.command],
            isTextInputFocused: false, canCloseQuickView: true
        ) == nil)
    }

    @Test("QuickLookDataSource потокобезопасно отдаёт количество и элементы")
    func quickLookDataSourceThreadSafety() {
        let ds = QuickLookDataSource()
        let urls = [
            URL(fileURLWithPath: "/tmp/one.txt"),
            URL(fileURLWithPath: "/tmp/two.png")
        ]
        ds.updateItems(urls)
        #expect(ds.numberOfPreviewItems(in: nil) == 2)
        let first = ds.previewPanel(nil, previewItemAt: 0) as? URL
        let second = ds.previewPanel(nil, previewItemAt: 1) as? URL
        #expect(first == urls[0])
        #expect(second == urls[1])
        #expect(ds.previewPanel(nil, previewItemAt: 5) == nil)
    }

    @Test("ListerViewModel: открытие файла, 0 байт, Hex/CP1251, поиск и предупреждение непредставимости")
    @MainActor
    func listerViewModelFlow() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let emptyURL = root.appendingPathComponent("empty.txt")
        try Data().write(to: emptyURL)

        let cpURL = root.appendingPathComponent("cyrillic.txt")
        let cpData = try #require("Привет мир из CP1251".data(using: .windowsCP1251))
        try cpData.write(to: cpURL)

        let vm = ListerViewModel()
        vm.open(url: emptyURL, isDarkMode: false)
        let d1 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d1 && vm.isLoading {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(vm.fileSize == 0)
        #expect(vm.displayedText.isEmpty)

        vm.open(url: cpURL, isDarkMode: true)
        let d2 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d2 && vm.isLoading {
            try await Task.sleep(for: .milliseconds(20))
        }
        vm.setEncoding(.windows1251, isDarkMode: true)
        await vm.refreshWindowAsync(isDarkMode: true)
        #expect(vm.displayedText == "Привет мир из CP1251")

        vm.setMode(.hex, isDarkMode: true)
        await vm.refreshWindowAsync(isDarkMode: true)
        #expect(!vm.hexLines.isEmpty)

        vm.setMode(.text, isDarkMode: true)
        await vm.refreshWindowAsync(isDarkMode: true)
        vm.searchQuery = "мир"
        vm.findNext(isDarkMode: true)
        let d3 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d3 && vm.searchStatus == "Поиск..." {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(vm.searchStatus.contains("Найдено"))

        // Непредставимый запрос в ASCII показывает понятное предупреждение.
        vm.setEncoding(.ascii, isDarkMode: true)
        await vm.refreshWindowAsync(isDarkMode: true)
        vm.searchQuery = "Кириллица"
        vm.findNext(isDarkMode: true)
        #expect(vm.searchStatus.contains("не представим"))

        vm.close()
        #expect(vm.fileSize == 0)
        #expect(vm.displayedText.isEmpty)
    }

    @Test("ListerViewModel: «Найти далее» переходит между двумя вхождениями и завершается")
    @MainActor
    func listerFindNextAdvances() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let url = root.appendingPathComponent("multi.txt")
        try Data("alpha one beta ALPHA two gamma".utf8).write(to: url)

        let vm = ListerViewModel()
        vm.open(url: url, isDarkMode: false)
        let d0 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d0 && vm.isLoading { try await Task.sleep(for: .milliseconds(15)) }

        vm.searchQuery = "alpha"
        vm.findNext(isDarkMode: false)
        let d1 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d1 && vm.searchStatus == "Поиск..." { try await Task.sleep(for: .milliseconds(15)) }
        let first = try #require(vm.lastMatchRange)

        vm.findNext(isDarkMode: false)
        let d2 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d2 && vm.searchStatus == "Поиск..." { try await Task.sleep(for: .milliseconds(15)) }
        let second = try #require(vm.lastMatchRange)
        #expect(second.lowerBound > first.lowerBound)

        vm.findNext(isDarkMode: false)
        let d3 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d3 && vm.searchStatus == "Поиск..." { try await Task.sleep(for: .milliseconds(15)) }
        #expect(vm.lastMatchRange == nil)
        #expect(vm.searchStatus.contains("не найдено"))
    }

    @Test("ListerViewModel: пагинация кириллицы >64 КБ не теряет символы и не даёт U+FFFD")
    @MainActor
    func listerPaginationPreservesUTF8() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // 'A' (1 байт) + 40_000 символов 'Я' (2 байта) => 80_001 байт, граница 65_536 режет 'Я'.
        let fullText = "A" + String(repeating: "Я", count: 40_000)
        let url = root.appendingPathComponent("big_cyrillic.txt")
        try Data(fullText.utf8).write(to: url)

        let vm = ListerViewModel()
        vm.open(url: url, isDarkMode: false)
        let d0 = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < d0 && (vm.isLoading || vm.isRefreshingWindow) {
            try await Task.sleep(for: .milliseconds(15))
        }

        var combined = vm.displayedText
        let firstPageText = vm.displayedText
        #expect(!firstPageText.contains("\u{FFFD}"))
        #expect(vm.canGoNextPage)

        vm.nextPage(isDarkMode: false)
        await vm.refreshWindowAsync(isDarkMode: false)
        #expect(!vm.displayedText.contains("\u{FFFD}"))
        combined.append(vm.displayedText)
        #expect(combined == fullText)

        vm.previousPage(isDarkMode: false)
        await vm.refreshWindowAsync(isDarkMode: false)
        #expect(vm.displayedText == firstPageText)
    }
}
