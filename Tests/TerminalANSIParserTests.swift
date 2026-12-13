import Foundation
@testable import MacCommanderUI
import SwiftUI
import Testing

@Suite("TerminalANSIParser Tests")
struct TerminalANSIParserTests {
    private let esc = "\u{1B}"

    @Test("Точная последовательность zsh PROMPT_SP и OSC 7 очищается")
    func zshPromptSequence() {
        var parser = TerminalANSIParser()
        let raw = "\(esc)[1m\(esc)[7m%\(esc)[27m\(esc)[1m\(esc)[0m"
            + "        \r \r"
            + "\(esc)]7;file://Mac/Users/jake/AAA\u{07}"
            + "\(esc)[0m\(esc)[27m\(esc)[24m\(esc)[J"
            + "jake@Mac AAA % "
            + "\(esc)[K\(esc)[?2004h"

        parser.feed(Data(raw.utf8))
        let text = parser.plainText

        #expect(text.contains("jake@Mac AAA %"))
        #expect(!text.hasPrefix("%"))
        #expect(!text.contains("[1m"))
        #expect(!text.contains("[7m"))
        #expect(!text.contains("[K"))
        #expect(!text.contains("[?2004h"))
        #expect(!text.contains("]7;"))
        #expect(text == "jake@Mac AAA % ")
    }

    @Test("SGR цвета, bold, italic, underline и inverse отражаются в AttributedString")
    func sgrAttributes() {
        var parser = TerminalANSIParser()
        let raw = "\(esc)[1;31mBoldRed\(esc)[0m "
            + "\(esc)[7mInv\(esc)[27m "
            + "\(esc)[4;38;5;46mUnder256\(esc)[0m "
            + "\(esc)[38;2;12;34;56mRGB\(esc)[0m"

        parser.feed(Data(raw.utf8))
        #expect(parser.plainText == "BoldRed Inv Under256 RGB")

        let attributed = parser.attributedString(fontSize: 12, isDarkMode: true)
        let runs = Array(attributed.runs)

        let boldRun = runs.first { String(attributed[$0.range].characters) == "BoldRed" }
        #expect(boldRun != nil)
        #expect(boldRun?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(boldRun?.foregroundColor != nil)

        let invRun = runs.first { String(attributed[$0.range].characters) == "Inv" }
        #expect(invRun != nil)
        #expect(invRun?.foregroundColor == Color.black)
        #expect(invRun?.backgroundColor == Color.white.opacity(0.88))

        let underRun = runs.first { String(attributed[$0.range].characters) == "Under256" }
        #expect(underRun != nil)
        #expect(underRun?.underlineStyle == .single)
        #expect(underRun?.foregroundColor == TerminalColor.indexed(46).swiftUIColor(isDarkMode: true))

        let rgbRun = runs.first { String(attributed[$0.range].characters) == "RGB" }
        #expect(rgbRun != nil)
        #expect(rgbRun?.foregroundColor == TerminalColor.rgb(12, 34, 56).swiftUIColor(isDarkMode: true))
    }

    @Test("Возврат каретки перезаписывает строку прогресс-бара")
    func carriageReturnOverwrite() {
        var parser = TerminalANSIParser()
        parser.feed(Data("Progress: 10%\rProgress: 50%\rDone!        ".utf8))
        let text = parser.plainText
        #expect(text.hasPrefix("Done!"))
        #expect(!text.contains("10%"))
        #expect(!text.contains("50%"))
    }

    @Test("Разрыв многобайтовой кириллицы UTF-8 между двумя чанками")
    func splitUTF8Cyrillic() {
        var parser = TerminalANSIParser()
        let fullBytes = Array("Привет, мир!".utf8)
        let splitIndex = 1 // середина 2-байтовой буквы 'П'
        parser.feed(Data(fullBytes[0..<splitIndex]))
        parser.feed(Data(fullBytes[splitIndex...]))
        #expect(parser.plainText == "Привет, мир!")
        #expect(!parser.plainText.contains("\u{FFFD}"))
    }

