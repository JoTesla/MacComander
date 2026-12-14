import Foundation
import SwiftUI

/// Цвет терминала из SGR-последовательностей (базовые 16, 256-цвет, RGB).
public enum TerminalColor: Sendable, Equatable {
    case ansi(UInt8)
    case indexed(UInt8)
    case rgb(UInt8, UInt8, UInt8)

    public func swiftUIColor(isDarkMode: Bool) -> Color {
        switch self {
        case .ansi(let index): return Self.ansiColor(index, isDarkMode: isDarkMode)
        case .indexed(let index):
            if index < 16 { return Self.ansiColor(index, isDarkMode: isDarkMode) }
            if index < 232 {
                let n = Int(index) - 16
                let lv: [Double] = [0, 95, 135, 175, 215, 255]
                return Color(.sRGB, red: lv[n / 36] / 255, green: lv[(n % 36) / 6] / 255, blue: lv[n % 6] / 255)
            }
            let g = Double(8 + (Int(index) - 232) * 10) / 255
            return Color(.sRGB, red: g, green: g, blue: g)
        case .rgb(let r, let g, let b):
            return Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
        }
    }

    private static func ansiColor(_ index: UInt8, isDarkMode: Bool) -> Color {
        let dark: [(Double, Double, Double)] = [
            (0.18, 0.20, 0.24), (0.85, 0.30, 0.30), (0.35, 0.78, 0.42), (0.90, 0.75, 0.30),
            (0.36, 0.62, 0.96), (0.78, 0.46, 0.88), (0.30, 0.78, 0.82), (0.82, 0.84, 0.86),
            (0.42, 0.45, 0.50), (0.98, 0.42, 0.42), (0.48, 0.90, 0.54), (0.98, 0.86, 0.44),
            (0.50, 0.74, 1.00), (0.88, 0.60, 0.96), (0.46, 0.88, 0.92), (0.96, 0.97, 0.98)
        ]
        let light: [(Double, Double, Double)] = [
            (0.10, 0.12, 0.15), (0.72, 0.12, 0.12), (0.10, 0.52, 0.20), (0.62, 0.45, 0.00),
            (0.12, 0.38, 0.82), (0.58, 0.18, 0.68), (0.04, 0.50, 0.56), (0.55, 0.57, 0.60),
            (0.32, 0.34, 0.38), (0.85, 0.20, 0.20), (0.16, 0.64, 0.28), (0.74, 0.55, 0.05),
            (0.20, 0.48, 0.92), (0.70, 0.28, 0.80), (0.08, 0.62, 0.68), (0.20, 0.22, 0.25)
        ]
        let c = (isDarkMode ? dark : light)[Int(index) % 16]
        return Color(.sRGB, red: c.0, green: c.1, blue: c.2)
    }
}

/// Атрибуты стиля символа терминала.
public struct TerminalStyle: Sendable, Equatable {
    public var foreground: TerminalColor?
    public var background: TerminalColor?
    public var isBold = false, isDim = false, isItalic = false, isUnderline = false, isInverse = false
    public init() {}
}

/// Потоковый парсер VT100/ANSI escape-последовательностей с буферизацией UTF-8.
public struct TerminalANSIParser: Sendable {
    private struct Cell: Sendable, Equatable { var character: Character; var style: TerminalStyle }
    private enum State: Sendable { case ground, escape, escapeIntermediate, csi, osc, oscEscape }
    public let maxLines: Int
    private var lines: [[Cell]] = [[]]
    private var cursorRow = 0, cursorCol = 0
    private var currentStyle = TerminalStyle()
    private var state: State = .ground
    private var csiBuffer: [UInt8] = [], utf8Buffer: [UInt8] = []
    private var oscLength = 0
    private static let maxOSCLength = 8192
    public init(maxLines: Int = 1500) { self.maxLines = max(1, maxLines) }

    /// Очищает экранный буфер, историю и состояние парсера.
    public mutating func reset() {
        lines = [[]]; cursorRow = 0; cursorCol = 0
        currentStyle = TerminalStyle(); state = .ground; oscLength = 0
        csiBuffer.removeAll(keepingCapacity: true); utf8Buffer.removeAll(keepingCapacity: true)
    }

    /// Возвращает накопленный текст терминала без escape-последовательностей.
    public var plainText: String { lines.map { String($0.map(\.character)) }.joined(separator: "\n") }

    /// Обрабатывает очередной чанк сырых байтов из PTY.
    public mutating func feed(_ data: Data) { for byte in data { processByte(byte) } }

