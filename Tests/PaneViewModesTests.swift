import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Pane View Modes & Per-Tab Persistence Tests")
struct PaneViewModesTests {
    @Test("Две вкладки одной папки хранят независимые виды и переключаются без потерь")
    @MainActor
    func sameDirectoryDifferentViewModesPerTab() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MC-MODES-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pane = FilePaneViewModel(initialURL: dir)
        pane.setActiveTabViewMode(.icons)
        pane.addTab(url: dir, viewMode: .brief)

        #expect(pane.tabs.count == 2)
        #expect(pane.tabs[0].currentURL == pane.tabs[1].currentURL)
        #expect(pane.tabs[0].viewMode == .icons)
        #expect(pane.tabs[1].viewMode == .brief)
        #expect(pane.activeViewMode == .brief)

        pane.selectTab(at: 0)
        #expect(pane.activeViewMode == .icons)

        pane.duplicateTab(at: 0)
        #expect(pane.activeViewMode == .icons)
        #expect(pane.tabs.count == 3)
    }

    @Test("WorkspaceViewModel восстанавливает вид каждой вкладки между перезапусками и мигрирует старый JSON")
    @MainActor
    func persistenceAcrossRestartAndLegacyMigration() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MC-SESSION-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let defaultsSuite = "mc.viewmodes.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsSuite))
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }

        let vm = WorkspaceViewModel(defaults: defaults, sessionKey: "sess", loadInitialData: false, restoreTabsOnLaunch: false)
        _ = vm.leftPane.navigate(to: tmp)
        vm.leftPane.setActiveTabViewMode(.icons)
        vm.leftPane.addTab(url: tmp, viewMode: .brief)
        vm.rightPane.setActiveTabViewMode(.brief)
        vm.persistSession()

        let restored = WorkspaceViewModel(defaults: defaults, sessionKey: "sess", loadInitialData: false, restoreTabsOnLaunch: true)
        #expect(restored.leftPane.tabs.count == 2)
        #expect(restored.leftPane.tabs[0].viewMode == .icons)
        #expect(restored.leftPane.tabs[1].viewMode == .brief)
        #expect(restored.rightPane.tabs[0].viewMode == .brief)

        let legacyTabJSON = """
        {"id":"11111111-1111-1111-1111-111111111111","title":"tmp","currentURL":"file:///tmp","history":["file:///tmp"],"historyIndex":0,"sortDescriptor":{"column":"name","direction":"ascending","foldersFirst":true,"caseSensitive":false}}
        """
        let decodedLegacy = try JSONDecoder().decode(PaneTabState.self, from: Data(legacyTabJSON.utf8))
        #expect(decodedLegacy.viewMode == .table)
    }

    @Test("AppSettingsStore: размеры видов Папки/Список, кламп и миграция старого JSON")
    @MainActor
    func settingsViewModeSizesAndMigration() throws {
        let suite = "mc.settings.views.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacyJSON = """
        {"showTabCloseButtons":true,"closeTabOnMiddleClick":true,"restoreTabsOnLaunch":true,"showToolbarButtonLabels":true,"fastTooltipDelayMs":250,"shortcuts":{},"activeThemeID":"legacy-adaptive","customThemes":[]}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "k")

        let store = AppSettingsStore(defaults: defaults, storageKey: "k")
        #expect(store.defaultPaneViewMode == .table)
        #expect(store.iconsViewSize == 72)
        #expect(store.briefColumnWidth == 190)

        store.defaultPaneViewMode = .icons
        store.iconsViewSize = 240
        store.briefColumnWidth = 80
        #expect(store.iconsViewSize == 128)
        #expect(store.briefColumnWidth == 140)

        store.iconsViewSize = 96
        store.briefColumnWidth = 220
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "k")
        #expect(reloaded.defaultPaneViewMode == .icons)
        #expect(reloaded.iconsViewSize == 96)
        #expect(reloaded.briefColumnWidth == 220)
    }

    @Test("CommanderCollectionView.nextIndex: 2D-навигация стрелками для .brief и .icons")
    @MainActor
    func gridAndBriefArrowNavigation() {
        // .brief: высота позволяет 3 строки (3 * 24 = 72 <= 90 -> 3 элемента в колонке)
        let briefViewport = CGSize(width: 400, height: 100)
        let briefItem = CGSize(width: 180, height: 24)
        #expect(CommanderCollectionView.nextIndex(
            from: 0, count: 8, keyCode: 125, mode: .brief,
            viewportSize: briefViewport, itemSize: briefItem, lineSpacing: 8, interitemSpacing: 2
        ) == 1)
        #expect(CommanderCollectionView.nextIndex(
            from: 1, count: 8, keyCode: 124, mode: .brief,
            viewportSize: briefViewport, itemSize: briefItem, lineSpacing: 8, interitemSpacing: 2
        ) == 4)
        #expect(CommanderCollectionView.nextIndex(
            from: 4, count: 8, keyCode: 123, mode: .brief,
            viewportSize: briefViewport, itemSize: briefItem, lineSpacing: 8, interitemSpacing: 2
        ) == 1)

        // .icons: ширина позволяет 3 колонки (3 * 108 + 2 * 8 = 340 <= 360)
        let iconsViewport = CGSize(width: 376, height: 400)
        let iconsItem = CGSize(width: 108, height: 116)
        #expect(CommanderCollectionView.nextIndex(
            from: 0, count: 8, keyCode: 124, mode: .icons,
            viewportSize: iconsViewport, itemSize: iconsItem, lineSpacing: 10, interitemSpacing: 8
        ) == 1)
        #expect(CommanderCollectionView.nextIndex(
            from: 1, count: 8, keyCode: 125, mode: .icons,
            viewportSize: iconsViewport, itemSize: iconsItem, lineSpacing: 10, interitemSpacing: 8
        ) == 4)
        #expect(CommanderCollectionView.nextIndex(
            from: 4, count: 8, keyCode: 126, mode: .icons,
            viewportSize: iconsViewport, itemSize: iconsItem, lineSpacing: 10, interitemSpacing: 8
        ) == 1)
    }

    @Test("NSWindow: Tab, стрелки, capsLock и mouseDown корректно переносят firstResponder в .icons/.brief")
    @MainActor
    func collectionFocusTransferWithTabAndMouseClick() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MC-CVFOCUS-\(UUID().uuidString)")
        let leftDir = root.appendingPathComponent("left")
        let rightDir = root.appendingPathComponent("right")
        try fm.createDirectory(at: leftDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: rightDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for n in ["alpha", "beta", "gamma"] { try fm.createDirectory(at: leftDir.appendingPathComponent(n), withIntermediateDirectories: true) }
        for n in ["one", "two", "three"] { try fm.createDirectory(at: rightDir.appendingPathComponent(n), withIntermediateDirectories: true) }

        let suite = "mc.cvfocus.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false, restoreTabsOnLaunch: false)
        _ = workspace.leftPane.navigate(to: leftDir)
        _ = workspace.rightPane.navigate(to: rightDir)
        workspace.leftPane.setActiveTabViewMode(.icons)
        workspace.rightPane.setActiveTabViewMode(.brief)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.contains(where: { $0.name == "beta" }),
               workspace.rightPane.visibleItems.contains(where: { $0.name == "one" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 600),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: WorkspaceRootView(interfaceScale: .constant(.standard), workspace: workspace))
        window.orderBack(nil)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        let views = findCollectionViews(in: try #require(window.contentView))
            .sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }
        try #require(views.count == 2)
        let leftCV = views[0], rightCV = views[1]

        let tabEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))
        leftCV.keyDown(with: tabEvent)
        for _ in 0..<30 {
            if workspace.activePanel == .right && window.firstResponder === rightCV { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(workspace.activePanel == .right && window.firstResponder === rightCV)

        let beforeDown = workspace.rightPane.cursorID
        let downEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            charactersIgnoringModifiers: String(UnicodeScalar(NSDownArrowFunctionKey)!), isARepeat: false, keyCode: 125
        ))
        window.firstResponder?.keyDown(with: downEvent)
        for _ in 0..<30 {
            if workspace.rightPane.cursorID != beforeDown { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(workspace.rightPane.cursorID != beforeDown)

        let capsTab = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.capsLock], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))
        window.firstResponder?.keyDown(with: capsTab)
        for _ in 0..<30 {
            if workspace.activePanel == .left && window.firstResponder === leftCV { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(workspace.activePanel == .left && window.firstResponder === leftCV)

        // Сброс фокуса (как при работе в фильтре/крошках), затем клик по карточке той же панели
        window.makeFirstResponder(nil)
        let mouseEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let leftCell = try #require(leftCV.item(at: IndexPath(item: 0, section: 0)))
        leftCell.mouseDown(with: mouseEvent)
        try await Task.sleep(for: .milliseconds(60))
        #expect(window.firstResponder === leftCV)

        // Клик по карточке неактивной правой панели переносит и activePanel, и firstResponder
        let rightCell = try #require(rightCV.item(at: IndexPath(item: 1, section: 0)))
        rightCell.mouseDown(with: mouseEvent)
        try await Task.sleep(for: .milliseconds(60))
        #expect(workspace.activePanel == .right && window.firstResponder === rightCV)
    }

    @MainActor
    private func findCollectionViews(in view: NSView) -> [CommanderCollectionView] {
        var result: [CommanderCollectionView] = []
        if let cv = view as? CommanderCollectionView { result.append(cv) }
        for sub in view.subviews { result.append(contentsOf: findCollectionViews(in: sub)) }
        return result
    }
}
