import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Navigation Shortcuts Tests")
struct NavigationShortcutsTests {
    @Test("Дефолты навигации, категории, сохранение и миграция старого JSON")
    @MainActor
    func defaultNavigationShortcutsAndPersistence() throws {
        let navActions = ShortcutAction.actions(in: .navigation)
        #expect(navActions == [.scrollToTop, .scrollToBottom, .pageUp, .pageDown])
        #expect(ShortcutAction.actions(in: .tabs) == [.newTab, .closeTab, .duplicateTab])

        let suiteName = "MC-NavShortcuts-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.nav.shortcuts")
        #expect(store.shortcut(for: .scrollToTop) == KeyShortcutSpec(key: "home", command: false))
        #expect(store.shortcut(for: .scrollToBottom) == KeyShortcutSpec(key: "end", command: false))
        #expect(store.shortcut(for: .pageUp) == KeyShortcutSpec(key: "pageup", command: false))
        #expect(store.shortcut(for: .pageDown) == KeyShortcutSpec(key: "pagedown", command: false))
        #expect(store.shortcut(for: .scrollToTop).displayString == "Home")
        #expect(store.shortcut(for: .scrollToBottom).displayString == "End")
        #expect(store.shortcut(for: .pageUp).displayString == "Page Up")
        #expect(store.shortcut(for: .pageDown).displayString == "Page Down")
        #expect(store.shortcutConflicts().isEmpty)

        let customEnd = KeyShortcutSpec(key: "down", command: false, option: true)
        store.setShortcut(customEnd, for: .scrollToBottom)
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.nav.shortcuts")
        #expect(reloaded.shortcut(for: .scrollToBottom) == customEnd)
        #expect(reloaded.navigationShortcuts.scrollToBottom == customEnd)

        reloaded.resetShortcuts()
        #expect(reloaded.shortcut(for: .scrollToBottom) == KeyShortcutSpec(key: "end", command: false))

