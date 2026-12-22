import CoreModels
import Darwin
import Foundation

/// Кодировка текста для встроенного просмотрщика Lister.
public enum ViewerTextEncoding: String, CaseIterable, Codable, Sendable {
    case utf8
    case windows1251
    case ascii

    public var displayName: String {
        switch self {
        case .utf8: return "UTF-8"
        case .windows1251: return "Windows-1251"
        case .ascii: return "ASCII"
        }
    }

    var foundationEncoding: String.Encoding {
        switch self {
        case .utf8: return .utf8
        case .windows1251: return .windowsCP1251
        case .ascii: return .ascii
        }
    }
}

/// Безопасный read-only `mmap`-ридер для файлов любого размера (включая 0 байт и гигабайтные).
public final class MappedFileReader: @unchecked Sendable {
    public let url: URL
    public let byteCount: Int

    private let mappedPointer: UnsafeMutableRawPointer?

    public init(url: URL) throws {
        let standardized = url.standardizedFileURL
        self.url = standardized

        let fd = Darwin.open(standardized.path, O_RDONLY)
        guard fd >= 0 else {
            throw VFSError.ioError(L10n.f("viewer.err.open_failed", "Не удалось открыть %@: %@", standardized.path, String(cString: Darwin.strerror(errno))))
        }
        // Дескриптор закрывается сразу после mmap: ядро удерживает ссылку на inode.
        defer { Darwin.close(fd) }

        var st = Darwin.stat()
        guard Darwin.fstat(fd, &st) == 0 else {
            throw VFSError.ioError(L10n.f("viewer.err.fstat_failed", "fstat failed для %@: %@", standardized.path, String(cString: Darwin.strerror(errno))))
        }
        guard (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw VFSError.invalidLocation(L10n.f("viewer.err.not_regular_file", "Объект не является обычным файлом: %@", standardized.path))
        }

        let size = Int(st.st_size)
        guard size > 0 else {
            self.byteCount = 0
            self.mappedPointer = nil
            return
        }

        let ptr = Darwin.mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0)
        guard let ptr, ptr != MAP_FAILED else {
            throw VFSError.ioError(L10n.f("viewer.err.mmap_failed", "mmap failed для %@: %@", standardized.path, String(cString: Darwin.strerror(errno))))
        }

        self.byteCount = size
        self.mappedPointer = ptr
    }

    deinit {
        if let mappedPointer, mappedPointer != MAP_FAILED, byteCount > 0 {
            Darwin.munmap(mappedPointer, byteCount)
        }
    }

    /// Читает срез байт в указанном диапазоне без копирования всего файла.
    public func readBytes(offset: Int, length: Int) -> Data {
        guard let mappedPointer, byteCount > 0, offset >= 0, length > 0, offset < byteCount else {
            return Data()
        }
        let clampedLength = min(length, byteCount - offset)
        return Data(bytes: mappedPointer.advanced(by: offset), count: clampedLength)
    }

    /// Декодирует текстовое окно с безопасной обработкой границ UTF-8 и однобайтовых CP1251/ASCII.
    public func readDecodedWindow(
        offset: Int,
        maxBytes: Int,
        encoding: ViewerTextEncoding
    ) -> (text: String, nextOffset: Int) {
        guard byteCount > 0, offset >= 0, maxBytes > 0, offset < byteCount else {
            return ("", min(max(0, offset), byteCount))
        }

        let raw = readBytes(offset: offset, length: maxBytes)
        if raw.isEmpty {
            return ("", offset)
        }

        var safeLength = raw.count
        if encoding == .utf8 && (offset + raw.count) < byteCount {
            safeLength = Self.utf8SafePrefixLength(raw)
        }

        let slice = safeLength == raw.count ? raw : raw.prefix(safeLength)
        let text: String
        switch encoding {
        case .utf8:
            text = String(decoding: slice, as: UTF8.self)
        case .windows1251:
            text = MappedFileSearch.decodeCP1251(slice)
        case .ascii:
            text = MappedFileSearch.decodeASCII(slice)
        }

        return (text, offset + safeLength)
    }

    /// Потоковый поиск подстроки напрямую по сырым байтам `mmap` с точным байтовым `Range<Int>`.
    public func findNext(
        query: String,
        fromOffset: Int,
        encoding: ViewerTextEncoding,
        caseSensitive: Bool = false
    ) async throws -> Range<Int>? {
        try Task.checkCancellation()
        guard !query.isEmpty, byteCount > 0, fromOffset < byteCount, let ptr = mappedPointer else {
            return nil
        }

        let start = max(0, fromOffset)
        let count = byteCount
        let work = Task.detached(priority: .userInitiated) { [self] () -> Range<Int>? in
            _ = self
            let typedPtr = ptr.assumingMemoryBound(to: UInt8.self)
            let buffer = UnsafeBufferPointer(start: typedPtr, count: count)

            if caseSensitive {
                guard let needleData = query.data(using: encoding.foundationEncoding) else { return nil }
                return try MappedFileSearch.findExactBytes(in: buffer, needle: Array(needleData), fromOffset: start)
            }

            switch encoding {
            case .utf8:
                return try MappedFileSearch.findUTF8CaseInsensitive(in: buffer, query: query, fromOffset: start)
            case .windows1251, .ascii:
                guard let needleData = query.data(using: encoding.foundationEncoding) else { return nil }
                return try MappedFileSearch.findSingleByteCaseInsensitive(
                    in: buffer,
                    needle: Array(needleData),
                    fromOffset: start,
                    encoding: encoding
                )
            }
        }

        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Откатывает конец среза назад, если последний UTF-8 символ оборван на границе окна.
    private static func utf8SafePrefixLength(_ data: Data) -> Int {
        let count = data.count
        guard count > 0 else { return 0 }

        var checkIndex = count - 1
        var continuationCount = 0
        while checkIndex >= 0 && continuationCount < 4 {
            let byte = data[data.index(data.startIndex, offsetBy: checkIndex)]
            if (byte & 0b1100_0000) == 0b1000_0000 {
                continuationCount += 1
                checkIndex -= 1
                continue
            }
            let expectedLength: Int
            if (byte & 0b1000_0000) == 0 {
                expectedLength = 1
            } else if (byte & 0b1110_0000) == 0b1100_0000 {
                expectedLength = 2
            } else if (byte & 0b1111_0000) == 0b1110_0000 {
                expectedLength = 3
            } else if (byte & 0b1111_1000) == 0b1111_0000 {
                expectedLength = 4
            } else {
                return count
            }
            let actualLength = count - checkIndex
            if actualLength < expectedLength && checkIndex > 0 {
                return checkIndex
            }
            return count
        }
        return count
    }
}