    /// Формирует `AttributedString` для отображения в SwiftUI `Text`.
    public func attributedString(fontSize: CGFloat = 12, isDarkMode: Bool = true, defaultForeground: Color? = nil) -> AttributedString {
        var result = AttributedString()
        let baseFG = defaultForeground ?? (isDarkMode ? Color.white.opacity(0.92) : Color.black.opacity(0.90))
        let inverseFG = isDarkMode ? Color.black : Color.white
        let inverseBG = isDarkMode ? Color.white.opacity(0.88) : Color.black.opacity(0.85)

        for (rowIndex, row) in lines.enumerated() {
            var runStart = 0
            while runStart < row.count {
                let style = row[runStart].style
                var runEnd = runStart + 1
                while runEnd < row.count && row[runEnd].style == style {
                    runEnd += 1
                }
                let text = String(row[runStart..<runEnd].map(\.character))
                var segment = AttributedString(text)
                var attrs = AttributeContainer()
                let fg = style.foreground?.swiftUIColor(isDarkMode: isDarkMode)
                let bg = style.background?.swiftUIColor(isDarkMode: isDarkMode)
                if style.isInverse {
                    attrs.foregroundColor = bg ?? inverseFG
                    attrs.backgroundColor = fg ?? inverseBG
                } else {
                    let resolvedFG = fg ?? baseFG
                    attrs.foregroundColor = style.isDim ? resolvedFG.opacity(0.58) : resolvedFG
                    if let bg { attrs.backgroundColor = bg }
                }
                let baseFont = Font.system(size: fontSize, weight: style.isBold ? .bold : .regular, design: .monospaced)
                attrs.font = style.isItalic ? baseFont.italic() : baseFont
                var intent: InlinePresentationIntent = []
                if style.isBold { intent.insert(.stronglyEmphasized) }
                if style.isItalic { intent.insert(.emphasized) }
                if !intent.isEmpty { attrs.inlinePresentationIntent = intent }
                if style.isUnderline { attrs.underlineStyle = .single }
                segment.setAttributes(attrs)
                result.append(segment)
                runStart = runEnd
            }
            if rowIndex < lines.count - 1 {
                var nl = AttributedString("\n")
                nl.font = .system(size: fontSize, design: .monospaced)
                result.append(nl)
            }
        }
        return result
    }

    private mutating func processByte(_ byte: UInt8) {
        switch state {
        case .ground: handleGround(byte)
        case .escape: handleEscape(byte)
        case .escapeIntermediate: if (0x30...0x7E).contains(byte) { state = .ground }
        case .csi:
            if (0x40...0x7E).contains(byte) {
                executeCSI(finalByte: byte); csiBuffer.removeAll(keepingCapacity: true); state = .ground
            } else if byte == 0x1B { csiBuffer.removeAll(keepingCapacity: true); state = .escape }
            else if csiBuffer.count < 128 { csiBuffer.append(byte) }
        case .osc:
            if byte == 0x07 { state = .ground; oscLength = 0 }
            else if byte == 0x1B { state = .oscEscape }
            else {
                oscLength += 1
                if oscLength >= Self.maxOSCLength { state = .ground; oscLength = 0 }
            }
        case .oscEscape:
            if byte == 0x5C || byte == 0x07 { state = .ground; oscLength = 0 }
            else if byte != 0x1B {
                oscLength += 1
                if oscLength >= Self.maxOSCLength { state = .ground; oscLength = 0 } else { state = .osc }
            }
        }
    }

    private mutating func handleGround(_ byte: UInt8) {
        if !utf8Buffer.isEmpty {
            if (byte & 0xC0) == 0x80 {
                utf8Buffer.append(byte)
                if utf8Buffer.count == expectedUTF8Length(utf8Buffer[0]) {
                    let decoded = String(decoding: utf8Buffer, as: UTF8.self)
                    utf8Buffer.removeAll(keepingCapacity: true)
                    for ch in decoded { writeCharacter(ch) }
                }
                return
            }
            utf8Buffer.removeAll(keepingCapacity: true)
        }
        switch byte {
        case 0x1B: state = .escape
        case 0x0D: cursorCol = 0
        case 0x0A:
            cursorRow += 1; cursorCol = 0
            ensureRow(cursorRow); trimScrollback()
        case 0x08: cursorCol = max(0, cursorCol - 1)
        case 0x09:
            let nextTab = ((cursorCol / 8) + 1) * 8
            while cursorCol < nextTab { writeCharacter(" ") }
        case 0x20...0x7E: writeCharacter(Character(UnicodeScalar(byte)))
        case 0xC2...0xF4: utf8Buffer = [byte]
        default: break
        }
    }

    private mutating func handleEscape(_ byte: UInt8) {
        switch byte {
        case 0x5B: csiBuffer.removeAll(keepingCapacity: true); state = .csi
        case 0x5D: oscLength = 0; state = .osc
        case 0x20...0x2F: state = .escapeIntermediate
        case 0x4D: cursorRow = max(0, cursorRow - 1); state = .ground
        default: state = .ground
        }
    }