        let legacyJSON = """
        {
          "showTabCloseButtons": true,
          "shortcuts": {
            "newTab": { "key": "t", "command": true, "shift": false, "option": false, "control": false },
            "closeTab": { "key": "w", "command": true, "shift": false, "option": false, "control": false },
            "duplicateTab": { "key": "d", "command": true, "shift": false, "option": false, "control": false }
          }
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "test.nav.legacy")
        let migrated = AppSettingsStore(defaults: defaults, storageKey: "test.nav.legacy")
        #expect(migrated.shortcut(for: .scrollToTop).key == "home")
        #expect(migrated.shortcut(for: .scrollToBottom).key == "end")
        #expect(migrated.shortcut(for: .pageUp).key == "pageup")
        #expect(migrated.shortcut(for: .pageDown).key == "pagedown")
    }

    @Test("ShortcutCaptureField: правила захвата спецклавиш с модификаторами и без")
    @MainActor
    func shortcutCaptureRules() {
        let navCodes: [(UInt16, String)] = [(115, "home"), (119, "end"), (116, "pageup"), (121, "pagedown")]
        for (code, expected) in navCodes {
            #expect(ShortcutCaptureField.captureSpec(
                keyCode: code, charactersIgnoringModifiers: "", modifierFlags: [.function], allowModifierlessSpecialKeys: false
            ) == nil)
            let captured = ShortcutCaptureField.captureSpec(
                keyCode: code, charactersIgnoringModifiers: "", modifierFlags: [.function], allowModifierlessSpecialKeys: true
            )
            #expect(captured == KeyShortcutSpec(key: expected, command: false))
        }

        #expect(ShortcutCaptureField.captureSpec(
            keyCode: 38, charactersIgnoringModifiers: "j", modifierFlags: [], allowModifierlessSpecialKeys: true
        ) == nil)
        #expect(ShortcutCaptureField.captureSpec(
            keyCode: 126, charactersIgnoringModifiers: "", modifierFlags: [.numericPad, .function], allowModifierlessSpecialKeys: true
        ) == nil)

        #expect(ShortcutCaptureField.captureSpec(
            keyCode: 126, charactersIgnoringModifiers: "", modifierFlags: [.command, .numericPad, .function], allowModifierlessSpecialKeys: true
        ) == KeyShortcutSpec(key: "up", command: true))
        #expect(ShortcutCaptureField.captureSpec(
            keyCode: 125, charactersIgnoringModifiers: "", modifierFlags: [.option, .numericPad, .function], allowModifierlessSpecialKeys: true
        ) == KeyShortcutSpec(key: "down", command: false, option: true))
        #expect(ShortcutCaptureField.captureSpec(
            keyCode: 2, charactersIgnoringModifiers: "d", modifierFlags: [.control], allowModifierlessSpecialKeys: false
        ) == KeyShortcutSpec(key: "d", command: false, control: true))
    }

    @Test("NSWindow: Home, End, PageUp, PageDown, Shift+End и переназначение работают в таблице")
    @MainActor
    func tableNavigationDefaultAndReboundShortcuts() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("MC-NavTable-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        for i in 1...40 {
            let fileName = String(format: "file_%02d.txt", i)
            try Data(fileName.utf8).write(to: tempDir.appendingPathComponent(fileName))
        }

        let suiteName = "MC-NavWin-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettingsStore(defaults: defaults, storageKey: "test.nav.window")
        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: tempDir)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.count >= 41 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(workspace.leftPane.visibleItems.count == 41)

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 360),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(
            rootView: WorkspaceRootView(interfaceScale: .constant(.standard), workspace: workspace, settings: settings)
        )
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        let tables = Self.findTables(in: try #require(window.contentView))
        try #require(tables.count == 2)
        let leftTable = tables.sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }[0]
        window.makeFirstResponder(leftTable)
        leftTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        workspace.leftPane.cursorID = workspace.leftPane.visibleItems[0].id
        try await Task.sleep(for: .milliseconds(50))

        func sendKey(_ keyCode: UInt16, chars: String = "", mods: NSEvent.ModifierFlags = [.numericPad, .function]) async throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: mods,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode
            ))
            leftTable.keyDown(with: event)
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }

        try await sendKey(119) // End
        #expect(leftTable.selectedRow == 40)
        #expect(workspace.leftPane.cursorID == workspace.leftPane.visibleItems[40].id)

        try await sendKey(115) // Home
        #expect(leftTable.selectedRow == 0)
        #expect(workspace.leftPane.cursorID == workspace.leftPane.visibleItems[0].id)

        try await sendKey(121) // Page Down
        let pageDownRow = leftTable.selectedRow
        #expect(pageDownRow > 0 && pageDownRow < 40)
        #expect((leftTable.enclosingScrollView?.contentView.bounds.origin.y ?? 0) > 0)

        try await sendKey(116) // Page Up
        #expect(leftTable.selectedRow == 0)

        try await sendKey(119, mods: [.shift, .numericPad, .function]) // Shift+End
        #expect(leftTable.selectedRow == 40)
        #expect(workspace.leftPane.selectedIDs.count >= 40)

        try await sendKey(115) // Вернуться на 0
        #expect(leftTable.selectedRow == 0)

        // Переназначение на Option+Down / Option+Up
        settings.setShortcut(KeyShortcutSpec(key: "down", command: false, option: true), for: .scrollToBottom)
        settings.setShortcut(KeyShortcutSpec(key: "up", command: false, option: true), for: .scrollToTop)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        try await sendKey(119) // Старый End больше не прыгает в конец
        #expect(leftTable.selectedRow == 0)

        try await sendKey(125, mods: [.option, .numericPad, .function]) // Option+Down
        #expect(leftTable.selectedRow == 40)

        try await sendKey(126, mods: [.option, .numericPad, .function]) // Option+Up
        #expect(leftTable.selectedRow == 0)
    }

    @Test("CommanderCollectionView.navigationTargetIndex: Home, End, PageUp, PageDown в .icons и .brief")
    @MainActor
    func collectionNavigationTargetIndex() {
        let iconsSize = CGSize(width: 100, height: 100)
        let viewport = CGSize(width: 340, height: 240)
        #expect(CommanderCollectionView.navigationTargetIndex(
            from: 10, count: 50, command: .scrollToTop, mode: .icons,
            viewportSize: viewport, itemSize: iconsSize, lineSpacing: 12, interitemSpacing: 12
        ) == 0)
        #expect(CommanderCollectionView.navigationTargetIndex(
            from: 10, count: 50, command: .scrollToBottom, mode: .icons,
            viewportSize: viewport, itemSize: iconsSize, lineSpacing: 12, interitemSpacing: 12
        ) == 49)

        let downIdx = CommanderCollectionView.navigationTargetIndex(
            from: 0, count: 50, command: .pageDown, mode: .icons,
            viewportSize: viewport, itemSize: iconsSize, lineSpacing: 12, interitemSpacing: 12
        )
        #expect(downIdx == 3)
        let upIdx = CommanderCollectionView.navigationTargetIndex(
            from: 6, count: 50, command: .pageUp, mode: .icons,
            viewportSize: viewport, itemSize: iconsSize, lineSpacing: 12, interitemSpacing: 12
        )
        #expect(upIdx == 3)

        let briefDown = CommanderCollectionView.navigationTargetIndex(
            from: 0, count: 60, command: .pageDown, mode: .brief,
            viewportSize: CGSize(width: 420, height: 140), itemSize: CGSize(width: 190, height: 22),
            lineSpacing: 10, interitemSpacing: 2
        )
        #expect(briefDown == 9)
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView { result.append(table) }
        for subview in view.subviews { result.append(contentsOf: findTables(in: subview)) }
        return result
    }
}
