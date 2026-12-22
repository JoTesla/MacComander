import AppKit
import CoreModels
import Foundation
import SwiftUI

/// Описание пользовательского клавиатурного сочетания.
public struct KeyShortcutSpec: Codable, Sendable, Equatable, Hashable {
    public var key: String
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool

    public init(key: String, command: Bool = true, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.key = key.lowercased()
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    public static func canonicalKey(forKeyCode keyCode: UInt16, charactersIgnoringModifiers: String?) -> String? {
        switch keyCode {
        case 115: return "home"
        case 119: return "end"
        case 116: return "pageup"
        case 121: return "pagedown"
        case 126: return "up"
        case 125: return "down"
        case 123: return "left"
        case 124: return "right"
        case 122: return "f1"
        case 120: return "f2"
        case 99: return "f3"
        case 118: return "f4"
        case 96: return "f5"
        case 97: return "f6"
        case 98: return "f7"
        case 100: return "f8"
        case 101: return "f9"
        case 109: return "f10"
        case 103: return "f11"
        case 111: return "f12"
        default:
            guard let chars = charactersIgnoringModifiers,
                  chars.count == 1,
                  let scalar = chars.unicodeScalars.first,
                  scalar.value >= 0x21 && scalar.value < 0xF700 else { return nil }
            return chars.lowercased()
        }
    }

    public static func isModifierlessSpecialKey(_ key: String) -> Bool {
        let lower = key.lowercased()
        if ["home", "end", "pageup", "pagedown"].contains(lower) { return true }
        return lower.hasPrefix("f") && Int(lower.dropFirst()).map { (1...12).contains($0) } == true
    }

    public var displayString: String {
        var result = ""
        if control { result += "⌃" }
        if option { result += "⌥" }
        if shift { result += "⇧" }
        if command { result += "⌘" }
        result += formattedKeyName
        return result
    }

    private var formattedKeyName: String {
        switch key.lowercased() {
        case "home": return "Home"
        case "end": return "End"
        case "pageup": return "Page Up"
        case "pagedown": return "Page Down"
        case "up": return "↑"
        case "down": return "↓"
        case "left": return "←"
        case "right": return "→"
        case let k where k.hasPrefix("f") && Int(k.dropFirst()) != nil: return k.uppercased()
        default: return key.uppercased()
        }
    }

    public var swiftUIKeyEquivalent: KeyEquivalent {
        switch key.lowercased() {
        case "home": return .home
        case "end": return .end
        case "pageup": return .pageUp
        case "pagedown": return .pageDown
        case "up": return .upArrow
        case "down": return .downArrow
        case "left": return .leftArrow
        case "right": return .rightArrow
        default:
            let char = key.first ?? "t"
            return KeyEquivalent(char)
        }
    }

    public var swiftUIModifiers: EventModifiers {
        var mods: EventModifiers = []
        if command { mods.insert(.command) }
        if shift { mods.insert(.shift) }
        if option { mods.insert(.option) }
        if control { mods.insert(.control) }
        return mods
    }

    public func matches(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        allowingExtraShift: Bool = false
    ) -> Bool {
        guard let pressedKey = Self.canonicalKey(forKeyCode: keyCode, charactersIgnoringModifiers: charactersIgnoringModifiers),
              pressedKey == key.lowercased() else { return false }
        let mods = modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods.contains(.command) == command,
              mods.contains(.option) == option,
              mods.contains(.control) == control else { return false }
        return allowingExtraShift ? (!shift && mods.contains(.shift)) : (mods.contains(.shift) == shift)
    }
}

/// Категории горячих клавиш в настройках.
public enum ShortcutCategory: String, CaseIterable, Sendable, Identifiable {
    case tabs
    case navigation
    case drives

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tabs: return L10n.t("shortcuts.cat.tabs", "Команды вкладок")
        case .navigation: return L10n.t("shortcuts.cat.navigation", "Навигация по списку")
        case .drives: return L10n.t("shortcuts.cat.drives", "Выбор дисков")
        }
    }
}

