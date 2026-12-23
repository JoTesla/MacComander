import AppKit
import CoreModels
@testable import MacComanderUI
import Testing

@Suite("Full Screen Shortcut Tests")
struct FullScreenShortcutTests {
    @Test("KeyShortcutSpec формирует корректные AppKit keyEquivalent и modifierMask без Function (Globe)")
    func appKitKeyMappingWithoutFunctionFlag() {
        let ctrlCmdF = KeyShortcutSpec(key: "f", command: true, control: true)
        #expect(ctrlCmdF.appKitKeyEquivalent == "f")
        #expect(ctrlCmdF.appKitModifierMask == [.control, .command])
        #expect(!ctrlCmdF.appKitModifierMask.contains(.function))

        let f11 = KeyShortcutSpec(key: "f11", command: false)
        #expect(f11.appKitKeyEquivalent == String(UnicodeScalar(NSF11FunctionKey)!))
        #expect(f11.appKitModifierMask == [])
    }

    @Test("FullScreenMenuShortcutSync обновляет только пункт toggleFullScreen в подменю Вид")
    @MainActor
    func menuSyncUpdatesOnlyFullScreenItem() {
        let mainMenu = NSMenu(title: "Main")
        let viewMenuItem = NSMenuItem(title: "Вид", action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: "Вид")

        let unrelated = NSMenuItem(title: "Показать панель вкладок", action: #selector(NSWindow.toggleTabBar(_:)), keyEquivalent: "t")
        unrelated.keyEquivalentModifierMask = [.command, .shift]

        let fullScreen = NSMenuItem(title: "Перейти в полноэкранный режим", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.function]

        viewMenu.addItem(unrelated)
        viewMenu.addItem(fullScreen)
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        let updatedCtrlCmdF = FullScreenMenuShortcutSync.apply(
            KeyShortcutSpec(key: "f", command: true, control: true),
            to: mainMenu
        )
        #expect(updatedCtrlCmdF == true)
        #expect(fullScreen.keyEquivalent == "f")
        #expect(fullScreen.keyEquivalentModifierMask == [.control, .command])
        #expect(!fullScreen.keyEquivalentModifierMask.contains(.function))
        #expect(unrelated.keyEquivalent == "t")
        #expect(unrelated.keyEquivalentModifierMask == [.command, .shift])

        let updatedF11 = FullScreenMenuShortcutSync.apply(
            KeyShortcutSpec(key: "f11", command: false),
            to: mainMenu
        )
        #expect(updatedF11 == true)
        #expect(fullScreen.keyEquivalent == String(UnicodeScalar(NSF11FunctionKey)!))
        #expect(fullScreen.keyEquivalentModifierMask == [])
    }

    @Test("WorkspaceFunctionKeyMonitor перехватывает Ctrl+Cmd+F и F11, но не обычный Cmd+F")
    func monitorClassifiesFullScreenShortcuts() {
        let ctrlCmdF = KeyShortcutSpec(key: "f", command: true, control: true)
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 3,
                charactersIgnoringModifiers: "f",
                modifierFlags: [.control, .command],
                isTextInputFocused: false,
                toggleFullScreenShortcut: ctrlCmdF
            ) == .toggleFullScreen
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 3,
                charactersIgnoringModifiers: "f",
                modifierFlags: [.control, .command],
                isTextInputFocused: true,
                toggleFullScreenShortcut: ctrlCmdF
            ) == .toggleFullScreen
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 3,
                charactersIgnoringModifiers: "f",
                modifierFlags: [.command],
                isTextInputFocused: false,
                toggleFullScreenShortcut: ctrlCmdF
            ) == nil
        )

        let f11 = KeyShortcutSpec(key: "f11", command: false)
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 103,
                charactersIgnoringModifiers: String(UnicodeScalar(NSF11FunctionKey)!),
                modifierFlags: [],
                isTextInputFocused: false,
                toggleFullScreenShortcut: f11
            ) == .toggleFullScreen
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 103,
                charactersIgnoringModifiers: String(UnicodeScalar(NSF11FunctionKey)!),
                modifierFlags: [],
                isTextInputFocused: true,
                toggleFullScreenShortcut: f11
            ) == .toggleFullScreen
        )
    }

    @Test("ShortcutCaptureField записывает Ctrl+Cmd+F и одиночную F11 для полноэкранного режима")
    @MainActor
    func captureSupportsCtrlCmdFAndSingleF11() {
        let allowSingle = ShortcutAction.toggleFullScreen.allowsModifierlessSpecialKey
        #expect(allowSingle == true)

        let capturedCtrlCmdF = ShortcutCaptureField.captureSpec(
            keyCode: 3,
            charactersIgnoringModifiers: "f",
            modifierFlags: [.control, .command],
            allowModifierlessSpecialKeys: allowSingle
        )
        #expect(capturedCtrlCmdF == KeyShortcutSpec(key: "f", command: true, control: true))

        let capturedF11 = ShortcutCaptureField.captureSpec(
            keyCode: 103,
            charactersIgnoringModifiers: String(UnicodeScalar(NSF11FunctionKey)!),
            modifierFlags: [],
            allowModifierlessSpecialKeys: allowSingle
        )
        #expect(capturedF11 == KeyShortcutSpec(key: "f11", command: false))
    }
}
