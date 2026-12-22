import CoreFileSystem
import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Disk Analyzer Embedded Scan & Empty State Tests", .serialized)
struct DiskAnalyzerEmbeddedScanTests {

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-AnalyzerEmb-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func waitUntilIdle(_ vm: DiskAnalyzerViewModel, timeoutMs: Int = 3000) async {
        var elapsed = 0
        while vm.isScanning && elapsed < timeoutMs {
            try? await Task.sleep(for: .milliseconds(20))
            elapsed += 20
        }
    }

    @Test("Сканирование папки с 3 файлами завершается быстро и не затрагивает родительский диск")
    @MainActor
    func scansOnlyTargetThreeFileFolder() async throws {
        let dir = try makeTempDir("ThreeFiles")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 0x1, count: 1024).write(to: dir.appendingPathComponent("a.bin"))
        try Data(repeating: 0x2, count: 2048).write(to: dir.appendingPathComponent("b.bin"))
        try Data(repeating: 0x3, count: 512).write(to: dir.appendingPathComponent("c.bin"))

        let vm = DiskAnalyzerViewModel(cache: FolderSizeCache())
        let start = ContinuousClock.now
        vm.open(rootURL: dir)
        await waitUntilIdle(vm)
        let elapsed = ContinuousClock.now - start

        #expect(!vm.isScanning)
        #expect(vm.scanRootURL.standardizedFileURL == dir.standardizedFileURL)
        #expect(vm.currentNode?.children.count == 3)
        #expect(elapsed < .seconds(2))
        #expect(vm.errorMessage == nil)
    }

    @Test("Несуществующая папка завершается ошибкой вместо вечного спиннера")
    @MainActor
    func missingFolderSetsErrorInsteadOfEndlessSpinner() async {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-Analyzer-DoesNotExist-\(UUID().uuidString)", isDirectory: true)
        let vm = DiskAnalyzerViewModel(cache: FolderSizeCache())
        vm.open(rootURL: missing)
        await waitUntilIdle(vm)

        #expect(!vm.isScanning)
        #expect(vm.currentNode == nil)
        #expect(vm.errorMessage != nil)
    }

    @Test("ensureLoadedIfIdle() и openOrToggleDiskAnalyzer(hasLoadedContent: false) перезапускают пустую вкладку")
    @MainActor
    func recoversFromCancelledEmptyScan() async throws {
        let dir = try makeTempDir("Recover")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 0x4, count: 4096).write(to: dir.appendingPathComponent("only.dat"))

        let vm = DiskAnalyzerViewModel(cache: FolderSizeCache())
        vm.open(rootURL: dir)
        vm.cancelScan()
        #expect(!vm.isScanning)
        #expect(vm.currentNode == nil)

        // ensureLoadedIfIdle восстанавливает загрузку
        vm.ensureLoadedIfIdle()
        await waitUntilIdle(vm)
        #expect(vm.currentNode?.children.count == 1)

        // openOrToggleDiskAnalyzer с hasLoadedContent: false обязан вызвать onOpenRoot даже если вкладка уже открыта
        let bottom = BottomPanelCoordinator(autoStartSessions: false)
        var reopenCount = 0
        bottom.openOrToggleDiskAnalyzer(syncURL: dir, currentScanRoot: dir, hasLoadedContent: true) { _ in reopenCount += 1 }
        #expect(reopenCount == 1)
        bottom.hide()
        bottom.openOrToggleDiskAnalyzer(syncURL: dir, currentScanRoot: dir, hasLoadedContent: false) { _ in reopenCount += 1 }
        #expect(reopenCount == 2)
    }

    @Test("isHostActive строго взаимоисключает вкладку нижней панели и отдельное окно")
    @MainActor
    func hostMutualExclusionMatrix() {
        for mode in [DiskAnalyzerDisplayMode.bottomPanel, .separateWindow] {
            for visible in [false, true] {
                for selected in [false, true] {
                    let embeddedActive = DiskAnalyzerViewModel.isHostActive(
                        isEmbedded: true,
                        displayMode: mode,
                        isBottomPanelVisible: visible,
                        isAnalyzerTabSelected: selected
                    )
                    let windowActive = DiskAnalyzerViewModel.isHostActive(
                        isEmbedded: false,
                        displayMode: mode,
                        isBottomPanelVisible: visible,
                        isAnalyzerTabSelected: selected
                    )
                    #expect(!(embeddedActive && windowActive))
                }
            }
        }

        #expect(DiskAnalyzerViewModel.isHostActive(
            isEmbedded: true, displayMode: .bottomPanel, isBottomPanelVisible: true, isAnalyzerTabSelected: true
        ))
        #expect(!DiskAnalyzerViewModel.isHostActive(
            isEmbedded: false, displayMode: .bottomPanel, isBottomPanelVisible: true, isAnalyzerTabSelected: true
        ))
        #expect(!DiskAnalyzerViewModel.isHostActive(
            isEmbedded: true, displayMode: .bottomPanel, isBottomPanelVisible: false, isAnalyzerTabSelected: true
        ))
        #expect(!DiskAnalyzerViewModel.isHostActive(
            isEmbedded: true, displayMode: .bottomPanel, isBottomPanelVisible: true, isAnalyzerTabSelected: false
        ))
        #expect(DiskAnalyzerViewModel.isHostActive(
            isEmbedded: false, displayMode: .separateWindow, isBottomPanelVisible: true, isAnalyzerTabSelected: true
        ))
        #expect(!DiskAnalyzerViewModel.isHostActive(
            isEmbedded: true, displayMode: .separateWindow, isBottomPanelVisible: true, isAnalyzerTabSelected: true
        ))
    }

    @Test("transitionForDisplayModeChange синхронно закрывает старый хост и переносит открытый анализатор")
    @MainActor
    func displayModeTransitionPolicy() {
        #expect(DiskAnalyzerViewModel.transitionForDisplayModeChange(
            to: .bottomPanel, isSeparateWindowPresented: true, isBottomTabOpen: false
        ) == .init(dismissSeparateWindow: true, openSeparateWindow: false, openBottomTab: true, closeBottomTab: false))

        #expect(DiskAnalyzerViewModel.transitionForDisplayModeChange(
            to: .bottomPanel, isSeparateWindowPresented: false, isBottomTabOpen: false
        ) == .init(dismissSeparateWindow: true, openSeparateWindow: false, openBottomTab: false, closeBottomTab: false))

        #expect(DiskAnalyzerViewModel.transitionForDisplayModeChange(
            to: .separateWindow, isSeparateWindowPresented: false, isBottomTabOpen: true
        ) == .init(dismissSeparateWindow: false, openSeparateWindow: true, openBottomTab: false, closeBottomTab: true))

        #expect(DiskAnalyzerViewModel.transitionForDisplayModeChange(
            to: .separateWindow, isSeparateWindowPresented: false, isBottomTabOpen: false
        ) == .init(dismissSeparateWindow: false, openSeparateWindow: false, openBottomTab: false, closeBottomTab: false))
    }

    @Test("splitHalfWidth делит анализатор диска ровно 50/50 на разных ширинах окна")
    @MainActor
    func splitHalfWidthIsAlwaysFiftyFifty() {
        let cases: [(CGFloat, CGFloat)] = [
            (1400, 699),
            (1120, 559),
            (820, 409),
            (300, 160),
            (0, 160)
        ]
        for (width, expected) in cases {
            let half = DiskAnalyzerContentView.splitHalfWidth(totalWidth: width)
            #expect(half == expected)
            if width >= 321 {
                #expect(2 * half + 1 <= width)
            }
        }
    }
}
