import Foundation

/// Побайтовый поиск и однобайтовое декодирование для `MappedFileReader`.
enum MappedFileSearch {
    /// Таблица перевода байтов `0x80...0xFF` кодировки Windows-1251 в Unicode (`0x98` -> `.`).
    private static let cp1251HighTable: [UnicodeScalar] = [
        "\u{0402}", "\u{0403}", "\u{201A}", "\u{0453}", "\u{201E}", "\u{2026}", "\u{2020}", "\u{2021}",
        "\u{20AC}", "\u{2030}", "\u{0409}", "\u{2039}", "\u{040A}", "\u{040C}", "\u{040B}", "\u{040F}",
        "\u{0452}", "\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}", "\u{2022}", "\u{2013}", "\u{2014}",
        ".",        "\u{2122}", "\u{0459}", "\u{203A}", "\u{045A}", "\u{045C}", "\u{045B}", "\u{045F}",
        "\u{00A0}", "\u{040E}", "\u{045E}", "\u{0408}", "\u{00A4}", "\u{0490}", "\u{00A6}", "\u{00A7}",
        "\u{0401}", "\u{00A9}", "\u{0404}", "\u{00AB}", "\u{00AC}", "\u{00AD}", "\u{00AE}", "\u{0407}",
        "\u{00B0}", "\u{00B1}", "\u{0406}", "\u{0456}", "\u{0491}", "\u{00B5}", "\u{00B6}", "\u{00B7}",
        "\u{0451}", "\u{2116}", "\u{0454}", "\u{00BB}", "\u{0458}", "\u{0405}", "\u{0455}", "\u{0457}",
        "\u{0410}", "\u{0411}", "\u{0412}", "\u{0413}", "\u{0414}", "\u{0415}", "\u{0416}", "\u{0417}",
        "\u{0418}", "\u{0419}", "\u{041A}", "\u{041B}", "\u{041C}", "\u{041D}", "\u{041E}", "\u{041F}",
        "\u{0420}", "\u{0421}", "\u{0422}", "\u{0423}", "\u{0424}", "\u{0425}", "\u{0426}", "\u{0427}",
        "\u{0428}", "\u{0429}", "\u{042A}", "\u{042B}", "\u{042C}", "\u{042D}", "\u{042E}", "\u{042F}",
        "\u{0430}", "\u{0431}", "\u{0432}", "\u{0433}", "\u{0434}", "\u{0435}", "\u{0436}", "\u{0437}",
        "\u{0438}", "\u{0439}", "\u{043A}", "\u{043B}", "\u{043C}", "\u{043D}", "\u{043E}", "\u{043F}",
        "\u{0440}", "\u{0441}", "\u{0442}", "\u{0443}", "\u{0444}", "\u{0445}", "\u{0446}", "\u{0447}",
        "\u{0448}", "\u{0449}", "\u{044A}", "\u{044B}", "\u{044C}", "\u{044D}", "\u{044E}", "\u{044F}"
    ]

