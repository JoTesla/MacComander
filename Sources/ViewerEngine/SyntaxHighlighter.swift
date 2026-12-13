import AppKit
import CoreModels
import Foundation

/// Режим отображения файла во встроенном просмотрщике Lister.
public enum ViewerContentMode: String, CaseIterable, Codable, Sendable {
    case text
    case code
    case hex
    case image
    case pdf
    case media
}

/// Поддерживаемые языки подсветки синтаксиса.
public enum SyntaxLanguage: String, CaseIterable, Codable, Sendable {
    case json
    case yaml
    case swift
    case python
    case xml
    case markdown
    case plain
}

/// Детектор режима отображения и языка по расширению и заголовку файла.
public struct ViewerModeDetector: Sendable {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "tiff", "heic", "bmp", "svg"]
    private static let mediaExtensions: Set<String> = ["mp4", "mov", "mkv", "avi", "m4v", "mp3", "flac", "wav", "m4a", "aac"]

    public init() {}

    public func detectLanguage(for url: URL) -> SyntaxLanguage {
        switch url.pathExtension.lowercased() {
        case "json": return .json
        case "yaml", "yml": return .yaml
        case "swift": return .swift
        case "py": return .python
        case "xml", "plist", "html", "xhtml": return .xml
        case "md", "markdown": return .markdown
        default: return .plain
        }
    }

    public func detectMode(for url: URL, sampleBytes: Data = Data()) -> ViewerContentMode {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if Self.imageExtensions.contains(ext) { return .image }
        if Self.mediaExtensions.contains(ext) { return .media }
        if detectLanguage(for: url) != .plain { return .code }

        if !sampleBytes.isEmpty && sampleBytes.prefix(4096).contains(0) {
            return .hex
        }
        return .text
    }
}

/// Легковесный токенизатор и подсветчик синтаксиса для Light/Dark тем macOS.
public struct SyntaxHighlighter: Sendable {
    public let maxHighlightCharacters: Int

    public init(maxHighlightCharacters: Int = 64_000) {
        self.maxHighlightCharacters = maxHighlightCharacters
    }

    public func highlight(
        _ source: String,
        language: SyntaxLanguage,
        isDarkMode: Bool,
        palette: ThemeSyntaxColors? = nil
    ) -> AttributedString {
        let nsText = NSAttributedString(
            attributedString: highlightNSAttributed(source, language: language, isDarkMode: isDarkMode, palette: palette)
        )
        return AttributedString(nsText)
    }

    public func highlightNSAttributed(
        _ source: String,
        language: SyntaxLanguage,
        isDarkMode: Bool,
        palette: ThemeSyntaxColors? = nil
    ) -> NSAttributedString {
        func ns(_ c: RGBAColor) -> NSColor { NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha) }
        let baseColor = palette.map { ns($0.plain) } ?? (isDarkMode
            ? NSColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1.0)
            : NSColor(srgbRed: 0.14, green: 0.16, blue: 0.20, alpha: 1.0))
        let keywordColor = palette.map { ns($0.keyword) } ?? (isDarkMode
            ? NSColor(srgbRed: 0.99, green: 0.44, blue: 0.64, alpha: 1.0)
            : NSColor(srgbRed: 0.62, green: 0.12, blue: 0.45, alpha: 1.0))
        let stringColor = palette.map { ns($0.string) } ?? (isDarkMode
            ? NSColor(srgbRed: 0.99, green: 0.56, blue: 0.36, alpha: 1.0)
            : NSColor(srgbRed: 0.76, green: 0.15, blue: 0.10, alpha: 1.0))
        let commentColor = palette.map { ns($0.comment) } ?? (isDarkMode
            ? NSColor(srgbRed: 0.52, green: 0.60, blue: 0.66, alpha: 1.0)
            : NSColor(srgbRed: 0.40, green: 0.46, blue: 0.52, alpha: 1.0))
        let numberColor = palette.map { ns($0.number) } ?? (isDarkMode
            ? NSColor(srgbRed: 0.54, green: 0.80, blue: 0.99, alpha: 1.0)
            : NSColor(srgbRed: 0.10, green: 0.32, blue: 0.72, alpha: 1.0))
        let keyColor = palette.map { ns($0.type) } ?? (isDarkMode
            ? NSColor(srgbRed: 0.45, green: 0.84, blue: 0.76, alpha: 1.0)
            : NSColor(srgbRed: 0.06, green: 0.46, blue: 0.44, alpha: 1.0))

        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let result = NSMutableAttributedString(
            string: source,
            attributes: [.foregroundColor: baseColor, .font: font]
        )

        guard language != .plain else { return result }
        let limitedLength = min((source as NSString).length, maxHighlightCharacters)
        let range = NSRange(location: 0, length: limitedLength)

        func apply(_ pattern: String, options: NSRegularExpression.Options = [], color: NSColor) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for match in regex.matches(in: source, options: [], range: range) {
                result.addAttribute(.foregroundColor, value: color, range: match.range)
            }
        }

        switch language {
        case .json:
            apply(#"\b-?\d+(\.\d+)?\b"#, color: numberColor)
            apply(#"\b(true|false|null)\b"#, color: keywordColor)
            apply(#""([^"\\]|\\.)*""#, color: stringColor)
            apply(#""([^"\\]|\\.)*"(?=\s*:)"#, color: keyColor)
        case .yaml:
            apply(#"^\s*[A-Za-z0-9_.-]+(?=\s*:)"#, options: [.anchorsMatchLines], color: keyColor)
            apply(#"\b-?\d+(\.\d+)?\b"#, color: numberColor)
            apply(#"\b(true|false|null|yes|no)\b"#, options: [.caseInsensitive], color: keywordColor)
            apply(#""([^"\\]|\\.)*"|'[^']*'"#, color: stringColor)
            apply(#"#.*$"#, options: [.anchorsMatchLines], color: commentColor)
        case .swift:
            apply(#"\b\d+(\.\d+)?\b"#, color: numberColor)
            apply(#"\b(import|struct|class|enum|actor|protocol|func|let|var|return|if|else|guard|switch|case|for|while|in|try|catch|throw|throws|async|await|public|private|internal|final|static|Sendable|MainActor)\b"#, color: keywordColor)
            apply(#""([^"\\]|\\.)*""#, color: stringColor)
            apply(#"//.*$"#, options: [.anchorsMatchLines], color: commentColor)
        case .python:
            apply(#"\b\d+(\.\d+)?\b"#, color: numberColor)
            apply(#"\b(import|from|def|class|return|if|elif|else|for|while|in|try|except|finally|with|as|True|False|None|async|await|lambda|pass)\b"#, color: keywordColor)
            apply(#""([^"\\]|\\.)*"|'([^'\\]|\\.)*'"#, color: stringColor)
            apply(#"#.*$"#, options: [.anchorsMatchLines], color: commentColor)
        case .xml:
            apply(#"</?[A-Za-z0-9_:-]+(?:\s|>|/>)"#, color: keyColor)
            apply(#""([^"\\]|\\.)*""#, color: stringColor)
            apply(#"<!--[\s\S]*?-->"#, color: commentColor)
        case .markdown:
            apply(#"^#{1,6}\s+.*$"#, options: [.anchorsMatchLines], color: keywordColor)
            apply(#"`[^`]+`"#, color: keyColor)
            apply(#"\*\*[^*]+\*\*"#, color: numberColor)
            apply(#"\[[^\]]+\]\([^)]+\)"#, color: stringColor)
        case .plain:
            break
        }

        return result
    }
}
