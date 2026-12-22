import Combine
import CoreModels
import Foundation
import SwiftUI

/// Централизованное хранилище настроек MacComander (вкладки, хоткеи, цветовые темы, автообновления).
@MainActor
public final class AppSettingsStore: ObservableObject {
    public static let defaultStorageKey = "com.maccomander.settings.v1"
    private static let legacyStorageKey = "com.maccommander.settings.v1"
    private static let legacyBundleSuite = "com.maccommander.app"

    @Published public var showTabCloseButtons: Bool { didSet { save() } }
    @Published public var showPathInTabTitle: Bool { didSet { save() } }
    @Published public var hideDSStoreFiles: Bool { didSet { save() } }
    @Published public var foldersAlwaysOnTop: Bool { didSet { save() } }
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
    @Published public var themeRotationOnLaunch: Bool {
        didSet {
            if !isBootstrapping && themeRotationOnLaunch && followSystemAppearance {
                followSystemAppearance = false
            }
            save()
        }
    }
    @Published public var themeRotationMode: ThemeRotationMode { didSet { save() } }
    @Published public var followSystemAppearance: Bool {
        didSet {
            guard !isBootstrapping else { return }
            if followSystemAppearance && themeRotationOnLaunch {
                themeRotationOnLaunch = false
            }
            if followSystemAppearance {
                applySystemAppearanceTheme(isSystemDark: systemIsDarkProvider())
            }
            save()
        }
    }
    @Published public var lightAppearanceThemeID: String {
        didSet {
            if !isBootstrapping && followSystemAppearance && !systemIsDarkProvider() {
                applySystemAppearanceTheme(isSystemDark: false)
            }
            save()
        }
    }
    @Published public var darkAppearanceThemeID: String {
        didSet {
            if !isBootstrapping && followSystemAppearance && systemIsDarkProvider() {
                applySystemAppearanceTheme(isSystemDark: true)
            }
            save()
        }
    }
    @Published public var appLanguageCode: String {
        didSet {
            LocalizationManager.shared.setLanguage(appLanguageCode)
            localizationRevision &+= 1
            save()
        }
    }
    @Published public var analyzerPathBarStyle: AnalyzerPathBarStyle { didSet { save() } }
    @Published public var diskAnalyzerDisplayMode: DiskAnalyzerDisplayMode { didSet { save() } }
    @Published public private(set) var localizationRevision: UInt64 = 0
    @Published public var rightClickMode: RightClickMode { didSet { save() } }
    @Published public var goUpOnBackspace: Bool { didSet { save() } }
    @Published public var updateCheckInterval: UpdateCheckInterval { didSet { save(); updater.handleSettingsChanged() } }
    @Published public var updateInstallMode: UpdateInstallMode { didSet { save(); updater.handleSettingsChanged() } }
    @Published public var showUpdateNotifications: Bool { didSet { save(); updater.handleSettingsChanged() } }
    @Published public var updateNotificationDelivery: UpdateNotificationDelivery { didSet { save(); updater.handleSettingsChanged() } }
    @Published public var pendingSettingsTabSelection: String?
    @Published public internal(set) var previewTheme: AppColorTheme?

    public let updater: AppUpdateCoordinator
    public let toolbarConfig: ToolbarConfigurationStore
    internal let systemIsDarkProvider: @MainActor () -> Bool
    private var systemAppearanceCancellable: AnyCancellable?
    private let defaults: UserDefaults
    private let storageKey: String
    private var isBootstrapping = true

