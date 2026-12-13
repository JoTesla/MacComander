import Foundation

public extension RGBAColor {
    /// Парсит цвет из hex-строки формата `#RGB`, `#RRGGBB` или `#RRGGBBAA`.
    init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        let normalized: String
        switch raw.count {
        case 3:
            normalized = raw.map { "\($0)\($0)" }.joined() + "FF"
        case 6:
            normalized = raw + "FF"
        case 8:
            normalized = raw
        default:
            return nil
        }
        guard let value = UInt64(normalized, radix: 16) else { return nil }
        let r = Double((value >> 24) & 0xFF) / 255.0
        let g = Double((value >> 16) & 0xFF) / 255.0
        let b = Double((value >> 8) & 0xFF) / 255.0
        let a = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: a)
    }

    /// Экспортирует цвет в hex-строку (`#RRGGBB` или `#RRGGBBAA`).
    var hexString: String {
        let r = Int((min(max(red, 0), 1) * 255.0).rounded())
        let g = Int((min(max(green, 0), 1) * 255.0).rounded())
        let b = Int((min(max(blue, 0), 1) * 255.0).rounded())
        let a = Int((min(max(alpha, 0), 1) * 255.0).rounded())
        return a == 255
            ? String(format: "#%02X%02X%02X", r, g, b)
            : String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }
}

/// Источник цветовой схемы приложения.
public enum ThemeSource: String, Codable, Sendable, Equatable {
    case builtin
    case vscode
    case iterm2
    case jetbrains
    case xml
}

/// Цвета категорий файлов в таблицах панелей.
public struct ThemeFileColors: Codable, Sendable, Equatable {
    public var directory: RGBAColor
    public var symlink: RGBAColor
    public var archive: RGBAColor
    public var media: RGBAColor
    public var executable: RGBAColor
    public var hidden: RGBAColor
    public var regular: RGBAColor

    public init(
        directory: RGBAColor, symlink: RGBAColor, archive: RGBAColor,
        media: RGBAColor, executable: RGBAColor, hidden: RGBAColor, regular: RGBAColor
    ) {
        self.directory = directory; self.symlink = symlink; self.archive = archive
        self.media = media; self.executable = executable; self.hidden = hidden; self.regular = regular
    }

    public func color(for category: FileColorCategory) -> RGBAColor {
        switch category {
        case .parentEntry, .directory: return directory
        case .symlink: return symlink
        case .archive: return archive
        case .media: return media
        case .executable: return executable
        case .hidden: return hidden
        case .regular: return regular
        }
    }
}

/// Палитра подсветки синтаксиса для Lister.
public struct ThemeSyntaxColors: Codable, Sendable, Equatable {
    public var keyword: RGBAColor
    public var string: RGBAColor
    public var comment: RGBAColor
    public var number: RGBAColor
    public var type: RGBAColor
    public var plain: RGBAColor

    public init(
        keyword: RGBAColor, string: RGBAColor, comment: RGBAColor,
        number: RGBAColor, type: RGBAColor, plain: RGBAColor
    ) {
        self.keyword = keyword; self.string = string; self.comment = comment
        self.number = number; self.type = type; self.plain = plain
    }
}

/// Палитра встроенного PTY-терминала.
public struct ThemeTerminalColors: Codable, Sendable, Equatable {
    public var background: RGBAColor
    public var foreground: RGBAColor

    public init(background: RGBAColor, foreground: RGBAColor) {
        self.background = background; self.foreground = foreground
    }
}

