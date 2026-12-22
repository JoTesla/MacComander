import Foundation

/// Колонка сортировки списка файлов.
public enum FileSortColumn: String, CaseIterable, Codable, Sendable {
    case name
    case `extension`
    case size
    case modificationDate
    case permissions
}

/// Направление сортировки.
public enum SortDirection: String, CaseIterable, Codable, Sendable {
    case ascending
    case descending

    public func toggled() -> SortDirection {
        self == .ascending ? .descending : .ascending
    }
}

/// Дескриптор сортировки с сохранением `..` первой строкой и папок выше файлов.
public struct FileSortDescriptor: Hashable, Codable, Sendable {
    public var column: FileSortColumn
    public var direction: SortDirection
    public var foldersFirst: Bool
    public var caseSensitive: Bool

    public init(
        column: FileSortColumn = .name,
        direction: SortDirection = .ascending,
        foldersFirst: Bool = true,
        caseSensitive: Bool = false
    ) {
        self.column = column
        self.direction = direction
        self.foldersFirst = foldersFirst
        self.caseSensitive = caseSensitive
    }

    /// Сортирует массив элементов согласно дескриптору.
    public func sort(_ items: [FileItem]) -> [FileItem] {
        items.sorted(by: compare)
    }

    private func compare(_ lhs: FileItem, _ rhs: FileItem) -> Bool {
        if lhs.isParentEntry != rhs.isParentEntry {
            return lhs.isParentEntry
        }
        if foldersFirst && lhs.isFolderForSorting != rhs.isFolderForSorting {
            return lhs.isFolderForSorting
        }

        let order = primaryOrder(lhs, rhs)
        if order == .orderedSame {
            return compareStrings(lhs.name, rhs.name) == .orderedAscending
        }
        return direction == .ascending ? (order == .orderedAscending) : (order == .orderedDescending)
    }

    private func primaryOrder(_ lhs: FileItem, _ rhs: FileItem) -> ComparisonResult {
        switch column {
        case .name:
            return compareStrings(lhs.name, rhs.name)
        case .extension:
            let extOrder = compareStrings(lhs.fileExtension, rhs.fileExtension)
            return extOrder == .orderedSame ? compareStrings(lhs.name, rhs.name) : extOrder
        case .size:
            let lSize = lhs.size ?? -1
            let rSize = rhs.size ?? -1
            return lSize == rSize ? .orderedSame : (lSize < rSize ? .orderedAscending : .orderedDescending)
        case .modificationDate:
            if lhs.modificationDate == rhs.modificationDate {
                return .orderedSame
            }
            return lhs.modificationDate < rhs.modificationDate ? .orderedAscending : .orderedDescending
        case .permissions:
            let lMode = lhs.permissions.mode
            let rMode = rhs.permissions.mode
            return lMode == rMode ? .orderedSame : (lMode < rMode ? .orderedAscending : .orderedDescending)
        }
    }

    private func compareStrings(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let options: String.CompareOptions = caseSensitive
            ? [.numeric]
            : [.numeric, .caseInsensitive]
        return lhs.compare(rhs, options: options)
    }
}

/// Кросс-модульное представление цвета RGBA в диапазоне `0...1`.
public struct RGBAColor: Codable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// Адаптивная пара цветов для светлой и темной тем macOS.
public struct AdaptiveColor: Codable, Hashable, Sendable {
    public let light: RGBAColor
    public let dark: RGBAColor

    public init(light: RGBAColor, dark: RGBAColor) {
        self.light = light
        self.dark = dark
    }
}

/// Категория цветовой дифференциации файлов по типам и флагам.
public enum FileColorCategory: String, CaseIterable, Codable, Sendable {
    case parentEntry
    case directory
    case symlink
    case archive
    case media
    case executable
    case hidden
    case regular
}

/// Правило окраски для конкретной категории файлов.
public struct ColorRule: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let category: FileColorCategory
    public let displayName: String
    public let color: AdaptiveColor
    public let extensions: Set<String>

    public init(
        id: String? = nil,
        category: FileColorCategory,
        displayName: String,
        color: AdaptiveColor,
        extensions: Set<String> = []
    ) {
        self.id = id ?? category.rawValue
        self.category = category
        self.displayName = displayName
        self.color = color
        self.extensions = Set(extensions.map { $0.lowercased() })
    }
}

/// Движок определения категории и адаптивного цвета файла.
public struct FileColorEngine: Sendable {
    public let rules: [ColorRule]
    private let rulesByCategory: [FileColorCategory: ColorRule]
    private let archiveExtensions: Set<String>
    private let mediaExtensions: Set<String>
    private let executableExtensions: Set<String>

