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

    public var displayString: String {
        var result = ""
        if control { result += "⌃" }
        if option { result += "⌥" }
        if shift { result += "⇧" }
        if command { result += "⌘" }
        result += key.uppercased()
        return result
    }

    public var swiftUIKeyEquivalent: KeyEquivalent {
        let char = key.first ?? "t"
        return KeyEquivalent(char)
    }

    public var swiftUIModifiers: EventModifiers {
        var mods: EventModifiers = []
        if command { mods.insert(.command) }
        if shift { mods.insert(.shift) }
        if option { mods.insert(.option) }
        if control { mods.insert(.control) }
        return mods
    }
}

/// Действия меню с настраиваемыми горячими клавишами.
public enum ShortcutAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case newTab
    case closeTab
    case duplicateTab

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newTab: return "Новая вкладка"
        case .closeTab: return "Закрыть вкладку"
        case .duplicateTab: return "Дублировать вкладку"
        }
    }

    public var defaultShortcut: KeyShortcutSpec {
        switch self {
        case .newTab: return KeyShortcutSpec(key: "t", command: true)
        case .closeTab: return KeyShortcutSpec(key: "w", command: true)
        case .duplicateTab: return KeyShortcutSpec(key: "d", command: true)
        }
    }
}

/// Централизованное хранилище настроек MacComander (вкладки, хоткеи, цветовые темы).
@MainActor
public final class AppSettingsStore: ObservableObject {
    public static let defaultStorageKey = "com.maccomander.settings.v1"
    private static let legacyStorageKey = "com.maccommander.settings.v1"
    private static let legacyBundleSuite = "com.maccommander.app"

    private struct PersistedPayload: Codable {
        var showTabCloseButtons: Bool
        var showPathInTabTitle: Bool
        var closeTabOnMiddleClick: Bool
        var restoreTabsOnLaunch: Bool
        var showToolbarButtonLabels: Bool
        var fastTooltipDelayMs: Int
        var defaultPaneViewMode: PaneViewMode
        var iconsViewSize: Int
        var briefColumnWidth: Int
        var shortcuts: [String: KeyShortcutSpec]
        var activeThemeID: String
        var customThemes: [AppColorTheme]
        var hiddenBuiltinThemeIDs: [String]? = nil
        var rightClickMode: RightClickMode? = nil

