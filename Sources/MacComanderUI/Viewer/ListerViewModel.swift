import AppKit
import CoreModels
import Foundation
import ViewerEngine

/// Результат фонового чтения и подготовки окна просмотрщика Lister.
private struct ListerWindowResult: Sendable {
    let text: String
    let highlighted: AttributedString
    let hexLines: [HexLine]
    let nextOffset: Int
}

/// Модель состояния встроенного просмотрщика Lister (`F3` / `Quick View`).
@MainActor
public final class ListerViewModel: ObservableObject {
    public static let defaultWindowSize = 64 * 1024

    @Published public private(set) var fileURL: URL?
    @Published public private(set) var fileSize: Int = 0
    @Published public var mode: ViewerContentMode = .text
    @Published public var language: SyntaxLanguage = .plain
    @Published public var encoding: ViewerTextEncoding = .utf8
    @Published public var wordWrap: Bool = true
    @Published public var windowOffset: Int = 0
    @Published public private(set) var currentWindowNextOffset: Int = 0
    @Published public private(set) var displayedText: String = ""
    @Published public private(set) var highlightedText: NSAttributedString = NSAttributedString(string: "")
    @Published public private(set) var hexLines: [HexLine] = []
    @Published public var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue {
                lastMatchRange = nil
            }
        }
    }
    @Published public var searchStatus: String = ""
    @Published public var errorMessage: String?
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var isRefreshingWindow: Bool = false
    @Published public private(set) var lastMatchRange: Range<Int>?

    private var reader: MappedFileReader?
    private var openTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var pageHistory: [Int] = []
    private let detector = ViewerModeDetector()
    private let hexFormatter = HexFormatter()
    private let highlighter = SyntaxHighlighter()
    public var syntaxPalette: ThemeSyntaxColors?

    public init() {}

    public var canGoPreviousPage: Bool {
        !pageHistory.isEmpty || windowOffset > 0
    }

    public var canGoNextPage: Bool {
        currentWindowNextOffset > windowOffset && currentWindowNextOffset < fileSize
    }

    /// Открывает файл через `MappedFileReader` в фоне без загрузки всего файла в ОЗУ.
    public func open(url: URL, isDarkMode: Bool) {
        close()
        let normalized = url.standardizedFileURL
        fileURL = normalized
        isLoading = true
        errorMessage = nil
        searchStatus = ""

        openTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try MappedFileReader(url: normalized)
            }
            do {
                let opened = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled, let self else { return }
                self.reader = opened
                self.fileSize = opened.byteCount
                self.windowOffset = 0
                self.currentWindowNextOffset = 0
                self.pageHistory.removeAll()
                let sample = opened.readBytes(offset: 0, length: 4096)
                self.language = self.detector.detectLanguage(for: normalized)
                self.mode = self.detector.detectMode(for: normalized, sampleBytes: sample)
                await self.refreshWindowAsync(isDarkMode: isDarkMode)
                self.isLoading = false
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func close() {
        openTask?.cancel()
        refreshTask?.cancel()
        searchTask?.cancel()
        openTask = nil
        refreshTask = nil
        searchTask = nil
        reader = nil
        fileSize = 0
        windowOffset = 0
        currentWindowNextOffset = 0
        pageHistory.removeAll()
        lastMatchRange = nil
        displayedText = ""
        highlightedText = NSAttributedString(string: "")
        hexLines = []
        searchStatus = ""
        errorMessage = nil
        isLoading = false
        isRefreshingWindow = false
    }

    public func setMode(_ newMode: ViewerContentMode, isDarkMode: Bool) {
        mode = newMode
        refreshWindow(isDarkMode: isDarkMode)
    }

    public func setEncoding(_ newEncoding: ViewerTextEncoding, isDarkMode: Bool) {
        encoding = newEncoding
        lastMatchRange = nil
        windowOffset = 0
        pageHistory.removeAll()
        refreshWindow(isDarkMode: isDarkMode)
    }

    public func nextPage(isDarkMode: Bool) {
        guard canGoNextPage else { return }
        pageHistory.append(windowOffset)
        windowOffset = currentWindowNextOffset
        lastMatchRange = nil
        refreshWindow(isDarkMode: isDarkMode)
    }

    public func previousPage(isDarkMode: Bool) {
        if let prev = pageHistory.popLast() {
            windowOffset = prev
        } else {
            windowOffset = max(0, windowOffset - Self.defaultWindowSize)
        }
        lastMatchRange = nil
        refreshWindow(isDarkMode: isDarkMode)
    }

    public func goToStart(isDarkMode: Bool) {
        pageHistory.removeAll()
        windowOffset = 0
        lastMatchRange = nil
        refreshWindow(isDarkMode: isDarkMode)
    }

    public func refreshWindow(isDarkMode: Bool) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            await self?.refreshWindowAsync(isDarkMode: isDarkMode)
        }
    }

    /// Фоновое чтение окна, Hex-форматирование и подсветка синтаксиса.
    public func refreshWindowAsync(isDarkMode: Bool) async {
        guard let reader else { return }
        let offset = windowOffset
        let currentMode = mode
        let currentEncoding = encoding
        let currentLanguage = language
        let formatter = hexFormatter
        let hl = highlighter
        let palette = syntaxPalette
        let pageSize = Self.defaultWindowSize

        isRefreshingWindow = true
        let work = Task.detached(priority: .userInitiated) { () -> ListerWindowResult in
            switch currentMode {
            case .hex:
                let lines = formatter.formatLines(from: reader, startOffset: offset, length: pageSize)
                let next = min(offset + pageSize, reader.byteCount)
                return ListerWindowResult(text: "", highlighted: AttributedString(""), hexLines: lines, nextOffset: next)
            case .text, .code:
                let window = reader.readDecodedWindow(offset: offset, maxBytes: pageSize, encoding: currentEncoding)
                let lang: SyntaxLanguage = currentMode == .code ? currentLanguage : .plain
                let attr = hl.highlight(window.text, language: lang, isDarkMode: isDarkMode, palette: palette)
                return ListerWindowResult(text: window.text, highlighted: attr, hexLines: [], nextOffset: window.nextOffset)
            case .image, .pdf, .media:
                return ListerWindowResult(text: "", highlighted: AttributedString(""), hexLines: [], nextOffset: offset)
            }
        }
        let result = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled else { return }
        currentWindowNextOffset = result.nextOffset
        hexLines = result.hexLines
        displayedText = result.text
        highlightedText = NSAttributedString(result.highlighted)
        isRefreshingWindow = false
    }

    /// Ищет следующее вхождение начиная после прошлого совпадения `lastMatchRange`.
    public func findNext(isDarkMode: Bool) {
        guard let reader else { return }
        let query = searchQuery
        guard !query.isEmpty else {
            searchStatus = ""
            lastMatchRange = nil
            return
        }
        if encoding != .utf8 {
            let enc: String.Encoding = encoding == .windows1251 ? .windowsCP1251 : .ascii
            if query.data(using: enc) == nil {
                searchStatus = L10n.f("viewer.unrepresentable", "Текст не представим в %@", encoding.displayName)
                return
            }
        }

        searchTask?.cancel()
        let rawStart: Int
        if let prev = lastMatchRange {
            rawStart = min(prev.lowerBound + 1, reader.byteCount)
        } else {
            rawStart = min(windowOffset, max(0, reader.byteCount - 1))
        }
        let startOffset = encoding == .utf8 ? Self.alignUTF8Start(rawStart, in: reader) : rawStart
        let currentEncoding = encoding
        searchStatus = L10n.t("viewer.searching", "Поиск...")

        searchTask = Task { [weak self] in
            do {
                let range = try await reader.findNext(
                    query: query,
                    fromOffset: startOffset,
                    encoding: currentEncoding,
                    caseSensitive: false
                )
                guard !Task.isCancelled, let self else { return }
                if let range {
                    self.lastMatchRange = range
                    let jumpOffset = max(0, range.lowerBound - 128)
                    self.windowOffset = currentEncoding == .utf8 ? Self.alignUTF8Start(jumpOffset, in: reader) : jumpOffset
                    await self.refreshWindowAsync(isDarkMode: isDarkMode)
                    self.searchStatus = String(format: L10n.t("viewer.found_at", "Найдено: 0x%08X"), range.lowerBound)
                } else {
                    self.lastMatchRange = nil
                    self.searchStatus = L10n.t("viewer.no_more_matches", "Больше совпадений не найдено")
                }
            } catch is CancellationError {
                return
            } catch {
                self?.searchStatus = error.localizedDescription
            }
        }
    }

    /// Сдвигает произвольное смещение вперёд, пропуская UTF-8 continuation-байты `10xxxxxx`.
    private static func alignUTF8Start(_ offset: Int, in reader: MappedFileReader) -> Int {
        guard offset > 0, offset < reader.byteCount else { return max(0, offset) }
        let probe = reader.readBytes(offset: offset, length: 4)
        var skip = 0
        for byte in probe {
            if (byte & 0b1100_0000) == 0b1000_0000 && skip < 3 {
                skip += 1
            } else {
                break
            }
        }
        return min(offset + skip, reader.byteCount)
    }
}
