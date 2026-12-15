import AppKit
import CoreFileSystem
import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Drive Picker & Shortcut Tests")
struct DrivePickerShortcutTests {
    @Test("ShortcutAction и AppSettingsStore: дефолты дисков, категория, сохранение и миграция")
    @MainActor
    func driveShortcutsDefaultsPersistenceAndMigration() throws {
        #expect(ShortcutAction.selectLeftDrive.category == .drives)
        #expect(ShortcutAction.selectRightDrive.category == .drives)
        #expect(ShortcutAction.selectLeftDrive.defaultShortcut == KeyShortcutSpec(key: "f1", command: false, control: true))
        #expect(ShortcutAction.selectRightDrive.defaultShortcut == KeyShortcutSpec(key: "f2", command: false, control: true))
        #expect(!ShortcutAction.selectLeftDrive.allowsModifierlessSpecialKey)

        let suite = "DriveShortcutStore-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacyPayload = Data("{\"shortcuts\":{}}".utf8)
        defaults.set(legacyPayload, forKey: AppSettingsStore.defaultStorageKey)

        let store = AppSettingsStore(defaults: defaults)
        #expect(store.selectLeftDriveShortcut == KeyShortcutSpec(key: "f1", command: false, control: true))
        #expect(store.selectRightDriveShortcut == KeyShortcutSpec(key: "f2", command: false, control: true))

        let cmdF1 = KeyShortcutSpec(key: "f1", command: true)
        let cmdF2 = KeyShortcutSpec(key: "f2", command: true)
        store.setShortcut(cmdF1, for: .selectLeftDrive)
        store.setShortcut(cmdF2, for: .selectRightDrive)

        let reloaded = AppSettingsStore(defaults: defaults)
        #expect(reloaded.selectLeftDriveShortcut == cmdF1)
        #expect(reloaded.selectRightDriveShortcut == cmdF2)
    }

    @Test("ShortcutCaptureField: захват Ctrl+F1/F2 и Cmd+F1/F2, отклонение одиночных F1/F2")
    @MainActor
    func shortcutCaptureFieldHandlesFunctionKeys() {
        #expect(ShortcutCaptureField.captureSpec(keyCode: 122, charactersIgnoringModifiers: nil, modifierFlags: [.control], allowModifierlessSpecialKeys: false) == KeyShortcutSpec(key: "f1", command: false, control: true))
        #expect(ShortcutCaptureField.captureSpec(keyCode: 120, charactersIgnoringModifiers: nil, modifierFlags: [.control], allowModifierlessSpecialKeys: false) == KeyShortcutSpec(key: "f2", command: false, control: true))
        #expect(ShortcutCaptureField.captureSpec(keyCode: 122, charactersIgnoringModifiers: nil, modifierFlags: [.command], allowModifierlessSpecialKeys: false) == KeyShortcutSpec(key: "f1", command: true))
        #expect(ShortcutCaptureField.captureSpec(keyCode: 120, charactersIgnoringModifiers: nil, modifierFlags: [.command], allowModifierlessSpecialKeys: false) == KeyShortcutSpec(key: "f2", command: true))
        #expect(ShortcutCaptureField.captureSpec(keyCode: 122, charactersIgnoringModifiers: nil, modifierFlags: [], allowModifierlessSpecialKeys: false) == nil)
        #expect(ShortcutCaptureField.captureSpec(keyCode: 120, charactersIgnoringModifiers: nil, modifierFlags: [.shift], allowModifierlessSpecialKeys: false) == nil)
    }

