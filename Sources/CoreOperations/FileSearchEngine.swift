import CoreFileSystem
import CoreModels
import Darwin
import Foundation

/// Потоковый поисковый движок (маска, RegEx, содержимое UTF-8 / Windows-1251, размер, дата, права).
public struct FileSearchEngine: Sendable {
    public let chunkSize: Int

    public init(chunkSize: Int = 128 * 1024) {
        self.chunkSize = max(64, chunkSize)
    }

    /// Выполняет асинхронный потоковый поиск, возвращая найденные элементы через `AsyncThrowingStream`.
    public func search(_ query: FileSearchQuery) -> AsyncThrowingStream<FileItem, Error> {
        let configuredChunkSize = chunkSize
        return AsyncThrowingStream { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    try Self.runSearch(
                        query: query,
                        chunkSize: configuredChunkSize,
                        yield: { continuation.yield($0) }
                    )
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                worker.cancel()
            }
        }
    }

    private static func runSearch(
        query: FileSearchQuery,
        chunkSize: Int,
        yield: (FileItem) -> Void
    ) throws {
        try Task.checkCancellation()
        let rootURL = query.rootURL.standardizedFileURL
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw VFSError.notFound(rootURL.path)
        }

        let nameMatcher = try makeNameMatcher(pattern: query.namePattern, isRegex: query.isRegexName)
        let needle = query.contentQuery?.isEmpty == false ? query.contentQuery : nil

        let options: FileManager.DirectoryEnumerationOptions = query.includeHidden ? [] : [.skipsHiddenFiles]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: options,
            errorHandler: { _, _ in true }
        ) else {
            return
        }

        while let element = enumerator.nextObject() {
            try Task.checkCancellation()
            guard let url = element as? URL else { continue }

            var st = Darwin.stat()
            guard Darwin.lstat(url.path, &st) == 0 else { continue }
            let fileType = st.st_mode & mode_t(S_IFMT)
            let isSymlink = fileType == mode_t(S_IFLNK)
            let isDirectory = fileType == mode_t(S_IFDIR)

            if isSymlink {
                enumerator.skipDescendants()
            }

            let name = url.lastPathComponent
            let isHidden = ((st.st_flags & UInt32(UF_HIDDEN)) != 0) || name.hasPrefix(".") || name == ".DS_Store"
            if !query.includeHidden && isHidden {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }

            if query.onlyDirectories && !isDirectory { continue }
            if !query.includeDirectories && isDirectory { continue }
            if !nameMatcher(name) { continue }

            let permissions = FilePermissions(mode: UInt16(st.st_mode & 0o177777))
            if query.onlyExecutable && !permissions.isExecutable { continue }

            let fileSize: Int64 = isDirectory ? 0 : Int64(st.st_size)
            if let sizeFilter = query.sizeFilter {
                if isDirectory || !sizeFilter.op.matches(fileSize: fileSize, target: sizeFilter.bytes) {
                    continue
                }
            }

            let modDate = Date(
                timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)
                    + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
            )
            if let from = query.dateFrom, modDate < from { continue }
            if let to = query.dateTo, modDate > to { continue }

            if let needle {
                if isDirectory || isSymlink { continue }
                let matched = try fileContainsStreaming(
                    url: url,
                    query: needle,
                    encoding: query.contentEncoding,
                    caseSensitive: query.isCaseSensitiveContent,
                    chunkSize: chunkSize
                )
                if !matched { continue }
            }

            let item = FileItem(
                name: name,
                isDirectory: isDirectory,
                isSymlink: isSymlink,
                isHidden: isHidden,
                isParentEntry: false,
                size: isDirectory ? nil : Int64(st.st_size),
                modificationDate: modDate,
                permissions: permissions,
                location: .local(url)
            )
            yield(item)
        }
    }

    private static func makeNameMatcher(
        pattern: String,
        isRegex: Bool
    ) throws -> (String) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "*" || trimmed == "*.*" {
            return { _ in true }
        }
        if isRegex {
            let regex = try NSRegularExpression(pattern: trimmed, options: [.caseInsensitive])
            return { name in
                let range = NSRange(location: 0, length: name.utf16.count)
                return regex.firstMatch(in: name, options: [], range: range) != nil
            }
        }
        let wildcard = WildcardMaskMatcher(pattern: trimmed)
        return { wildcard.matches($0) }
    }

    /// Потоковый поиск текста по файлу чанками с перекрытием на границе.
    private static func fileContainsStreaming(
        url: URL,
        query: String,
        encoding: TextEncodingOption,
        caseSensitive: Bool,
        chunkSize: Int
    ) throws -> Bool {
        let encodings: [String.Encoding]
        switch encoding {
        case .utf8: encodings = [.utf8]
        case .windows1251: encodings = [.windowsCP1251]
        case .auto: encodings = [.utf8, .windowsCP1251]
        }

        for enc in encodings {
            if try streamMatch(url: url, query: query, encoding: enc, caseSensitive: caseSensitive, chunkSize: chunkSize) {
                return true
            }
        }
        return false
    }

    private static func streamMatch(
        url: URL,
        query: String,
        encoding: String.Encoding,
        caseSensitive: Bool,
        chunkSize: Int
    ) throws -> Bool {
        guard let exactNeedle = query.data(using: encoding), !exactNeedle.isEmpty else {
            return false
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }

        let overlapBytes = max(exactNeedle.count * 2, 16)
        var tail = Data()

        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                break
            }

            var window = Data()
            window.reserveCapacity(tail.count + chunk.count)
            window.append(tail)
            window.append(chunk)

            if caseSensitive {
                if window.range(of: exactNeedle) != nil {
                    return true
                }
            } else {
                let text: String?
                if encoding == .utf8 {
                    text = String(decoding: window, as: UTF8.self)
                } else {
                    text = String(data: window, encoding: encoding)
                }
                if let text, text.range(of: query, options: [.caseInsensitive]) != nil {
                    return true
                }
            }

            if window.count > overlapBytes {
                tail = Data(window.suffix(overlapBytes))
            } else {
                tail = window
            }
        }
        return false
    }
}
