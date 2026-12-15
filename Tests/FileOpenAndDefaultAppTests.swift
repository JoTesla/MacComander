import AppKit
import CoreModels
import Foundation
import SwiftUI
import Testing
@testable import MacComanderUI

@Suite("File Open and Default App Tests")
struct FileOpenAndDefaultAppTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-OpenDefaultApp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.resolvingSymlinksInPath()
    }

    @Test("openItem запускает системное открытие по умолчанию для mp4, pdf, txt, png, файлов без расширения и симлинков")
    @MainActor
    func openItemOpensRegularFilesWithDefaultApp() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let names = ["1. Фундамент.mp4", "manual.pdf", "notes.txt", "preview.png", "Makefile"]
        var createdItems: [FileItem] = []
        for name in names {
            let fileURL = root.appendingPathComponent(name)
            try Data("content".utf8).write(to: fileURL)
            createdItems.append(FileItem(name: name, isDirectory: false, size: 7, location: .local(fileURL)))
        }
        let targetVideo = root.appendingPathComponent("1. Фундамент.mp4")
        let symlinkURL = root.appendingPathComponent("alias_video.mp4")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: targetVideo)
        let symlinkItem = FileItem(
            name: "alias_video.mp4",
            isDirectory: false,
            isSymlink: true,
            size: 7,
            location: .local(symlinkURL)
        )

        let pane = FilePaneViewModel(initialURL: root)
        var openedURLs: [URL] = []
        pane.externalURLOpener = { url in
            openedURLs.append(url)
            return true
        }

        for item in createdItems + [symlinkItem] {
            pane.openItem(item)
            #expect(pane.statusMessage.isEmpty)
        }

        let expected = (createdItems + [symlinkItem]).compactMap { item -> URL? in
            if case .local(let url) = item.location { return url }
            return nil
        }
        #expect(openedURLs == expected)
    }

    @Test("openItem различает .app-пакеты, обычные папки, архивы и ошибки запуска")
    @MainActor
    func openItemHandlesPackagesDirectoriesArchivesAndErrors() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let appURL = root.appendingPathComponent("Sample.app")
        let folderURL = root.appendingPathComponent("Docs")
        let zipURL = root.appendingPathComponent("bundle.zip")
        let brokenFileURL = root.appendingPathComponent("unknown.mcbin")
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try Data().write(to: zipURL)
        try Data().write(to: brokenFileURL)

        let pane = FilePaneViewModel(initialURL: root)
        pane.isPackageChecker = { $0.pathExtension.lowercased() == "app" }
        var openedURLs: [URL] = []
        pane.externalURLOpener = { url in
            if url == brokenFileURL { return false }
            openedURLs.append(url)
            return true
        }

        // Пакет .app открывается как приложение, а не как папка.
        let appItem = FileItem(name: "Sample.app", isDirectory: true, location: .local(appURL))
        pane.openItem(appItem)
        #expect(openedURLs == [appURL])
        #expect(pane.currentURL.resolvingSymlinksInPath().path == root.path)

        // Обычная папка открывается внутри панели.
        let folderItem = FileItem(name: "Docs", isDirectory: true, location: .local(folderURL))
        pane.openItem(folderItem)
        #expect(openedURLs == [appURL])
        #expect(pane.currentURL.resolvingSymlinksInPath().path == folderURL.path)

        // Архив открывается через VFS, а не внешним приложением.
        _ = pane.navigate(to: root)
        let zipItem = FileItem(name: "bundle.zip", isDirectory: false, size: 0, location: .local(zipURL))
        pane.openItem(zipItem)
        #expect(openedURLs == [appURL])
        if case .archive(let archiveURL, _) = pane.currentLocation {
            #expect(archiveURL.resolvingSymlinksInPath().path == zipURL.path)
        } else {
            Issue.record("Ожидалось открытие архива как VFS")
        }

        // Отказ externalURLOpener выставляет понятное сообщение в statusMessage.
        let brokenItem = FileItem(name: "unknown.mcbin", isDirectory: false, size: 0, location: .local(brokenFileURL))
        pane.openItem(brokenItem)
        #expect(pane.statusMessage.contains("unknown.mcbin"))
    }

    @Test("Контекстное меню: Открыть, Показать содержимое пакета и синхронизация cursorID для F4")
    @MainActor
    func contextMenuOpenAndPackageContents() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let mp4URL = root.appendingPathComponent("1. Фундамент.mp4")
        let appURL = root.appendingPathComponent("Tool.app")
        try Data().write(to: mp4URL)
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)

        let mp4Item = FileItem(name: "1. Фундамент.mp4", isDirectory: false, size: 128, location: .local(mp4URL))
        let appItem = FileItem(name: "Tool.app", isDirectory: true, location: .local(appURL))
        let pane = FilePaneViewModel(initialURL: root)
        pane.isPackageChecker = { $0.pathExtension.lowercased() == "app" }
        pane.replaceItemsForTesting([mp4Item, appItem])

        var openedURLs: [URL] = []
        pane.externalURLOpener = { url in
            openedURLs.append(url)
            return true
        }

        var editCalled = false
        let callbacks = FilePaneActionCallbacks(
            onOpenLister: {},
            onEditFile: { editCalled = true },
            onOpenQuickLook: {},
            onCopy: {},
            onMove: {},
            onCreateDirectory: {},
            onDelete: { _ in },
            onStartInlineRename: nil
        )

        let mp4Index = try #require(pane.visibleItems.firstIndex(where: { $0.id == mp4Item.id }))
        let mp4Menu = FileContextMenuBuilder.makeMenu(pane: pane, targetRow: mp4Index, callbacks: callbacks)
        let openMP4 = try #require(mp4Menu.items.first(where: { $0.title == "Открыть" }))
        _ = openMP4.target?.perform(openMP4.action, with: openMP4)
        #expect(openedURLs == [mp4URL])

        // Правка (F4) должна переключить cursorID на целевой элемент перед вызовом onEditFile.
        pane.cursorID = appItem.id
        let editItem = try #require(mp4Menu.items.first(where: { $0.title == "Правка (F4)" }))
        _ = editItem.target?.perform(editItem.action, with: editItem)
        #expect(editCalled)
        #expect(pane.cursorID == mp4Item.id)

        let appIndex = try #require(pane.visibleItems.firstIndex(where: { $0.id == appItem.id }))
        let appMenu = FileContextMenuBuilder.makeMenu(pane: pane, targetRow: appIndex, callbacks: callbacks)
        #expect(appMenu.items.contains(where: { $0.title == "Показать содержимое пакета" }))
        let openApp = try #require(appMenu.items.first(where: { $0.title == "Открыть" }))
        _ = openApp.target?.perform(openApp.action, with: openApp)
        #expect(openedURLs == [mp4URL, appURL])
    }

    @Test("NSWindow: Enter в таблице запускает externalURLOpener для выбранного файла")
    @MainActor
    func enterKeyOpensSelectedFileInTable() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let mp4URL = root.appendingPathComponent("1. Фундамент.mp4")
        try Data("video".utf8).write(to: mp4URL)

        let suiteName = "MC-EnterOpen-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettingsStore(defaults: defaults, storageKey: "test.enter.open")
        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        var openedURLs: [URL] = []
        workspace.leftPane.externalURLOpener = { url in
            openedURLs.append(url)
            return true
        }
        _ = workspace.leftPane.navigate(to: root)
        for _ in 0..<40 {
            if workspace.leftPane.visibleItems.contains(where: { $0.name == "1. Фундамент.mp4" }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let targetRow = try #require(workspace.leftPane.visibleItems.firstIndex(where: { $0.name == "1. Фундамент.mp4" }))
        let targetItem = workspace.leftPane.visibleItems[targetRow]

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 480),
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
        leftTable.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
        workspace.leftPane.cursorID = targetItem.id
        try await Task.sleep(for: .milliseconds(50))

        let enterEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        leftTable.keyDown(with: enterEvent)
        try await Task.sleep(for: .milliseconds(50))

        #expect(openedURLs.map { $0.resolvingSymlinksInPath().path } == [mp4URL.path])
    }

    @MainActor
    private static func findTables(in view: NSView) -> [CommanderTableView] {
        var result: [CommanderTableView] = []
        if let table = view as? CommanderTableView { result.append(table) }
        for subview in view.subviews { result.append(contentsOf: findTables(in: subview)) }
        return result
    }
}
