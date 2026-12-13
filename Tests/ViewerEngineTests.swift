import AppKit
import Foundation
import Testing
@testable import ViewerEngine

@Suite("ViewerEngine Tests")
struct ViewerEngineTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderViewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("MappedFileReader безопасно открывает пустой файл 0 байт без mmap")
    func emptyFileSafety() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let emptyURL = root.appendingPathComponent("empty.txt")
        try Data().write(to: emptyURL)

        let reader = try MappedFileReader(url: emptyURL)
        #expect(reader.byteCount == 0)
        #expect(reader.readBytes(offset: 0, length: 64).isEmpty)
        let window = reader.readDecodedWindow(offset: 0, maxBytes: 64, encoding: .utf8)
        #expect(window.text.isEmpty)
        #expect(window.nextOffset == 0)
    }

    @Test("MappedFileReader: окна UTF-8 на границе многобайтового символа, CP1251, ASCII и findNext")
    func mappedReaderWindowAndSearch() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // "A" (1 байт) + "П" (2 байта) + "р" (2 байта) + "ивет" (8 байт) = 13 байт
        let utf8URL = root.appendingPathComponent("utf8.txt")
        try Data("AПривет".utf8).write(to: utf8URL)

        let utf8Reader = try MappedFileReader(url: utf8URL)
        // maxBytes = 2 разрежет символ 'П' (байты 1 и 2), ридер должен откатить nextOffset до 1.
        let firstWindow = utf8Reader.readDecodedWindow(offset: 0, maxBytes: 2, encoding: .utf8)
        #expect(firstWindow.text == "A")
        #expect(firstWindow.nextOffset == 1)

        let restWindow = utf8Reader.readDecodedWindow(offset: firstWindow.nextOffset, maxBytes: 64, encoding: .utf8)
        #expect(restWindow.text == "Привет")
        #expect(restWindow.nextOffset == utf8Reader.byteCount)

        let found = try await utf8Reader.findNext(query: "привет", fromOffset: 0, encoding: .utf8, caseSensitive: false)
        #expect(found != nil)

        // Windows-1251
        let cpURL = root.appendingPathComponent("cp1251.txt")
        let cpData = try #require("Тест кодировки".data(using: .windowsCP1251))
        try cpData.write(to: cpURL)
        let cpReader = try MappedFileReader(url: cpURL)
        let cpWindow = cpReader.readDecodedWindow(offset: 0, maxBytes: 64, encoding: .windows1251)
        #expect(cpWindow.text == "Тест кодировки")

        // ASCII замена не-ASCII байтов на '.' (1 байт = 1 символ)
        let asciiWindow = utf8Reader.readDecodedWindow(offset: 0, maxBytes: 64, encoding: .ascii)
        #expect(asciiWindow.text.count == utf8Reader.byteCount)
        #expect(asciiWindow.text.hasPrefix("A"))
        #expect(asciiWindow.text.contains("."))
    }

    @Test("findNext возвращает точные байтовые Range на файле >300 КБ (UTF-8 с битыми байтами и CP1251 с 0x98)")
    func findNextExactOffsetsLargeFiles() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // UTF-8 файл > 300 КБ с невалидными байтами и кириллицей после границы 128 КБ.
        let utf8URL = root.appendingPathComponent("large_utf8.txt")
        var utf8Data = Data(repeating: 0x41, count: 128 * 1024 - 1)
        utf8Data.append(contentsOf: [0xD0, 0x9F]) // 'П' ровно через границу 128 КБ
        utf8Data.append(contentsOf: [0xFF, 0xFE, 0x80]) // битые байты UTF-8 перед совпадением
        utf8Data.append(Data(repeating: 0x42, count: 180 * 1024))
        let targetUTF8 = "ПриветМИР_2026"
        let expectedUTF8Start = utf8Data.count
        let targetUTF8Bytes = Data(targetUTF8.utf8)
        utf8Data.append(targetUTF8Bytes)
        utf8Data.append(Data(repeating: 0x43, count: 1024))
        try utf8Data.write(to: utf8URL)

        let utf8Reader = try MappedFileReader(url: utf8URL)
        let foundUTF8 = try #require(
            await utf8Reader.findNext(query: "приветмир_2026", fromOffset: 0, encoding: .utf8, caseSensitive: false)
        )
        #expect(foundUTF8.lowerBound == expectedUTF8Start)
        #expect(foundUTF8.count == targetUTF8Bytes.count)
        #expect(utf8Reader.readBytes(offset: foundUTF8.lowerBound, length: foundUTF8.count) == targetUTF8Bytes)

        // Windows-1251 файл > 300 КБ с неопределённым байтом 0x98 перед совпадением.
        let cpURL = root.appendingPathComponent("large_cp1251.txt")
        var cpData = Data(repeating: 0x20, count: 140 * 1024)
        cpData.append(0x98)
        cpData.append(Data(repeating: 0x41, count: 170 * 1024))
        let targetCP = "ОтчётЁЖИК"
        let targetCPBytes = try #require(targetCP.data(using: .windowsCP1251))
        let expectedCPStart = cpData.count
        cpData.append(targetCPBytes)
        try cpData.write(to: cpURL)

        let cpReader = try MappedFileReader(url: cpURL)
        let foundCP = try #require(
            await cpReader.findNext(query: "отчётёжик", fromOffset: 0, encoding: .windows1251, caseSensitive: false)
        )
        #expect(foundCP.lowerBound == expectedCPStart)
        #expect(foundCP.count == targetCPBytes.count)
        #expect(cpReader.readBytes(offset: foundCP.lowerBound, length: foundCP.count) == targetCPBytes)

        // Однобайтовое декодирование CP1251 с байтом 0x98 не падает на UTF-8 fallback.
        let cpDecoded = cpReader.readDecodedWindow(offset: 140 * 1024, maxBytes: 4, encoding: .windows1251)
        #expect(cpDecoded.text.first == ".")
        #expect(cpDecoded.text.count == 4)
    }

    @Test("HexFormatter: точный формат смещений, групп по 8 байт, неполной строки и ASCII")
    func hexFormatterOutput() {
        let formatter = HexFormatter()
        let bytes = Array("0123456789ABCDEF\n!".utf8)
        let data = Data(bytes)
        let lines = formatter.formatLines(data: data, baseOffset: 0x0000_0000)

        #expect(lines.count == 2)
        #expect(formatter.totalLineCount(forByteCount: bytes.count) == 2)
        #expect(lines[0].offsetString == "00000000")
        #expect(lines[0].asciiColumn == "0123456789ABCDEF")
        #expect(lines[0].hexColumns == "30 31 32 33 34 35 36 37  38 39 41 42 43 44 45 46")
        #expect(lines[1].offsetString == "00000010")
        #expect(lines[1].asciiColumn == ".!")
        #expect(lines[1].hexColumns == "0A 21")
    }

    @Test("ViewerModeDetector и SyntaxHighlighter для 6 языков и бинарных файлов")
    func modeDetectionAndSyntaxHighlighting() {
        let detector = ViewerModeDetector()
        #expect(detector.detectMode(for: URL(fileURLWithPath: "/a/pic.png")) == .image)
        #expect(detector.detectMode(for: URL(fileURLWithPath: "/a/doc.pdf")) == .pdf)
        #expect(detector.detectMode(for: URL(fileURLWithPath: "/a/clip.mp4")) == .media)
        #expect(detector.detectMode(for: URL(fileURLWithPath: "/a/main.swift")) == .code)
        #expect(detector.detectMode(for: URL(fileURLWithPath: "/a/raw.bin"), sampleBytes: Data([0x41, 0x00, 0x42])) == .hex)

        let highlighter = SyntaxHighlighter()
        let samples: [(SyntaxLanguage, String)] = [
            (.json, #"{"key": 42, "ok": true}"#),
            (.yaml, "name: maccommander # comment\nport: 22"),
            (.swift, "struct Demo { let x = 1 // note\n}"),
            (.python, "def run(): return True # ok"),
            (.xml, "<root><!-- c --><item name=\"a\"/></root>"),
            (.markdown, "# Title\nUse `code` and **bold**")
        ]

        for (lang, text) in samples {
            let light = highlighter.highlightNSAttributed(text, language: lang, isDarkMode: false)
            let dark = highlighter.highlightNSAttributed(text, language: lang, isDarkMode: true)
            #expect(light.length == (text as NSString).length)
            #expect(dark.length == (text as NSString).length)

            var uniqueLightColors = Set<NSColor>()
            light.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: light.length)) { value, _, _ in
                if let color = value as? NSColor {
                    uniqueLightColors.insert(color)
                }
            }
            #expect(uniqueLightColors.count >= 2)
        }
    }
}
