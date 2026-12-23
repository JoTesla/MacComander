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

    public var appKitKeyEquivalent: String {
        switch key.lowercased() {
        case "home": return String(UnicodeScalar(NSHomeFunctionKey)!)
        case "end": return String(UnicodeScalar(NSEndFunctionKey)!)
        case "pageup": return String(UnicodeScalar(NSPageUpFunctionKey)!)
        case "pagedown": return String(UnicodeScalar(NSPageDownFunctionKey)!)
        case "up": return String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case "down": return String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case "left": return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case "right": return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case let k where k.hasPrefix("f"):
            if let num = Int(k.dropFirst()), (1...12).contains(num),
               let scalar = UnicodeScalar(NSF1FunctionKey + num - 1) {
                return String(scalar)
            }
            return k
        default:
            return key.lowercased()
        }
    }

    public var appKitModifierMask: NSEvent.ModifierFlags {
        var mods: NSEvent.ModifierFlags = []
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
    case panels
    case terminal
    case tools
    case scale

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tabs: return L10n.t("shortcuts.cat.tabs", "Команды вкладок")
        case .navigation: return L10n.t("shortcuts.cat.navigation", "Навигация по списку")
        case .drives: return L10n.t("shortcuts.cat.drives", "Выбор дисков")
        case .panels: return L10n.t("shortcuts.cat.panels", "Панели и вид")
        case .terminal: return L10n.t("shortcuts.cat.terminal", "Терминал")
        case .tools: return L10n.t("shortcuts.cat.tools", "Инструменты и поиск")
        case .scale: return L10n.t("shortcuts.cat.scale", "Масштаб и приложение")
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
