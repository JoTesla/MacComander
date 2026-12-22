import CoreModels
import Foundation

/// Сериализуемый снимок настроек MacComander для хранения в `UserDefaults`.
struct AppSettingsPayload: Codable {
    var showTabCloseButtons: Bool
    var showPathInTabTitle: Bool
    var hideDSStoreFiles: Bool
    var foldersAlwaysOnTop: Bool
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
    var goUpOnBackspace: Bool
    var updateCheckInterval: UpdateCheckInterval
    var updateInstallMode: UpdateInstallMode
    var showUpdateNotifications: Bool
    var updateNotificationDelivery: UpdateNotificationDelivery
    var themeRotationOnLaunch: Bool
    var themeRotationMode: ThemeRotationMode
    var followSystemAppearance: Bool
    var lightAppearanceThemeID: String?
    var darkAppearanceThemeID: String?
    var appLanguageCode: String
    var analyzerPathBarStyle: AnalyzerPathBarStyle
    var diskAnalyzerDisplayMode: DiskAnalyzerDisplayMode

    init(
        showTabCloseButtons: Bool,
        showPathInTabTitle: Bool = true,
        hideDSStoreFiles: Bool = true,
        foldersAlwaysOnTop: Bool = true,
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
        rightClickMode: RightClickMode? = nil,
        goUpOnBackspace: Bool = false,
        updateCheckInterval: UpdateCheckInterval = .hourly,
        updateInstallMode: UpdateInstallMode = .manual,
        showUpdateNotifications: Bool = true,
        updateNotificationDelivery: UpdateNotificationDelivery = .inApp,
        themeRotationOnLaunch: Bool = false,
        themeRotationMode: ThemeRotationMode = .sequential,
        followSystemAppearance: Bool = false,
        lightAppearanceThemeID: String? = nil,
        darkAppearanceThemeID: String? = nil,
        appLanguageCode: String = "ru",
        analyzerPathBarStyle: AnalyzerPathBarStyle = .compact,
        diskAnalyzerDisplayMode: DiskAnalyzerDisplayMode = .bottomPanel
    ) {
        self.showTabCloseButtons = showTabCloseButtons
        self.showPathInTabTitle = showPathInTabTitle
        self.hideDSStoreFiles = hideDSStoreFiles
        self.foldersAlwaysOnTop = foldersAlwaysOnTop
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
        self.goUpOnBackspace = goUpOnBackspace
        self.updateCheckInterval = updateCheckInterval
        self.updateInstallMode = updateInstallMode
        self.showUpdateNotifications = showUpdateNotifications
        self.updateNotificationDelivery = updateNotificationDelivery
        self.themeRotationOnLaunch = themeRotationOnLaunch
        self.themeRotationMode = themeRotationMode
        self.followSystemAppearance = followSystemAppearance
        self.lightAppearanceThemeID = lightAppearanceThemeID
        self.darkAppearanceThemeID = darkAppearanceThemeID
        self.appLanguageCode = appLanguageCode
        self.analyzerPathBarStyle = analyzerPathBarStyle
        self.diskAnalyzerDisplayMode = diskAnalyzerDisplayMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showTabCloseButtons = try c.decodeIfPresent(Bool.self, forKey: .showTabCloseButtons) ?? true
        showPathInTabTitle = try c.decodeIfPresent(Bool.self, forKey: .showPathInTabTitle) ?? true
        hideDSStoreFiles = try c.decodeIfPresent(Bool.self, forKey: .hideDSStoreFiles) ?? true
        foldersAlwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .foldersAlwaysOnTop) ?? true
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
        goUpOnBackspace = try c.decodeIfPresent(Bool.self, forKey: .goUpOnBackspace) ?? false
        updateCheckInterval = try c.decodeIfPresent(UpdateCheckInterval.self, forKey: .updateCheckInterval) ?? .hourly
        updateInstallMode = try c.decodeIfPresent(UpdateInstallMode.self, forKey: .updateInstallMode) ?? .manual
        showUpdateNotifications = try c.decodeIfPresent(Bool.self, forKey: .showUpdateNotifications) ?? true
        updateNotificationDelivery = try c.decodeIfPresent(UpdateNotificationDelivery.self, forKey: .updateNotificationDelivery) ?? .inApp
        themeRotationOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .themeRotationOnLaunch) ?? false
        themeRotationMode = try c.decodeIfPresent(ThemeRotationMode.self, forKey: .themeRotationMode) ?? .sequential
        followSystemAppearance = try c.decodeIfPresent(Bool.self, forKey: .followSystemAppearance) ?? false
        lightAppearanceThemeID = try c.decodeIfPresent(String.self, forKey: .lightAppearanceThemeID)
        darkAppearanceThemeID = try c.decodeIfPresent(String.self, forKey: .darkAppearanceThemeID)
        appLanguageCode = try c.decodeIfPresent(String.self, forKey: .appLanguageCode) ?? "ru"
        analyzerPathBarStyle = try c.decodeIfPresent(AnalyzerPathBarStyle.self, forKey: .analyzerPathBarStyle) ?? .compact
        diskAnalyzerDisplayMode = try c.decodeIfPresent(DiskAnalyzerDisplayMode.self, forKey: .diskAnalyzerDisplayMode) ?? .bottomPanel
    }
}