/// Действия с настраиваемыми горячими клавишами.
public enum ShortcutAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case newTab
    case closeTab
    case duplicateTab
    case scrollToTop
    case scrollToBottom
    case pageUp
    case pageDown
    case selectLeftDrive
    case selectRightDrive

    public var id: String { rawValue }

    public var category: ShortcutCategory {
        switch self {
        case .newTab, .closeTab, .duplicateTab: return .tabs
        case .scrollToTop, .scrollToBottom, .pageUp, .pageDown: return .navigation
        case .selectLeftDrive, .selectRightDrive: return .drives
        }
    }

    public var allowsModifierlessSpecialKey: Bool { category == .navigation }

    public static func actions(in category: ShortcutCategory) -> [ShortcutAction] {
        allCases.filter { $0.category == category }
    }

    public var title: String {
        switch self {
        case .newTab: return L10n.t("pane.tab.new", "Новая вкладка")
        case .closeTab: return L10n.t("pane.tab.close", "Закрыть вкладку")
        case .duplicateTab: return L10n.t("pane.tab.duplicate", "Дублировать вкладку")
        case .scrollToTop: return L10n.t("shortcuts.act.top", "В начало списка")
        case .scrollToBottom: return L10n.t("shortcuts.act.bottom", "В конец списка")
        case .pageUp: return L10n.t("shortcuts.act.page_up", "Страница вверх")
        case .pageDown: return L10n.t("shortcuts.act.page_down", "Страница вниз")
        case .selectLeftDrive: return L10n.t("shortcuts.act.left_drive", "Выбор диска для левой панели")
        case .selectRightDrive: return L10n.t("shortcuts.act.right_drive", "Выбор диска для правой панели")
        }
    }

    public var defaultShortcut: KeyShortcutSpec {
        switch self {
        case .newTab: return KeyShortcutSpec(key: "t", command: true)
        case .closeTab: return KeyShortcutSpec(key: "w", command: true)
        case .duplicateTab: return KeyShortcutSpec(key: "d", command: true)
        case .scrollToTop: return KeyShortcutSpec(key: "home", command: false)
        case .scrollToBottom: return KeyShortcutSpec(key: "end", command: false)
        case .pageUp: return KeyShortcutSpec(key: "pageup", command: false)
        case .pageDown: return KeyShortcutSpec(key: "pagedown", command: false)
        case .selectLeftDrive: return KeyShortcutSpec(key: "f1", command: false, control: true)
        case .selectRightDrive: return KeyShortcutSpec(key: "f2", command: false, control: true)
        }
    }
}

/// Навигационные команды курсора в списке файлов.
public enum NavigationCommand: Equatable, Sendable {
    case scrollToTop
    case scrollToBottom
    case pageUp
    case pageDown
}

/// Снимок актуальных клавиш навигации для таблицы и коллекции.
public struct NavigationShortcuts: Equatable, Sendable {
    public let scrollToTop: KeyShortcutSpec
    public let scrollToBottom: KeyShortcutSpec
    public let pageUp: KeyShortcutSpec
    public let pageDown: KeyShortcutSpec

    public init(
        scrollToTop: KeyShortcutSpec = ShortcutAction.scrollToTop.defaultShortcut,
        scrollToBottom: KeyShortcutSpec = ShortcutAction.scrollToBottom.defaultShortcut,
        pageUp: KeyShortcutSpec = ShortcutAction.pageUp.defaultShortcut,
        pageDown: KeyShortcutSpec = ShortcutAction.pageDown.defaultShortcut
    ) {
        self.scrollToTop = scrollToTop
        self.scrollToBottom = scrollToBottom
        self.pageUp = pageUp
        self.pageDown = pageDown
    }

    public static let defaults = NavigationShortcuts()

    public func match(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> (command: NavigationCommand, extendSelection: Bool)? {
        let pairs: [(KeyShortcutSpec, NavigationCommand)] = [
            (scrollToTop, .scrollToTop),
            (scrollToBottom, .scrollToBottom),
            (pageUp, .pageUp),
            (pageDown, .pageDown)
        ]
        for (spec, command) in pairs where spec.matches(keyCode: keyCode, charactersIgnoringModifiers: charactersIgnoringModifiers, modifierFlags: modifierFlags) {
            return (command, false)
        }
        if modifierFlags.contains(.shift) {
            for (spec, command) in pairs where spec.matches(keyCode: keyCode, charactersIgnoringModifiers: charactersIgnoringModifiers, modifierFlags: modifierFlags, allowingExtraShift: true) {
                return (command, true)
            }
        }
        return nil
    }
}