    public static var defaultRules: [ColorRule] { [
        ColorRule(
            category: .parentEntry,
            displayName: L10n.t("color_rule.parent_entry", "Родительская папка"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.35, green: 0.40, blue: 0.48),
                dark: RGBAColor(red: 0.68, green: 0.74, blue: 0.82)
            )
        ),
        ColorRule(
            category: .directory,
            displayName: L10n.t("color_rule.directory", "Папки"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.05, green: 0.36, blue: 0.78),
                dark: RGBAColor(red: 0.42, green: 0.71, blue: 1.00)
            )
        ),
        ColorRule(
            category: .symlink,
            displayName: L10n.t("color_rule.symlink", "Симлинки"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.00, green: 0.54, blue: 0.58),
                dark: RGBAColor(red: 0.32, green: 0.86, blue: 0.88)
            )
        ),
        ColorRule(
            category: .archive,
            displayName: L10n.t("color_rule.archive", "Архивы"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.56, green: 0.22, blue: 0.68),
                dark: RGBAColor(red: 0.82, green: 0.55, blue: 0.96)
            ),
            extensions: ["zip", "tar", "gz", "tgz", "7z", "rar", "dmg"]
        ),
        ColorRule(
            category: .media,
            displayName: L10n.t("color_rule.media", "Видео и аудио"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.76, green: 0.36, blue: 0.02),
                dark: RGBAColor(red: 1.00, green: 0.66, blue: 0.30)
            ),
            extensions: ["mkv", "mp4", "mov", "flac", "mp3"]
        ),
        ColorRule(
            category: .executable,
            displayName: L10n.t("color_rule.executable", "Исполняемые"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.08, green: 0.52, blue: 0.24),
                dark: RGBAColor(red: 0.42, green: 0.88, blue: 0.54)
            ),
            extensions: ["app", "sh"]
        ),
        ColorRule(
            category: .hidden,
            displayName: L10n.t("color_rule.hidden", "Скрытые"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.46, green: 0.48, blue: 0.52, alpha: 0.82),
                dark: RGBAColor(red: 0.58, green: 0.62, blue: 0.68, alpha: 0.82)
            )
        ),
        ColorRule(
            category: .regular,
            displayName: L10n.t("color_rule.regular", "Обычные файлы"),
            color: AdaptiveColor(
                light: RGBAColor(red: 0.12, green: 0.14, blue: 0.18),
                dark: RGBAColor(red: 0.92, green: 0.94, blue: 0.97)
            )
        )
    ] }

    private static let fallbackColor = AdaptiveColor(
        light: RGBAColor(red: 0.12, green: 0.14, blue: 0.18),
        dark: RGBAColor(red: 0.92, green: 0.94, blue: 0.97)
    )

    public init(rules: [ColorRule] = FileColorEngine.defaultRules) {
        self.rules = rules
        let map = Dictionary(
            rules.map { ($0.category, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        self.rulesByCategory = map
        self.archiveExtensions = map[.archive]?.extensions ?? []
        self.mediaExtensions = map[.media]?.extensions ?? []
        self.executableExtensions = map[.executable]?.extensions ?? []
    }

    /// Определяет категорию цвета для конкретного элемента файла.
    public func category(for item: FileItem) -> FileColorCategory {
        if item.isParentEntry {
            return .parentEntry
        }
        if item.isSymlink {
            return .symlink
        }
        if item.isHidden || item.name == ".DS_Store" || item.name.hasPrefix(".") {
            return .hidden
        }
        if executableExtensions.contains(item.fileExtension) {
            return .executable
        }
        if item.isDirectory {
            return .directory
        }
        if archiveExtensions.contains(item.fileExtension) {
            return .archive
        }
        if mediaExtensions.contains(item.fileExtension) {
            return .media
        }
        if item.permissions.isExecutable {
            return .executable
        }
        return .regular
    }

    /// Возвращает адаптивный цвет RGBA для элемента файла.
    public func adaptiveColor(for item: FileItem) -> AdaptiveColor {
        let resolvedCategory = category(for: item)
        return rulesByCategory[resolvedCategory]?.color
            ?? Self.fallbackColor
    }

    /// Возвращает конкретный цвет RGBA для выбранной темы оформления.
    public func color(for item: FileItem, isDarkMode: Bool) -> RGBAColor {
        let pair = adaptiveColor(for: item)
        return isDarkMode ? pair.dark : pair.light
    }
}
