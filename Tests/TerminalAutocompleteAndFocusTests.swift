import AppKit
import CoreModels
import Foundation
@testable import MacComanderUI
import SwiftUI
import Testing

@Suite("Terminal Autocomplete & Focus Tests")
struct TerminalAutocompleteAndFocusTests {
    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderTerminalTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("Docker.txt"))
        try Data("y".utf8).write(to: dir.appendingPathComponent("My File.txt"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("subdir"), withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func makeKeyEvent(
        window: NSWindow,
        keyCode: UInt16,
        chars: String,
        unmodified: String,
        flags: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: unmodified,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    @Test("NSWindow: Tab и Shift+Tab в TerminalInputTextField не уводят firstResponder в соседнюю панель")
    @MainActor
    func tabStaysInsideTerminalInputField() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
        let terminalField = TerminalInputTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        let neighborPanel = NSTextField(frame: NSRect(x: 220, y: 10, width: 160, height: 24))
        terminalField.nextKeyView = neighborPanel
        neighborPanel.nextKeyView = terminalField
        container.addSubview(terminalField)
        container.addSubview(neighborPanel)
        window.contentView = container

        var tabCalls: [Bool] = []
        let coordinator = TerminalCommandField(
            text: .constant("cd Do"),
            requestedCursorUTF16Offset: .constant(nil),
            placeholder: "",
            fontSize: 12,
            textColor: .labelColor,
            placeholderColor: .secondaryLabelColor,
            focusToken: 0,
            onTextChanged: { _, _ in },
            onSubmit: {},
            onTab: { reverse, _ in tabCalls.append(reverse) },
            onHistoryUp: {},
            onHistoryDown: {},
            onEscape: {},
            onCtrlC: {},
            onCtrlL: {},
            onCtrlD: {},
            onCtrlU: {}
        ).makeCoordinator()
        terminalField.delegate = coordinator
        terminalField.onTab = { reverse, _ in tabCalls.append(reverse) }

        #expect(window.makeFirstResponder(terminalField))
        #expect(terminalField.isCurrentlyEditing)

        let tabEvent = try makeKeyEvent(window: window, keyCode: 48, chars: "\t", unmodified: "\t")
        let shiftTabEvent = try makeKeyEvent(window: window, keyCode: 48, chars: "\u{19}", unmodified: "\t", flags: [.shift])

        #expect(terminalField.handleInterceptedKeyDown(tabEvent) == nil)
        #expect(terminalField.handleInterceptedKeyDown(shiftTabEvent) == nil)
        #expect(tabCalls == [false, true])
        #expect(terminalField.isCurrentlyEditing)
        #expect(window.firstResponder !== neighborPanel)

        if let editor = terminalField.currentEditor() as? NSTextView {
            #expect(coordinator.control(terminalField, textView: editor, doCommandBy: #selector(NSResponder.insertTab(_:))))
            #expect(coordinator.control(terminalField, textView: editor, doCommandBy: #selector(NSResponder.insertBacktab(_:))))
            #expect(tabCalls == [false, true, false, true])
            #expect(terminalField.isCurrentlyEditing)
        }
    }

    @Test("NSWindow: когда фокус на файловой панели, TerminalInputTextField не перехватывает Tab и Ctrl-клавиши")
    @MainActor
    func ignoresEventsWhenFocusIsOnPanel() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
        let terminalField = TerminalInputTextField(frame: NSRect(x: 10, y: 10, width: 180, height: 24))
        let panelView = NSTableView(frame: NSRect(x: 200, y: 10, width: 180, height: 80))
        container.addSubview(terminalField)
        container.addSubview(panelView)
        window.contentView = container

        var triggered = false
        terminalField.onTab = { _, _ in triggered = true }
        terminalField.onCtrlC = { triggered = true }

        #expect(window.makeFirstResponder(panelView))
        #expect(!terminalField.isCurrentlyEditing)

        let tabEvent = try makeKeyEvent(window: window, keyCode: 48, chars: "\t", unmodified: "\t")
        let ctrlCEvent = try makeKeyEvent(window: window, keyCode: 8, chars: "\u{03}", unmodified: "c", flags: [.control])
        #expect(terminalField.handleInterceptedKeyDown(tabEvent) === tabEvent)
        #expect(terminalField.handleInterceptedKeyDown(ctrlCEvent) === ctrlCEvent)
        #expect(!triggered)
    }

    @Test("NSWindow: Ctrl+C, Ctrl+L, Ctrl+D и Ctrl+U перехватываются только внутри терминала")
    @MainActor
    func interceptsControlShortcutsWhileEditing() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let field = TerminalInputTextField(frame: NSRect(x: 10, y: 10, width: 280, height: 24))
        window.contentView = field
        #expect(window.makeFirstResponder(field))

        var fired: [String] = []
        field.onCtrlC = { fired.append("c") }
        field.onCtrlL = { fired.append("l") }
        field.onCtrlD = { fired.append("d") }
        field.onCtrlU = { fired.append("u") }

        for (keyCode, char, code) in [(8 as UInt16, "c", "\u{03}"), (37, "l", "\u{0c}"), (2, "d", "\u{04}"), (32, "u", "\u{15}")] {
            let ev = try makeKeyEvent(window: window, keyCode: keyCode, chars: code, unmodified: char, flags: [.control])
            #expect(field.handleInterceptedKeyDown(ev) == nil)
        }
        #expect(fired == ["c", "l", "d", "u"])
    }

    @Test("TerminalCompletionEngine: пути, cd только папки, экранирование пробелов, кавычки, команды и подкоманды")
    func completionEngineCoversPathsCommandsSubcommandsAndHistory() throws {
        let dir = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cdRes = TerminalCompletionEngine.complete(input: "cd D", currentDirectory: dir, pathCommands: [], history: [])
        #expect(cdRes.items.map(\.displayText) == ["Documents/", "Downloads/"])
        #expect(cdRes.commonPrefix == "Do")

        let cdSingle = TerminalCompletionEngine.complete(input: "cd Doc", currentDirectory: dir, pathCommands: [], history: [])
        #expect(cdSingle.items.map(\.insertionText) == ["Documents/"])

        let fileSpace = TerminalCompletionEngine.complete(input: "cat My", currentDirectory: dir, pathCommands: [], history: [])
        #expect(fileSpace.items.first?.insertionText == "My\\ File.txt ")

        let quoted = TerminalCompletionEngine.complete(input: "cat \"My ", currentDirectory: dir, pathCommands: [], history: [])
        #expect(quoted.items.first?.insertionText == "\"My File.txt\" ")

        let cmdRes = TerminalCompletionEngine.complete(input: "swi", currentDirectory: dir, pathCommands: ["swiftlint"], history: [])
        #expect(cmdRes.items.contains(where: { $0.displayText == "swift" }))
        #expect(cmdRes.items.contains(where: { $0.displayText == "swiftlint" }))

        let subRes = TerminalCompletionEngine.complete(input: "git st", currentDirectory: dir, pathCommands: [], history: [])
        #expect(subRes.items.contains(where: { $0.kind == .subcommand && $0.displayText == "status" }))
        #expect(subRes.items.contains(where: { $0.kind == .subcommand && $0.displayText == "stash" }))

        let chained = TerminalCompletionEngine.complete(
            input: "pwd && cd Doc",
            currentDirectory: dir,
            pathCommands: [],
            history: ["pwd && cd Documents/"]
        )
        #expect(chained.items.contains(where: { $0.displayText == "Documents/" }))
        #expect(chained.items.contains(where: { $0.kind == .history }))

        let nextDir = TerminalCompletionEngine.resolveDirectoryAfterCD(command: "cd subdir", currentDirectory: dir)
        #expect(nextDir == dir.appendingPathComponent("subdir").standardizedFileURL)
        #expect(TerminalCompletionEngine.resolveDirectoryAfterCD(command: "cd ..", currentDirectory: dir.appendingPathComponent("subdir")) == dir.standardizedFileURL)
        #expect(TerminalCompletionEngine.resolveDirectoryAfterCD(command: "cd ~", currentDirectory: dir) == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL)
    }

    @Test("PTYTerminalSession: Tab-подстановка, циклический перебор множественных вариантов и история команд")
    @MainActor
    func sessionTabCycleAndHistoryNavigation() throws {
        let dir = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let session = PTYTerminalSession()
        session.configureForTesting(directory: dir, pathCommands: ["swift"], history: ["git status", "ls -la"])

        // 1. Одиночное совпадение
        session.commandInput = "cd Doc"
        session.handleTabCompletionSync()
        #expect(session.commandInput == "cd Documents/")
        #expect(session.completions.isEmpty)
        #expect(session.requestedCursorUTF16Offset == "cd Documents/".utf16.count)

        // 2. Множественный выбор: общий префикс -> циклический Tab и Shift+Tab
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Alpha1"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Alpha2"), withIntermediateDirectories: true)
        session.commandInput = "cd Al"
        session.handleTabCompletionSync()
        #expect(session.commandInput == "cd Alpha")
        #expect(session.completions.count == 2)
        #expect(session.selectedCompletionIndex == nil)

        session.handleTabCompletionSync()
        #expect(session.selectedCompletionIndex == 0)
        #expect(session.commandInput == "cd Alpha1/")

        session.handleTabCompletionSync()
        #expect(session.selectedCompletionIndex == 1)
        #expect(session.commandInput == "cd Alpha2/")

        session.handleTabCompletionSync(reverse: true)
        #expect(session.selectedCompletionIndex == 0)
        #expect(session.commandInput == "cd Alpha1/")

        session.dismissCompletions()
        #expect(session.completions.isEmpty)

        // 3. История команд с сохранением черновика
        session.commandInput = "echo draft"
        session.navigateHistoryUp()
        #expect(session.commandInput == "ls -la")
        session.navigateHistoryUp()
        #expect(session.commandInput == "git status")
        session.navigateHistoryDown()
        #expect(session.commandInput == "ls -la")
        session.navigateHistoryDown()
        #expect(session.commandInput == "echo draft")
    }

    @Test("WorkspaceViewModel.toggleTerminal возвращает panelFocusToken при закрытии терминала")
    @MainActor
    func toggleTerminalRestoresPanelFocusOnClose() {
        let workspace = WorkspaceViewModel(loadInitialData: false, restoreTabsOnLaunch: false)
        let initialToken = workspace.panelFocusToken

        workspace.toggleTerminal()
        #expect(workspace.showTerminal)
        #expect(workspace.panelFocusToken == initialToken)

        workspace.toggleTerminal()
        #expect(!workspace.showTerminal)
        #expect(workspace.panelFocusToken == initialToken + 1)
    }
}
