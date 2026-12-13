import Foundation

/// Одна строка Hex-дампа (16 байт).
public struct HexLine: Identifiable, Hashable, Sendable {
    public var id: Int { offset }
    public let offset: Int
    public let offsetString: String
    public let hexColumns: String
    public let asciiColumn: String

    public init(offset: Int, offsetString: String, hexColumns: String, asciiColumn: String) {
        self.offset = offset
        self.offsetString = offsetString
        self.hexColumns = hexColumns
        self.asciiColumn = asciiColumn
    }
}

/// Форматтер Hex-дампа для виртуализированного отображения в Lister.
public struct HexFormatter: Sendable {
    public static let bytesPerLine = 16

    public init() {}

    /// Общее количество строк Hex-дампа для файла указанного размера.
    public func totalLineCount(forByteCount byteCount: Int) -> Int {
        guard byteCount > 0 else { return 0 }
        return (byteCount + Self.bytesPerLine - 1) / Self.bytesPerLine
    }

    /// Форматирует срез `Data`, начиная с `baseOffset`, в строки по 16 байт.
    public func formatLines(data: Data, baseOffset: Int = 0) -> [HexLine] {
        guard !data.isEmpty else { return [] }
        let bytes = Array(data)
        var lines: [HexLine] = []
        lines.reserveCapacity(totalLineCount(forByteCount: bytes.count))

        var index = 0
        while index < bytes.count {
            let lineEnd = min(index + Self.bytesPerLine, bytes.count)
            let chunk = bytes[index..<lineEnd]
            let absoluteOffset = baseOffset + index
            let offsetString = String(format: "%08X", absoluteOffset)

            var hexParts: [String] = []
            hexParts.reserveCapacity(Self.bytesPerLine)
            var ascii = ""
            ascii.reserveCapacity(Self.bytesPerLine)

            for (pos, byte) in chunk.enumerated() {
                if pos == 8 {
                    hexParts.append("")
                }
                hexParts.append(String(format: "%02X", byte))
                if byte >= 0x20 && byte <= 0x7E {
                    ascii.append(Character(UnicodeScalar(byte)))
                } else {
                    ascii.append(".")
                }
            }

            let hexColumns = hexParts.joined(separator: " ")
            lines.append(
                HexLine(
                    offset: absoluteOffset,
                    offsetString: offsetString,
                    hexColumns: hexColumns,
                    asciiColumn: ascii
                )
            )
            index += Self.bytesPerLine
        }

        return lines
    }

    /// Форматирует окно файла из `MappedFileReader`.
    public func formatLines(from reader: MappedFileReader, startOffset: Int, length: Int) -> [HexLine] {
        let data = reader.readBytes(offset: startOffset, length: length)
        return formatLines(data: data, baseOffset: startOffset)
    }
}
