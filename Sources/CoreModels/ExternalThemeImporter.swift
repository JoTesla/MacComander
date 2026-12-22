import Foundation

/// Ошибки импорта внешних цветовых схем.
public enum ThemeImportError: LocalizedError, Sendable, Equatable {
    case invalidEncoding
    case invalidJSON(String)
    case unsupportedFormat(String)
    case invalidXML(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEncoding: return L10n.t("theme_import.err.invalid_encoding", "Файл темы не в кодировке UTF-8")
        case .invalidJSON(let msg): return L10n.f("theme_import.err.invalid_json", "Ошибка разбора JSON/JSONC: %@", msg)
        case .unsupportedFormat(let msg): return L10n.f("theme_import.err.unsupported_format", "Неподдерживаемый формат темы: %@", msg)
        case .invalidXML(let msg): return L10n.f("theme_import.err.invalid_xml", "Ошибка разбора XML-темы: %@", msg)
        }
    }
}

/// Импортёр тем из VS Code JSON/JSONC, iTerm2-Color-Schemes, JetBrains `.theme.json` и IntelliJ `.icls`/`.xml`.
public enum ExternalThemeImporter {
    public static func importTheme(from data: Data, fallbackName: String = "Imported Theme", fileExtension: String = "", uiThemeHint: String? = nil) throws -> AppColorTheme {
        guard let text = String(data: data, encoding: .utf8) else { throw ThemeImportError.invalidEncoding }
        let ext = fileExtension.lowercased()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ext == "icls" || ext == "xml" || trimmed.hasPrefix("<") {
            return try importIntelliJXML(data: data, fallbackName: fallbackName)
        }
        let cleanJSON = stripJSONC(text)
        guard let jsonData = cleanJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw ThemeImportError.invalidJSON(fallbackName)
        }
        if let custom = root["workbench.colorCustomizations"] as? [String: Any] {
            return importITerm2Scheme(custom, name: (root["name"] as? String) ?? fallbackName)
        }
        if root["ui"] is [String: Any] || root["author"] != nil || ext == "theme.json" {
            return importJetBrainsTheme(root, fallbackName: fallbackName)
        }
        if root["colors"] is [String: Any] || root["tokenColors"] is [[String: Any]] {
            return importVSCodeTheme(root, fallbackName: fallbackName, uiThemeHint: uiThemeHint)
        }
        throw ThemeImportError.unsupportedFormat(fallbackName)
    }

    /// Удаляет `//`, `/* */` комментарии вне строк и висячие запятые перед `}`/`]`.
    public static func stripJSONC(_ input: String) -> String {
        let chars = Array(input)
        var out = ""
        out.reserveCapacity(chars.count)
        var i = 0, inString = false, escaped = false
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1; continue
            }
            if c == "\"" { inString = true; out.append(c); i += 1; continue }
            if c == "/" && i + 1 < chars.count {
                if chars[i + 1] == "/" {
                    i += 2
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                }
                if chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i += 2; continue
                }
            }
            out.append(c); i += 1
        }
        return stripTrailingCommas(out)
    }

    private static func stripTrailingCommas(_ input: String) -> String {
        let chars = Array(input)
        var result = ""
        var i = 0, inString = false, escaped = false
        while i < chars.count {
            let c = chars[i]
            if inString {
                result.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1; continue
            }
            if c == "\"" { inString = true; result.append(c); i += 1; continue }
            if c == "," {
                var j = i + 1
                while j < chars.count && chars[j].isWhitespace { j += 1 }
                if j < chars.count && (chars[j] == "}" || chars[j] == "]") { i += 1; continue }
            }
            result.append(c); i += 1
        }
        return result
    }

    private static func importVSCodeTheme(_ root: [String: Any], fallbackName: String, uiThemeHint: String?) -> AppColorTheme {
        let name = (root["name"] as? String) ?? fallbackName
        let colors = root["colors"] as? [String: Any] ?? [:]
        func c(_ key: String, _ fallback: RGBAColor) -> RGBAColor {
            (colors[key] as? String).flatMap { RGBAColor(hex: $0) } ?? fallback
        }
        func firstColor(_ keys: [String], _ fallback: RGBAColor) -> RGBAColor {
            keys.lazy.compactMap { (colors[$0] as? String).flatMap { RGBAColor(hex: $0) } }.first ?? fallback
        }
        let rawEditorBG = (colors["editor.background"] as? String).flatMap { RGBAColor(hex: $0) }
        let isDark: Bool = {
            if let t = (root["type"] as? String)?.lowercased() { return t != "light" && t != "hc-light" }
            if let h = uiThemeHint?.lowercased() { return h != "vs" && h != "hc-light" && h != "light" }
            return rawEditorBG.map { luminance($0) < 0.5 } ?? true
        }()
        let base = isDark ? AppColorTheme.oneDarkPro : lightFallback(name: name)
        let editorBG = rawEditorBG ?? base.cardBackground
        let sidebarBG = firstColor(["sideBar.background", "activityBar.background", "titleBar.activeBackground", "editor.background"], base.windowBackground)
        let editorFG = c("editor.foreground", base.primaryText)
        let accent = firstColor(["focusBorder", "button.background", "activityBarBadge.background", "textLink.foreground"], base.accentColor)
        let elevatedBG = firstColor(["editorWidget.background", "sideBarSectionHeader.background", "tab.activeBackground", "titleBar.inactiveBackground"], sidebarBG)
        let secondaryFG = firstColor(["descriptionForeground", "sideBar.foreground", "tab.inactiveForeground"], base.secondaryText)
        let selectionBG = firstColor(["list.activeSelectionBackground", "editor.selectionBackground", "list.focusBackground"], base.selectionBackground)
        let border = firstColor(["panel.border", "sideBar.border", "editorGroup.border", "contrastBorder"], base.borderColor)
        var syntax = base.syntax
        syntax.plain = editorFG
        if let tokens = root["tokenColors"] as? [[String: Any]] {
            applyTokenColors(tokens, to: &syntax)
        }
        return AppColorTheme(
            id: "vscode.\(slug(name))", name: name, source: .vscode, isDark: isDark,
            windowBackground: sidebarBG, cardBackground: editorBG, elevatedBackground: elevatedBG,
            primaryText: editorFG, secondaryText: secondaryFG,
            accentColor: accent, selectionBackground: selectionBG,
            borderColor: border,
            fileColors: fileColors(from: colors, fg: editorFG, base: base.fileColors),
            syntax: syntax,
            terminal: ThemeTerminalColors(background: c("terminal.background", editorBG), foreground: c("terminal.foreground", editorFG))
        )
    }

    private static func importITerm2Scheme(_ custom: [String: Any], name: String) -> AppColorTheme {
        let base = AppColorTheme.oneDarkPro
        func c(_ key: String, _ fallback: RGBAColor) -> RGBAColor {
            (custom[key] as? String).flatMap { RGBAColor(hex: $0) } ?? fallback
        }
        let bg = c("terminal.background", base.terminal.background)
        let fg = c("terminal.foreground", base.terminal.foreground)
        let blue = c("terminal.ansiBlue", base.fileColors.directory)
        let green = c("terminal.ansiGreen", base.fileColors.executable)
        let magenta = c("terminal.ansiMagenta", base.fileColors.archive)
        let yellow = c("terminal.ansiYellow", base.syntax.type)
        let cyan = c("terminal.ansiCyan", base.fileColors.symlink)
        let isDark = luminance(bg) < 0.5
        return AppColorTheme(
            id: "iterm2.\(slug(name))", name: name, source: .iterm2, isDark: isDark,
            windowBackground: bg, cardBackground: bg, elevatedBackground: c("terminal.selectionBackground", base.elevatedBackground),
            primaryText: fg, secondaryText: c("terminal.ansiBrightBlack", base.secondaryText),
            accentColor: blue, selectionBackground: c("terminal.selectionBackground", base.selectionBackground),
            borderColor: c("terminal.ansiBrightBlack", base.borderColor),
            fileColors: ThemeFileColors(directory: blue, symlink: cyan, archive: magenta, media: yellow, executable: green, hidden: base.fileColors.hidden, regular: fg),
            syntax: ThemeSyntaxColors(keyword: magenta, string: green, comment: base.syntax.comment, number: yellow, type: blue, plain: fg),
            terminal: ThemeTerminalColors(background: bg, foreground: fg)
        )
    }

    private static func importJetBrainsTheme(_ root: [String: Any], fallbackName: String) -> AppColorTheme {
        let name = (root["name"] as? String) ?? fallbackName
        let ui = root["ui"] as? [String: Any] ?? [:]
        let colors = root["colors"] as? [String: Any] ?? [:]
        func rawColor(_ key: String) -> RGBAColor? {
            if let s = colors[key] as? String, let parsed = RGBAColor(hex: s) { return parsed }
            if let s = ui[key] as? String, let parsed = RGBAColor(hex: s) { return parsed }
            return nil
        }
        let rawBG = (ui["*"] as? [String: Any])?["background"].flatMap { ($0 as? String).flatMap(RGBAColor.init(hex:)) } ?? rawColor("window")
        let isDark = (root["dark"] as? Bool) ?? (rawBG.map { luminance($0) < 0.5 } ?? true)
        let base = isDark ? AppColorTheme.macComanderDarkGraphite : lightFallback(name: name)
        func c(_ key: String, _ fallback: RGBAColor) -> RGBAColor { rawColor(key) ?? fallback }
        let bg = rawBG ?? base.cardBackground
        let fg = (ui["*"] as? [String: Any])?["foreground"].flatMap { ($0 as? String).flatMap(RGBAColor.init(hex:)) } ?? c("foreground", base.primaryText)
        let sel = (ui["*"] as? [String: Any])?["selectionBackground"].flatMap { ($0 as? String).flatMap(RGBAColor.init(hex:)) } ?? base.selectionBackground
        return AppColorTheme(
            id: "jetbrains.\(slug(name))", name: name, source: .jetbrains, isDark: isDark,
            windowBackground: bg, cardBackground: bg, elevatedBackground: c("panel", base.elevatedBackground),
            primaryText: fg, secondaryText: base.secondaryText, accentColor: c("accent", base.accentColor),
            selectionBackground: sel, borderColor: c("border", base.borderColor),
            fileColors: base.fileColors, syntax: base.syntax,
            terminal: ThemeTerminalColors(background: bg, foreground: fg)
        )
    }

    private static func importIntelliJXML(data: Data, fallbackName: String) throws -> AppColorTheme {
        let delegate = IntelliJXMLDelegate(fallbackName: fallbackName)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw ThemeImportError.invalidXML(parser.parserError?.localizedDescription ?? fallbackName)
        }
        let bg = delegate.colors["CONSOLE_BACKGROUND_KEY"] ?? delegate.colors["GUTTER_BACKGROUND"] ?? AppColorTheme.macComanderDarkGraphite.cardBackground
        let fg = delegate.colors["LINE_NUMBERS_COLOR"] ?? AppColorTheme.macComanderDarkGraphite.primaryText
        let isDark = luminance(bg) < 0.5
        let base = isDark ? AppColorTheme.macComanderDarkGraphite : lightFallback(name: delegate.schemeName)
        let syntax = ThemeSyntaxColors(
            keyword: delegate.attrColors["DEFAULT_KEYWORD"] ?? base.syntax.keyword,
            string: delegate.attrColors["DEFAULT_STRING"] ?? base.syntax.string,
            comment: delegate.attrColors["DEFAULT_LINE_COMMENT"] ?? base.syntax.comment,
            number: delegate.attrColors["DEFAULT_NUMBER"] ?? base.syntax.number,
            type: delegate.attrColors["DEFAULT_CLASS_NAME"] ?? base.syntax.type,
            plain: fg
        )
        return AppColorTheme(
            id: "xml.\(slug(delegate.schemeName))", name: delegate.schemeName, source: .xml, isDark: isDark,
            windowBackground: bg, cardBackground: bg, elevatedBackground: base.elevatedBackground,
            primaryText: fg, secondaryText: base.secondaryText,
            accentColor: delegate.colors["CARET_COLOR"] ?? base.accentColor,
            selectionBackground: delegate.colors["SELECTION_BACKGROUND"] ?? base.selectionBackground,
            borderColor: base.borderColor, fileColors: base.fileColors, syntax: syntax,
            terminal: ThemeTerminalColors(background: bg, foreground: fg)
        )
    }

    private static func applyTokenColors(_ tokens: [[String: Any]], to syntax: inout ThemeSyntaxColors) {
        for token in tokens {
            guard let settings = token["settings"] as? [String: Any],
                  let fgHex = settings["foreground"] as? String,
                  let color = RGBAColor(hex: fgHex) else { continue }
            let scopes: [String] = (token["scope"] as? [String]) ?? ((token["scope"] as? String).map { [$0] } ?? [])
            for scope in scopes.map({ $0.lowercased() }) {
                if scope.contains("comment") { syntax.comment = color }
                else if scope.contains("string") { syntax.string = color }
                else if scope.contains("keyword") { syntax.keyword = color }
                else if scope.contains("constant.numeric") { syntax.number = color }
                else if scope.contains("entity.name.type") { syntax.type = color }
            }
        }
    }

    private static func fileColors(from c: [String: Any], fg: RGBAColor, base: ThemeFileColors) -> ThemeFileColors {
        ThemeFileColors(
            directory: (c["terminal.ansiBlue"] as? String).flatMap(RGBAColor.init(hex:)) ?? base.directory,
            symlink: (c["terminal.ansiCyan"] as? String).flatMap(RGBAColor.init(hex:)) ?? base.symlink,
            archive: (c["terminal.ansiMagenta"] as? String).flatMap(RGBAColor.init(hex:)) ?? base.archive,
            media: (c["terminal.ansiYellow"] as? String).flatMap(RGBAColor.init(hex:)) ?? base.media,
            executable: (c["terminal.ansiGreen"] as? String).flatMap(RGBAColor.init(hex:)) ?? base.executable,
            hidden: base.hidden, regular: fg
        )
    }

    private static func lightFallback(name: String) -> AppColorTheme {
        AppColorTheme(
            id: "light.\(slug(name))", name: name, source: .builtin, isDark: false,
            windowBackground: RGBAColor(hex: "#F5F6F8")!, cardBackground: RGBAColor(hex: "#FFFFFF")!,
            elevatedBackground: RGBAColor(hex: "#EBEEF2")!, primaryText: RGBAColor(hex: "#1F2328")!,
            secondaryText: RGBAColor(hex: "#59636E")!, accentColor: RGBAColor(hex: "#0969DA")!,
            selectionBackground: RGBAColor(hex: "#0969DA26")!, borderColor: RGBAColor(hex: "#D0D7DE")!,
            fileColors: ThemeFileColors(
                directory: RGBAColor(hex: "#0550AE")!, symlink: RGBAColor(hex: "#1B7C83")!,
                archive: RGBAColor(hex: "#8250DF")!, media: RGBAColor(hex: "#BC4C00")!,
                executable: RGBAColor(hex: "#116329")!, hidden: RGBAColor(hex: "#6E7781")!,
                regular: RGBAColor(hex: "#1F2328")!
            ),
            syntax: ThemeSyntaxColors(
                keyword: RGBAColor(hex: "#CF222E")!, string: RGBAColor(hex: "#0A3069")!,
                comment: RGBAColor(hex: "#6E7781")!, number: RGBAColor(hex: "#0550AE")!,
                type: RGBAColor(hex: "#953800")!, plain: RGBAColor(hex: "#1F2328")!
            ),
            terminal: ThemeTerminalColors(background: RGBAColor(hex: "#FFFFFF")!, foreground: RGBAColor(hex: "#1F2328")!)
        )
    }

    private static func luminance(_ c: RGBAColor) -> Double { 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue }
    private static func slug(_ s: String) -> String { s.lowercased().replacingOccurrences(of: " ", with: "-") }
}

private final class IntelliJXMLDelegate: NSObject, XMLParserDelegate {
    var schemeName: String
    var colors: [String: RGBAColor] = [:]
    var attrColors: [String: RGBAColor] = [:]
    private var inColors = false, currentAttr: String?
    init(fallbackName: String) { self.schemeName = fallbackName }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "scheme", let n = attributes["name"], !n.isEmpty { schemeName = n }
        else if name == "colors" { inColors = true }
        else if name == "option", inColors, let key = attributes["name"], let val = attributes["value"], let c = RGBAColor(hex: val) { colors[key] = c }
        else if name == "option", !inColors, let key = attributes["name"] {
            if key == "FOREGROUND", let attr = currentAttr, let val = attributes["value"], let c = RGBAColor(hex: val) { attrColors[attr] = c }
            else if key.hasPrefix("DEFAULT_") { currentAttr = key }
        }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "colors" { inColors = false }
        else if name == "value" { currentAttr = nil }
    }
}