    private mutating func executeCSI(finalByte: UInt8) {
        if let prefix = csiBuffer.first, (0x3C...0x3F).contains(prefix) { return } // Приватные режимы: < = > ?
        let params = csiBuffer.isEmpty ? [] : String(decoding: csiBuffer, as: UTF8.self)
            .split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let first = params.first ?? 0
        switch finalByte {
        case 0x6D: applySGR(params.isEmpty ? [0] : params)
        case 0x4B: eraseInLine(mode: first)
        case 0x4A: eraseInDisplay(mode: first)
        case 0x41: cursorRow = max(0, cursorRow - max(1, first))
        case 0x42: cursorRow += max(1, first); ensureRow(cursorRow)
        case 0x43: cursorCol += max(1, first)
        case 0x44: cursorCol = max(0, cursorCol - max(1, first))
        case 0x47: cursorCol = max(0, max(1, first) - 1)
        case 0x48, 0x66:
            cursorRow = max(1, params.first ?? 1) - 1
            cursorCol = max(1, params.count > 1 ? params[1] : 1) - 1
            ensureRow(cursorRow)
        default: break
        }
    }

    private mutating func applySGR(_ params: [Int]) {
        var i = 0
        while i < params.count {
            let code = params[i]
            switch code {
            case 0: currentStyle = TerminalStyle()
            case 1: currentStyle.isBold = true; case 2: currentStyle.isDim = true
            case 3: currentStyle.isItalic = true; case 4: currentStyle.isUnderline = true
            case 7: currentStyle.isInverse = true
            case 22: currentStyle.isBold = false; currentStyle.isDim = false
            case 23: currentStyle.isItalic = false; case 24: currentStyle.isUnderline = false
            case 27: currentStyle.isInverse = false
            case 30...37: currentStyle.foreground = .ansi(UInt8(code - 30))
            case 39: currentStyle.foreground = nil
            case 40...47: currentStyle.background = .ansi(UInt8(code - 40))
            case 49: currentStyle.background = nil
            case 90...97: currentStyle.foreground = .ansi(UInt8(8 + code - 90))
            case 100...107: currentStyle.background = .ansi(UInt8(8 + code - 100))
            case 38, 48:
                let isFG = (code == 38)
                if i + 2 < params.count && params[i + 1] == 5 {
                    let c = TerminalColor.indexed(UInt8(clamping: params[i + 2]))
                    if isFG { currentStyle.foreground = c } else { currentStyle.background = c }
                    i += 2
                } else if i + 4 < params.count && params[i + 1] == 2 {
                    let c = TerminalColor.rgb(UInt8(clamping: params[i + 2]), UInt8(clamping: params[i + 3]), UInt8(clamping: params[i + 4]))
                    if isFG { currentStyle.foreground = c } else { currentStyle.background = c }
                    i += 4
                }
            default: break
            }
            i += 1
        }
    }

    private mutating func eraseInLine(mode: Int) {
        ensureRow(cursorRow)
        switch mode {
        case 0:
            if cursorCol < lines[cursorRow].count { lines[cursorRow].removeSubrange(cursorCol..<lines[cursorRow].count) }
        case 1:
            for idx in 0..<min(cursorCol + 1, lines[cursorRow].count) { lines[cursorRow][idx] = Cell(character: " ", style: TerminalStyle()) }
        case 2: lines[cursorRow].removeAll(keepingCapacity: true)
        default: break
        }
    }

    private mutating func eraseInDisplay(mode: Int) {
        ensureRow(cursorRow)
        switch mode {
        case 0: eraseInLine(mode: 0); if cursorRow + 1 < lines.count { lines.removeSubrange((cursorRow + 1)..<lines.count) }
        case 1: for row in 0..<cursorRow { lines[row].removeAll(keepingCapacity: true) }; eraseInLine(mode: 1)
        case 2, 3: lines = [[]]; cursorRow = 0; cursorCol = 0
        default: break
        }
    }

    private mutating func writeCharacter(_ ch: Character) {
        ensureRow(cursorRow)
        while lines[cursorRow].count < cursorCol { lines[cursorRow].append(Cell(character: " ", style: TerminalStyle())) }
        let cell = Cell(character: ch, style: currentStyle)
        if cursorCol < lines[cursorRow].count { lines[cursorRow][cursorCol] = cell } else { lines[cursorRow].append(cell) }
        cursorCol += 1
    }

    private mutating func ensureRow(_ row: Int) { while lines.count <= row { lines.append([]) } }
    private mutating func trimScrollback() {
        if lines.count > maxLines { let n = lines.count - maxLines; lines.removeFirst(n); cursorRow = max(0, cursorRow - n) }
    }
    private func expectedUTF8Length(_ lead: UInt8) -> Int { lead >= 0xF0 ? 4 : (lead >= 0xE0 ? 3 : 2) }
}