        init(
            showTabCloseButtons: Bool,
            showPathInTabTitle: Bool = true,
            closeTabOnMiddleClick: Bool,
            restoreTabsOnLaunch: Bool,
            showToolbarButtonLabels: Bool,
            fastTooltipDelayMs: Int,
            defaultPaneViewMode: PaneViewMode,
            iconsViewSize: Int,
            briefColumnWidth: Int,
            shortcuts: [String: KeyShortcutSpec],
            activeThemeID: String,
            customThemes: [AppColorTheme],
            hiddenBuiltinThemeIDs: [String]? = nil,
            rightClickMode: RightClickMode? = nil
        ) {
            self.showTabCloseButtons = showTabCloseButtons
            self.showPathInTabTitle = showPathInTabTitle
            self.closeTabOnMiddleClick = closeTabOnMiddleClick
            self.restoreTabsOnLaunch = restoreTabsOnLaunch
            self.showToolbarButtonLabels = showToolbarButtonLabels
            self.fastTooltipDelayMs = fastTooltipDelayMs
            self.defaultPaneViewMode = defaultPaneViewMode
            self.iconsViewSize = iconsViewSize
            self.briefColumnWidth = briefColumnWidth
            self.shortcuts = shortcuts
            self.activeThemeID = activeThemeID
            self.customThemes = customThemes
            self.hiddenBuiltinThemeIDs = hiddenBuiltinThemeIDs
            self.rightClickMode = rightClickMode
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            showTabCloseButtons = try c.decodeIfPresent(Bool.self, forKey: .showTabCloseButtons) ?? true
            showPathInTabTitle = try c.decodeIfPresent(Bool.self, forKey: .showPathInTabTitle) ?? true
            closeTabOnMiddleClick = try c.decodeIfPresent(Bool.self, forKey: .closeTabOnMiddleClick) ?? true
            restoreTabsOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .restoreTabsOnLaunch) ?? true
            showToolbarButtonLabels = try c.decodeIfPresent(Bool.self, forKey: .showToolbarButtonLabels) ?? true
            fastTooltipDelayMs = try c.decodeIfPresent(Int.self, forKey: .fastTooltipDelayMs) ?? 250
            defaultPaneViewMode = try c.decodeIfPresent(PaneViewMode.self, forKey: .defaultPaneViewMode) ?? .table
            let rawIcons = try c.decodeIfPresent(Int.self, forKey: .iconsViewSize) ?? 72
            iconsViewSize = min(max(rawIcons, 48), 128)
            let rawBrief = try c.decodeIfPresent(Int.self, forKey: .briefColumnWidth) ?? 190
            briefColumnWidth = min(max(rawBrief, 140), 300)
            shortcuts = try c.decodeIfPresent([String: KeyShortcutSpec].self, forKey: .shortcuts) ?? [:]
            activeThemeID = try c.decodeIfPresent(String.self, forKey: .activeThemeID) ?? AppColorTheme.macComanderAdaptive.id
            customThemes = try c.decodeIfPresent([AppColorTheme].self, forKey: .customThemes) ?? []
            hiddenBuiltinThemeIDs = try c.decodeIfPresent([String].self, forKey: .hiddenBuiltinThemeIDs)
            rightClickMode = try c.decodeIfPresent(RightClickMode.self, forKey: .rightClickMode)
        }
    }

    @Published public var showTabCloseButtons: Bool { didSet { save() } }
    @Published public var showPathInTabTitle: Bool { didSet { save() } }
    @Published public var closeTabOnMiddleClick: Bool { didSet { save() } }
    @Published public var restoreTabsOnLaunch: Bool { didSet { save() } }
    @Published public var showToolbarButtonLabels: Bool { didSet { save() } }
    @Published public var fastTooltipDelayMs: Int { didSet { save() } }
    @Published public var defaultPaneViewMode: PaneViewMode { didSet { save() } }
    @Published public var iconsViewSize: Int {
        didSet {
            let clamped = min(max(iconsViewSize, 48), 128)
            if iconsViewSize != clamped { iconsViewSize = clamped; return }
            save()
        }
    }
    @Published public var briefColumnWidth: Int {
        didSet {
            let clamped = min(max(briefColumnWidth, 140), 300)
            if briefColumnWidth != clamped { briefColumnWidth = clamped; return }
            save()
        }
    }
    @Published public var shortcuts: [ShortcutAction: KeyShortcutSpec] { didSet { save() } }
    @Published public var activeThemeID: String { didSet { if previewTheme != nil { previewTheme = nil }; save() } }
    @Published public var customThemes: [AppColorTheme] { didSet { save() } }
    @Published public var hiddenBuiltinThemeIDs: Set<String> { didSet { save() } }
    @Published public var rightClickMode: RightClickMode { didSet { save() } }
    @Published public internal(set) var previewTheme: AppColorTheme?

    private let defaults: UserDefaults
    private let storageKey: String
    private var isBootstrapping = true

    public var newTabShortcut: KeyShortcutSpec { shortcut(for: .newTab) }
    public var closeTabShortcut: KeyShortcutSpec { shortcut(for: .closeTab) }
    public var duplicateTabShortcut: KeyShortcutSpec { shortcut(for: .duplicateTab) }

    public init(defaults: UserDefaults = .standard, storageKey: String = AppSettingsStore.defaultStorageKey) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.showTabCloseButtons = true
        self.showPathInTabTitle = true
        self.closeTabOnMiddleClick = true
        self.restoreTabsOnLaunch = true
        self.showToolbarButtonLabels = true
        self.fastTooltipDelayMs = 250
        self.defaultPaneViewMode = .table
        self.iconsViewSize = 72
        self.briefColumnWidth = 190
        self.shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.defaultShortcut) })
        self.activeThemeID = AppColorTheme.macComanderAdaptive.id
        self.customThemes = []
        self.hiddenBuiltinThemeIDs = []
        self.rightClickMode = .contextMenu
        load()
        isBootstrapping = false
    }

    public func shortcut(for action: ShortcutAction) -> KeyShortcutSpec {
        shortcuts[action] ?? action.defaultShortcut
    }

    public func setShortcut(_ spec: KeyShortcutSpec, for action: ShortcutAction) {
        shortcuts[action] = spec
    }

    public func resetShortcuts() {
        shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.defaultShortcut) })
    }

    /// Возвращает пары конфликтующих команд с одинаковым сочетанием клавиш.
    public func shortcutConflicts() -> [(ShortcutAction, ShortcutAction)] {
        var conflicts: [(ShortcutAction, ShortcutAction)] = []
        let actions = ShortcutAction.allCases
        for i in 0..<actions.count {
            for j in (i + 1)..<actions.count {
                let a = actions[i], b = actions[j]
                if shortcut(for: a) == shortcut(for: b) { conflicts.append((a, b)) }
            }
        }
        return conflicts
    }

    private func load() {
        let legacyData: Data? = if storageKey == Self.defaultStorageKey {
            defaults.data(forKey: Self.legacyStorageKey)
                ?? (defaults === UserDefaults.standard
                    ? UserDefaults(suiteName: Self.legacyBundleSuite)?.data(forKey: Self.legacyStorageKey)
                    : nil)
        } else {
            nil
        }
        guard let data = defaults.data(forKey: storageKey) ?? legacyData,
              let payload = try? JSONDecoder().decode(PersistedPayload.self, from: data) else { return }
        showTabCloseButtons = payload.showTabCloseButtons
        showPathInTabTitle = payload.showPathInTabTitle
        closeTabOnMiddleClick = payload.closeTabOnMiddleClick
        restoreTabsOnLaunch = payload.restoreTabsOnLaunch
        showToolbarButtonLabels = payload.showToolbarButtonLabels
        fastTooltipDelayMs = payload.fastTooltipDelayMs
        defaultPaneViewMode = payload.defaultPaneViewMode
        iconsViewSize = payload.iconsViewSize
        briefColumnWidth = payload.briefColumnWidth
        for (raw, spec) in payload.shortcuts {
            if let action = ShortcutAction(rawValue: raw) { shortcuts[action] = spec }
        }
        customThemes = payload.customThemes
        hiddenBuiltinThemeIDs = Set((payload.hiddenBuiltinThemeIDs ?? []).map(Self.migrateBuiltinThemeID))
        rightClickMode = payload.rightClickMode ?? .contextMenu
        activeThemeID = Self.migrateBuiltinThemeID(payload.activeThemeID)
    }

    private static func migrateBuiltinThemeID(_ id: String) -> String {
        if id == AppColorTheme.macComanderAdaptive.id || id == AppColorTheme.macComanderDarkGraphite.id {
            return id
        }
        if id.hasSuffix("-adaptive") && (id.hasPrefix("builtin.") || !id.contains(".")) {
            return AppColorTheme.macComanderAdaptive.id
        }
        if id.hasSuffix("-dark-graphite") && id.hasPrefix("builtin.") {
            return AppColorTheme.macComanderDarkGraphite.id
        }
        return id
    }

    private func save() {
        guard !isBootstrapping else { return }
        let rawShortcuts = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
        let payload = PersistedPayload(
            showTabCloseButtons: showTabCloseButtons,
            showPathInTabTitle: showPathInTabTitle,
            closeTabOnMiddleClick: closeTabOnMiddleClick,
            restoreTabsOnLaunch: restoreTabsOnLaunch,
            showToolbarButtonLabels: showToolbarButtonLabels,
            fastTooltipDelayMs: fastTooltipDelayMs,
            defaultPaneViewMode: defaultPaneViewMode,
            iconsViewSize: iconsViewSize,
            briefColumnWidth: briefColumnWidth,
            shortcuts: rawShortcuts,
            activeThemeID: activeThemeID,
            customThemes: customThemes,
            hiddenBuiltinThemeIDs: hiddenBuiltinThemeIDs.isEmpty ? nil : Array(hiddenBuiltinThemeIDs).sorted(),
            rightClickMode: rightClickMode
        )
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