    public var newTabShortcut: KeyShortcutSpec { shortcut(for: .newTab) }
    public var closeTabShortcut: KeyShortcutSpec { shortcut(for: .closeTab) }
    public var duplicateTabShortcut: KeyShortcutSpec { shortcut(for: .duplicateTab) }
    public var selectLeftDriveShortcut: KeyShortcutSpec { shortcut(for: .selectLeftDrive) }
    public var selectRightDriveShortcut: KeyShortcutSpec { shortcut(for: .selectRightDrive) }
    public var navigationShortcuts: NavigationShortcuts {
        NavigationShortcuts(
            scrollToTop: shortcut(for: .scrollToTop),
            scrollToBottom: shortcut(for: .scrollToBottom),
            pageUp: shortcut(for: .pageUp),
            pageDown: shortcut(for: .pageDown)
        )
    }

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = AppSettingsStore.defaultStorageKey,
        updater: AppUpdateCoordinator? = nil,
        toolbarConfig: ToolbarConfigurationStore? = nil,
        systemIsDarkProvider: (@MainActor () -> Bool)? = nil
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.updater = updater ?? AppUpdateCoordinator(defaults: defaults)
        self.toolbarConfig = toolbarConfig ?? ToolbarConfigurationStore(defaults: defaults)
        self.systemIsDarkProvider = systemIsDarkProvider ?? { SystemAppearanceObserver.shared.isSystemDark }
        self.showTabCloseButtons = true; self.showPathInTabTitle = true; self.hideDSStoreFiles = true; self.foldersAlwaysOnTop = true
        self.closeTabOnMiddleClick = true; self.restoreTabsOnLaunch = true; self.showToolbarButtonLabels = true
        self.fastTooltipDelayMs = 250; self.defaultPaneViewMode = .table; self.iconsViewSize = 72; self.briefColumnWidth = 190
        self.shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.defaultShortcut) })
        self.activeThemeID = AppColorTheme.macComanderAdaptive.id; self.customThemes = []; self.hiddenBuiltinThemeIDs = []
        self.themeRotationOnLaunch = false; self.themeRotationMode = .sequential; self.followSystemAppearance = false
        self.lightAppearanceThemeID = AppColorTheme.macComanderAdaptive.id; self.darkAppearanceThemeID = AppColorTheme.macComanderDarkGraphite.id
        self.appLanguageCode = "ru"; self.analyzerPathBarStyle = .compact; self.diskAnalyzerDisplayMode = .bottomPanel
        self.rightClickMode = .contextMenu; self.goUpOnBackspace = false
        self.updateCheckInterval = .hourly; self.updateInstallMode = .manual
        self.showUpdateNotifications = true; self.updateNotificationDelivery = .inApp
        load()
        self.updater.attachSettings(self)
        isBootstrapping = false
        if systemIsDarkProvider == nil {
            self.systemAppearanceCancellable = SystemAppearanceObserver.shared.$isSystemDark
                .dropFirst()
                .sink { [weak self] isDark in
                    guard let self, self.followSystemAppearance else { return }
                    self.applySystemAppearanceTheme(isSystemDark: isDark)
                }
        }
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
              let payload = try? JSONDecoder().decode(AppSettingsPayload.self, from: data) else { return }
        showTabCloseButtons = payload.showTabCloseButtons
        showPathInTabTitle = payload.showPathInTabTitle
        hideDSStoreFiles = payload.hideDSStoreFiles
        foldersAlwaysOnTop = payload.foldersAlwaysOnTop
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
        goUpOnBackspace = payload.goUpOnBackspace
        updateCheckInterval = payload.updateCheckInterval
        updateInstallMode = payload.updateInstallMode
        showUpdateNotifications = payload.showUpdateNotifications
        updateNotificationDelivery = payload.updateNotificationDelivery
        themeRotationOnLaunch = payload.themeRotationOnLaunch
        themeRotationMode = payload.themeRotationMode
        followSystemAppearance = payload.followSystemAppearance
        if let lightID = payload.lightAppearanceThemeID {
            lightAppearanceThemeID = Self.migrateBuiltinThemeID(lightID)
        }
        if let darkID = payload.darkAppearanceThemeID {
            darkAppearanceThemeID = Self.migrateBuiltinThemeID(darkID)
        }
        activeThemeID = Self.migrateBuiltinThemeID(payload.activeThemeID)
        appLanguageCode = payload.appLanguageCode
        analyzerPathBarStyle = payload.analyzerPathBarStyle
        diskAnalyzerDisplayMode = payload.diskAnalyzerDisplayMode
        LocalizationManager.shared.setLanguage(appLanguageCode)
        normalizeThemeSelections()
    }

    /// Перечитывает пользовательские `.lang` файлы с диска и уведомляет интерфейс.
    public func reloadLocalizationPacks() {
        LocalizationManager.shared.reloadLanguages()
        localizationRevision &+= 1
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
        let payload = AppSettingsPayload(
            showTabCloseButtons: showTabCloseButtons,
            showPathInTabTitle: showPathInTabTitle,
            hideDSStoreFiles: hideDSStoreFiles,
            foldersAlwaysOnTop: foldersAlwaysOnTop,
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
            rightClickMode: rightClickMode,
            goUpOnBackspace: goUpOnBackspace,
            updateCheckInterval: updateCheckInterval,
            updateInstallMode: updateInstallMode,
            showUpdateNotifications: showUpdateNotifications,
            updateNotificationDelivery: updateNotificationDelivery,
            themeRotationOnLaunch: themeRotationOnLaunch,
            themeRotationMode: themeRotationMode,
            followSystemAppearance: followSystemAppearance,
            lightAppearanceThemeID: lightAppearanceThemeID,
            darkAppearanceThemeID: darkAppearanceThemeID,
            appLanguageCode: appLanguageCode,
            analyzerPathBarStyle: analyzerPathBarStyle,
            diskAnalyzerDisplayMode: diskAnalyzerDisplayMode
        )
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