    @Test("WorkspaceFunctionKeyMonitor.classify: Ctrl+F1/F2, Shift+F2 без конфликта, переназначение и фокус текста")
    func functionKeyMonitorClassifyForDrives() {
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 122, charactersIgnoringModifiers: nil, modifierFlags: [.control], isTextInputFocused: false) == .selectLeftDrive)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 120, charactersIgnoringModifiers: nil, modifierFlags: [.control], isTextInputFocused: false) == .selectRightDrive)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 120, charactersIgnoringModifiers: nil, modifierFlags: [.shift], isTextInputFocused: false) == .compareDirectories)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 122, charactersIgnoringModifiers: nil, modifierFlags: [.control], isTextInputFocused: true) == nil)

        let customLeft = KeyShortcutSpec(key: "f1", command: true)
        let customRight = KeyShortcutSpec(key: "f2", command: true)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 122, charactersIgnoringModifiers: nil, modifierFlags: [.command], isTextInputFocused: false, leftDriveShortcut: customLeft, rightDriveShortcut: customRight) == .selectLeftDrive)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 120, charactersIgnoringModifiers: nil, modifierFlags: [.command], isTextInputFocused: false, leftDriveShortcut: customLeft, rightDriveShortcut: customRight) == .selectRightDrive)
        #expect(WorkspaceFunctionKeyMonitor.classify(keyCode: 122, charactersIgnoringModifiers: nil, modifierFlags: [.control], isTextInputFocused: false, leftDriveShortcut: customLeft, rightDriveShortcut: customRight) == nil)
    }

    @Test("PanelDrivePickerPresenter и WorkspaceViewModel.openDrive: сопоставление тома, NSMenu и переход")
    @MainActor
    func drivePickerMenuMatchingAndNavigation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MCDriveMenu-\(UUID().uuidString)")
        let homeURL = root.appendingPathComponent("Users/jake")
        let projectsURL = homeURL.appendingPathComponent("Projects")
        let externalURL = root.appendingPathComponent("Volumes/USBDrive")
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let rootVol = VolumeEntry(url: URL(fileURLWithPath: "/"), name: "Macintosh HD", kind: .root, availableBytes: 50_000_000_000, totalBytes: 500_000_000_000)
        let homeVol = VolumeEntry(url: homeURL, name: "Домой", kind: .home, availableBytes: 50_000_000_000, totalBytes: 500_000_000_000)
        let usbVol = VolumeEntry(url: externalURL, name: "USBDrive", kind: .external, availableBytes: 8_000_000_000, totalBytes: 16_000_000_000, isEjectable: true)
        let volumes = [homeVol, rootVol, usbVol]

        #expect(PanelDrivePickerPresenter.matchingVolumeID(for: projectsURL, in: volumes) == homeVol.id)
        #expect(PanelDrivePickerPresenter.matchingVolumeID(for: externalURL.appendingPathComponent("Sub"), in: volumes) == usbVol.id)
        #expect(PanelDrivePickerPresenter.matchingVolumeID(for: URL(fileURLWithPath: "/Applications"), in: volumes) == rootVol.id)

        var selectedURL: URL?
        var unmounted: VolumeEntry?
        var connectOpened = false
        let built = PanelDrivePickerPresenter.buildMenu(
            for: .right,
            volumes: volumes,
            currentURL: projectsURL,
            onSelect: { selectedURL = $0 },
            onUnmount: { unmounted = $0 },
            onConnectRemote: { connectOpened = true }
        )

        #expect(built.activeItem?.state == .on)
        #expect(built.activeItem?.title.hasPrefix("Домой") == true)
        #expect(built.menu.items.contains(where: { $0.title.contains("USBDrive") && $0.title.contains("/") }))
        #expect(built.menu.items.contains(where: { $0.title == "Подключить сетевой диск…" }))

        let unmountSubmenuItem = try #require(built.menu.items.first(where: { $0.title == "Отключить том" }))
        let unmountActionItem = try #require(unmountSubmenuItem.submenu?.items.first)
        #expect(unmountActionItem.title == "Отключить «USBDrive»")
        if let target = unmountActionItem.target, let action = unmountActionItem.action {
            _ = target.perform(action)
        }
        #expect(unmounted?.id == usbVol.id)

        if let usbItem = built.menu.items.first(where: { $0.title.hasPrefix("USBDrive") }),
           let target = usbItem.target, let action = usbItem.action {
            _ = target.perform(action)
        }
        #expect(selectedURL == externalURL)

        if let netItem = built.menu.items.first(where: { $0.title == "Подключить сетевой диск…" }),
           let target = netItem.target, let action = netItem.action {
            _ = target.perform(action)
        }
        #expect(connectOpened)

        let workspace = WorkspaceViewModel(loadInitialData: false, restoreTabsOnLaunch: false)
        let initialFocus = workspace.panelFocusToken
        workspace.openDrive(externalURL, in: .right)
        #expect(workspace.activePanel == .right)
        #expect(workspace.rightPane.currentURL.standardizedFileURL == externalURL.standardizedFileURL)
        #expect(workspace.panelFocusToken == initialFocus + 1)

        workspace.openDrive(projectsURL, in: .left)
        #expect(workspace.activePanel == .left)
        #expect(workspace.leftPane.currentURL.standardizedFileURL == projectsURL.standardizedFileURL)
        #expect(workspace.panelFocusToken == initialFocus + 2)
    }
}