    static func decodeCP1251(_ data: Data) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(data.count)
        for byte in data {
            if byte < 0x80 {
                scalars.append(UnicodeScalar(byte))
            } else {
                scalars.append(cp1251HighTable[Int(byte - 0x80)])
            }
        }
        return String(scalars)
    }

    static func decodeASCII(_ data: Data) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(data.count)
        for byte in data {
            if (byte >= 0x20 && byte <= 0x7E) || byte == 0x0A || byte == 0x0D || byte == 0x09 {
                scalars.append(UnicodeScalar(byte))
            } else {
                scalars.append(".")
            }
        }
        return String(scalars)
    }

    static func lowercaseTable(for encoding: ViewerTextEncoding) -> [UInt8] {
        var table = Array<UInt8>(0...255)
        for b in UInt8(0x41)...UInt8(0x5A) {
            table[Int(b)] = b + 0x20
        }
        if encoding == .windows1251 {
            for b in UInt8(0xC0)...UInt8(0xDF) {
                table[Int(b)] = b + 0x20
            }
            table[0xA8] = 0xB8 // Ё -> ё
        }
        return table
    }

    static func findExactBytes(
        in buffer: UnsafeBufferPointer<UInt8>,
        needle: [UInt8],
        fromOffset: Int
    ) throws -> Range<Int>? {
        let total = buffer.count
        let nCount = needle.count
        guard nCount > 0, fromOffset >= 0, fromOffset + nCount <= total else { return nil }
        let lastStart = total - nCount
        let first = needle[0]
        var i = fromOffset
        while i <= lastStart {
            if (i & 0xFFFF) == 0 {
                try Task.checkCancellation()
            }
            if buffer[i] == first {
                var matched = true
                for j in 1..<nCount where buffer[i + j] != needle[j] {
                    matched = false
                    break
                }
                if matched {
                    return i..<(i + nCount)
                }
            }
            i += 1
        }
        return nil
    }

    static func findSingleByteCaseInsensitive(
        in buffer: UnsafeBufferPointer<UInt8>,
        needle: [UInt8],
        fromOffset: Int,
        encoding: ViewerTextEncoding
    ) throws -> Range<Int>? {
        let total = buffer.count
        let nCount = needle.count
        guard nCount > 0, fromOffset >= 0, fromOffset + nCount <= total else { return nil }
        let table = lowercaseTable(for: encoding)
        let foldedNeedle = needle.map { table[Int($0)] }
        let first = foldedNeedle[0]
        let lastStart = total - nCount
        var i = fromOffset
        while i <= lastStart {
            if (i & 0xFFFF) == 0 {
                try Task.checkCancellation()
            }
            if table[Int(buffer[i])] == first {
                var matched = true
                for j in 1..<nCount where table[Int(buffer[i + j])] != foldedNeedle[j] {
                    matched = false
                    break
                }
                if matched {
                    return i..<(i + nCount)
                }
            }
            i += 1
        }
        return nil
    }

    /// Регистронезависимый поиск UTF-8 по скалярам с точными байтовыми смещениями.
    static func findUTF8CaseInsensitive(
        in buffer: UnsafeBufferPointer<UInt8>,
        query: String,
        fromOffset: Int
    ) throws -> Range<Int>? {
        let needleScalars = Array(query.lowercased().unicodeScalars)
        let nCount = needleScalars.count
        guard nCount > 0, fromOffset >= 0, fromOffset < buffer.count else { return nil }
        let firstNeedle = needleScalars[0]

        var i = fromOffset
        var lastCheck = fromOffset
        while i < buffer.count {
            if i - lastCheck >= 65_536 {
                try Task.checkCancellation()
                lastCheck = i
            }
            guard let (rawScalar, len) = nextUTF8Scalar(in: buffer, at: i) else {
                i += 1
                continue
            }
            if scalarMatchesFirst(rawScalar, expected: firstNeedle) {
                if let endOffset = matchRemainingUTF8(
                    in: buffer,
                    from: i + len,
                    remaining: needleScalars.dropFirst()
                ) {
                    return i..<endOffset
                }
            }
            i += len
        }
        return nil
    }

    private static func scalarMatchesFirst(_ raw: UnicodeScalar, expected: UnicodeScalar) -> Bool {
        if raw == expected { return true }
        let lower = String(raw).lowercased().unicodeScalars
        return lower.count == 1 && lower.first == expected
    }

    private static func matchRemainingUTF8(
        in buffer: UnsafeBufferPointer<UInt8>,
        from startOffset: Int,
        remaining: ArraySlice<UnicodeScalar>
    ) -> Int? {
        if remaining.isEmpty { return startOffset }
        var pos = startOffset
        var rIdx = remaining.startIndex
        while rIdx < remaining.endIndex {
            guard pos < buffer.count, let (scalar, len) = nextUTF8Scalar(in: buffer, at: pos) else {
                return nil
            }
            let lower = Array(String(scalar).lowercased().unicodeScalars)
            for lc in lower {
                if rIdx >= remaining.endIndex || lc != remaining[rIdx] {
                    return nil
                }
                rIdx += 1
            }
            pos += len
        }
        return pos
    }

    private static func nextUTF8Scalar(in buffer: UnsafeBufferPointer<UInt8>, at index: Int) -> (UnicodeScalar, Int)? {
        let b0 = buffer[index]
        if b0 < 0x80 {
            return (UnicodeScalar(b0), 1)
        }
        if (b0 & 0xE0) == 0xC0, index + 1 < buffer.count {
            let b1 = buffer[index + 1]
            guard (b1 & 0xC0) == 0x80 else { return nil }
            let code = (UInt32(b0 & 0x1F) << 6) | UInt32(b1 & 0x3F)
            if code >= 0x80, let scalar = UnicodeScalar(code) { return (scalar, 2) }
            return nil
        }
        if (b0 & 0xF0) == 0xE0, index + 2 < buffer.count {
            let b1 = buffer[index + 1], b2 = buffer[index + 2]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { return nil }
            let code = (UInt32(b0 & 0x0F) << 12) | (UInt32(b1 & 0x3F) << 6) | UInt32(b2 & 0x3F)
            if code >= 0x800, let scalar = UnicodeScalar(code) { return (scalar, 3) }
            return nil
        }
        if (b0 & 0xF8) == 0xF0, index + 3 < buffer.count {
            let b1 = buffer[index + 1], b2 = buffer[index + 2], b3 = buffer[index + 3]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else { return nil }
            let code = (UInt32(b0 & 0x07) << 18) | (UInt32(b1 & 0x3F) << 12)
                | (UInt32(b2 & 0x3F) << 6) | UInt32(b3 & 0x3F)
            if code >= 0x10000, let scalar = UnicodeScalar(code) { return (scalar, 4) }
            return nil
        }
        return nil
    }
}