    @Test("Разрыв 4-байтового UTF-8 символа между чанками")
    func splitUTF8FourByte() {
        var parser = TerminalANSIParser()
        let bytes = Array("OK:\u{1F4C1}!".utf8)
        parser.feed(Data(bytes[0..<5]))
        parser.feed(Data(bytes[5...]))
        #expect(parser.plainText == "OK:\u{1F4C1}!")
        #expect(!parser.plainText.contains("\u{FFFD}"))
    }

    @Test("Разрыв CSI-последовательности между двумя чанками")
    func splitCSISequence() {
        var parser = TerminalANSIParser()
        parser.feed(Data("\(esc)[1;3".utf8))
        parser.feed(Data("2mGreen\(esc)[0m".utf8))
        #expect(parser.plainText == "Green")
        let attr = parser.attributedString(fontSize: 12, isDarkMode: true)
        let run = attr.runs.first
        #expect(run?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    @Test("Backspace сдвигает курсор назад и перезаписывает символ")
    func backspaceCharacter() {
        var parser = TerminalANSIParser()
        parser.feed(Data("ab\u{08}c".utf8))
        #expect(parser.plainText == "ac")
    }

    @Test("OSC 0 с завершением ST (ESC \\) полностью игнорируется")
    func oscWithStringTerminator() {
        var parser = TerminalANSIParser()
        let raw = "\(esc)]0;MacCommander Terminal\(esc)\\Ready> "
        parser.feed(Data(raw.utf8))
        #expect(parser.plainText == "Ready> ")
    }

    @Test("Ограничение истории scrollback до maxLines")
    func scrollbackLimit() {
        var parser = TerminalANSIParser(maxLines: 3)
        parser.feed(Data("L1\nL2\nL3\nL4\nL5".utf8))
        #expect(parser.plainText == "L3\nL4\nL5")
    }

    @Test("Разрыв одиночного ESC и OSC между чанками")
    func splitEscapeAndOSC() {
        var parser = TerminalANSIParser()
        parser.feed(Data(esc.utf8))
        parser.feed(Data("[1mBold\(esc)[0m ".utf8))
        parser.feed(Data("\(esc)]0;WinTitle".utf8))
        parser.feed(Data("\(esc)\\Done".utf8))
        #expect(parser.plainText == "Bold Done")
        let attr = parser.attributedString(fontSize: 12, isDarkMode: true)
        let boldRun = attr.runs.first { String(attr[$0.range].characters) == "Bold" }
        #expect(boldRun?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    @Test("CSI [>4;2m и прочие приватные префиксы не включают underline")
    func privateCSIPrefixesIgnored() {
        var parser = TerminalANSIParser()
        parser.feed(Data("\(esc)[>4;2mText\(esc)[<u!".utf8))
        #expect(parser.plainText == "Text!")
        let attr = parser.attributedString(fontSize: 12, isDarkMode: true)
        #expect(attr.runs.allSatisfy { $0.underlineStyle == nil })
    }

    @Test("Операции стирания K/J, курсор G/H/A-D, табуляция и \\r+ESC[K")
    func cursorEraseAndTab() {
        var parser = TerminalANSIParser()
        parser.feed(Data("abcdef\rxy\(esc)[K".utf8))
        #expect(parser.plainText == "xy")

        parser.reset()
        parser.feed(Data("a\tb".utf8))
        #expect(parser.plainText == "a       b")

        parser.reset()
        parser.feed(Data("12345\(esc)[2GX".utf8))
        #expect(parser.plainText == "1X345")

        parser.reset()
        parser.feed(Data("line1\nline2\(esc)[1A\(esc)[1CX\(esc)[1B\(esc)[1DY".utf8))
        #expect(parser.plainText == "line1 X\nline2 Y")
        parser.reset()
        parser.feed(Data("line1\nline2\(esc)[1;2HZ\(esc)[2D!".utf8))
        #expect(parser.plainText == "!Zne1\nline2")

        parser.reset()
        parser.feed(Data("old\nscreen\(esc)[2Jnew".utf8))
        #expect(parser.plainText == "new")
    }

    @Test("Незавершённый OSC сбрасывается по лимиту длины и не съедает вывод")
    func unterminatedOSCSafetyCap() {
        var parser = TerminalANSIParser()
        let payload = String(repeating: "x", count: 8190)
        parser.feed(Data("\(esc)]0;\(payload)AFTER".utf8))
        #expect(parser.plainText == "AFTER")
    }
}