/// Полная цветовая тема MacCommander (UI, файлы, подсветка синтаксиса, терминал).
public struct AppColorTheme: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var source: ThemeSource
    public var isDark: Bool

    public var windowBackground: RGBAColor
    public var cardBackground: RGBAColor
    public var elevatedBackground: RGBAColor
    public var primaryText: RGBAColor
    public var secondaryText: RGBAColor
    public var accentColor: RGBAColor
    public var selectionBackground: RGBAColor
    public var borderColor: RGBAColor

    public var fileColors: ThemeFileColors
    public var syntax: ThemeSyntaxColors
    public var terminal: ThemeTerminalColors

    public var isAdaptiveSystemDefault: Bool { id == Self.pearcleanerAdaptive.id }

    public init(
        id: String, name: String, source: ThemeSource, isDark: Bool,
        windowBackground: RGBAColor, cardBackground: RGBAColor, elevatedBackground: RGBAColor,
        primaryText: RGBAColor, secondaryText: RGBAColor, accentColor: RGBAColor,
        selectionBackground: RGBAColor, borderColor: RGBAColor,
        fileColors: ThemeFileColors, syntax: ThemeSyntaxColors, terminal: ThemeTerminalColors
    ) {
        self.id = id; self.name = name; self.source = source; self.isDark = isDark
        self.windowBackground = windowBackground; self.cardBackground = cardBackground
        self.elevatedBackground = elevatedBackground; self.primaryText = primaryText
        self.secondaryText = secondaryText; self.accentColor = accentColor
        self.selectionBackground = selectionBackground; self.borderColor = borderColor
        self.fileColors = fileColors; self.syntax = syntax; self.terminal = terminal
    }

    public static let builtinThemes: [AppColorTheme] = [
        .pearcleanerAdaptive, .pearcleanerDarkGraphite, .solarizedDark, .oneDarkPro
    ]

    public static let pearcleanerAdaptive = AppColorTheme(
        id: "builtin.pearcleaner-adaptive", name: "Pearcleaner Adaptive", source: .builtin, isDark: true,
        windowBackground: RGBAColor(hex: "#1E1E22")!, cardBackground: RGBAColor(hex: "#FFFFFF12")!,
        elevatedBackground: RGBAColor(hex: "#2C2C32")!, primaryText: RGBAColor(hex: "#EBF0F7")!,
        secondaryText: RGBAColor(hex: "#98A2B3")!, accentColor: RGBAColor(hex: "#0A84FF")!,
        selectionBackground: RGBAColor(hex: "#0A84FF40")!, borderColor: RGBAColor(hex: "#FFFFFF24")!,
        fileColors: ThemeFileColors(
            directory: RGBAColor(hex: "#6BB5FF")!, symlink: RGBAColor(hex: "#52DBE0")!,
            archive: RGBAColor(hex: "#D18CF5")!, media: RGBAColor(hex: "#FFA84D")!,
            executable: RGBAColor(hex: "#6BE08A")!, hidden: RGBAColor(hex: "#949EADCC")!,
            regular: RGBAColor(hex: "#EBF0F7")!
        ),
        syntax: ThemeSyntaxColors(
            keyword: RGBAColor(hex: "#FC70A3")!, string: RGBAColor(hex: "#FC8F5C")!,
            comment: RGBAColor(hex: "#8599A8")!, number: RGBAColor(hex: "#8ACCFC")!,
            type: RGBAColor(hex: "#73D6C2")!, plain: RGBAColor(hex: "#E6EBF2")!
        ),
        terminal: ThemeTerminalColors(background: RGBAColor(hex: "#1A1B20")!, foreground: RGBAColor(hex: "#E6EBF2")!)
    )

    public static let pearcleanerDarkGraphite = AppColorTheme(
        id: "builtin.pearcleaner-dark-graphite", name: "Pearcleaner Dark Graphite", source: .builtin, isDark: true,
        windowBackground: RGBAColor(hex: "#18191D")!, cardBackground: RGBAColor(hex: "#22242A")!,
        elevatedBackground: RGBAColor(hex: "#2A2D35")!, primaryText: RGBAColor(hex: "#E4E7EC")!,
        secondaryText: RGBAColor(hex: "#8F96A3")!, accentColor: RGBAColor(hex: "#4C9AFF")!,
        selectionBackground: RGBAColor(hex: "#4C9AFF38")!, borderColor: RGBAColor(hex: "#3A3F4B")!,
        fileColors: ThemeFileColors(
            directory: RGBAColor(hex: "#6CB6FF")!, symlink: RGBAColor(hex: "#56D4DD")!,
            archive: RGBAColor(hex: "#D2A8FF")!, media: RGBAColor(hex: "#F69D50")!,
            executable: RGBAColor(hex: "#57AB5A")!, hidden: RGBAColor(hex: "#768390")!,
            regular: RGBAColor(hex: "#E4E7EC")!
        ),
        syntax: ThemeSyntaxColors(
            keyword: RGBAColor(hex: "#F47067")!, string: RGBAColor(hex: "#96D0FF")!,
            comment: RGBAColor(hex: "#768390")!, number: RGBAColor(hex: "#6CB6FF")!,
            type: RGBAColor(hex: "#F69D50")!, plain: RGBAColor(hex: "#E4E7EC")!
        ),
        terminal: ThemeTerminalColors(background: RGBAColor(hex: "#16171B")!, foreground: RGBAColor(hex: "#E4E7EC")!)
    )

    public static let solarizedDark = AppColorTheme(
        id: "builtin.solarized-dark", name: "Solarized Dark", source: .builtin, isDark: true,
        windowBackground: RGBAColor(hex: "#002B36")!, cardBackground: RGBAColor(hex: "#073642")!,
        elevatedBackground: RGBAColor(hex: "#0A404E")!, primaryText: RGBAColor(hex: "#93A1A1")!,
        secondaryText: RGBAColor(hex: "#657B83")!, accentColor: RGBAColor(hex: "#268BD2")!,
        selectionBackground: RGBAColor(hex: "#268BD240")!, borderColor: RGBAColor(hex: "#1D4F5C")!,
        fileColors: ThemeFileColors(
            directory: RGBAColor(hex: "#268BD2")!, symlink: RGBAColor(hex: "#2AA198")!,
            archive: RGBAColor(hex: "#6C71C4")!, media: RGBAColor(hex: "#CB4B16")!,
            executable: RGBAColor(hex: "#859900")!, hidden: RGBAColor(hex: "#586E75")!,
            regular: RGBAColor(hex: "#93A1A1")!
        ),
        syntax: ThemeSyntaxColors(
            keyword: RGBAColor(hex: "#859900")!, string: RGBAColor(hex: "#2AA198")!,
            comment: RGBAColor(hex: "#586E75")!, number: RGBAColor(hex: "#D33682")!,
            type: RGBAColor(hex: "#B58900")!, plain: RGBAColor(hex: "#93A1A1")!
        ),
        terminal: ThemeTerminalColors(background: RGBAColor(hex: "#002B36")!, foreground: RGBAColor(hex: "#93A1A1")!)
    )

    public static let oneDarkPro = AppColorTheme(
        id: "builtin.one-dark-pro", name: "One Dark Pro", source: .builtin, isDark: true,
        windowBackground: RGBAColor(hex: "#21252B")!, cardBackground: RGBAColor(hex: "#282C34")!,
        elevatedBackground: RGBAColor(hex: "#323842")!, primaryText: RGBAColor(hex: "#ABB2BF")!,
        secondaryText: RGBAColor(hex: "#7F848E")!, accentColor: RGBAColor(hex: "#61AFEF")!,
        selectionBackground: RGBAColor(hex: "#3E4451")!, borderColor: RGBAColor(hex: "#3E4451")!,
        fileColors: ThemeFileColors(
            directory: RGBAColor(hex: "#61AFEF")!, symlink: RGBAColor(hex: "#56B6C2")!,
            archive: RGBAColor(hex: "#C678DD")!, media: RGBAColor(hex: "#D19A66")!,
            executable: RGBAColor(hex: "#98C379")!, hidden: RGBAColor(hex: "#5C6370")!,
            regular: RGBAColor(hex: "#ABB2BF")!
        ),
        syntax: ThemeSyntaxColors(
            keyword: RGBAColor(hex: "#C678DD")!, string: RGBAColor(hex: "#98C379")!,
            comment: RGBAColor(hex: "#5C6370")!, number: RGBAColor(hex: "#D19A66")!,
            type: RGBAColor(hex: "#E5C07B")!, plain: RGBAColor(hex: "#ABB2BF")!
        ),
        terminal: ThemeTerminalColors(background: RGBAColor(hex: "#21252B")!, foreground: RGBAColor(hex: "#ABB2BF")!)
    )
}
