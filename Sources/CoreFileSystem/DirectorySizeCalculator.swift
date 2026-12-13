import CoreModels
import Darwin
import Foundation

/// Асинхронный калькулятор размеров директорий без перехода по симлинкам.
public struct DirectorySizeCalculator: Sendable {
    public init() {}

    /// Вычисляет суммарный размер обычных файлов внутри директории (включая `.app`).
    public func calculateSize(of directoryURL: URL) async throws -> Int64 {
        try Task.checkCancellation()
        let rootURL = directoryURL.standardizedFileURL

        let work = Task.detached(priority: .utility) {
            try Self.computeSizeSync(of: rootURL)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Последовательно считает размеры набора директорий и стримит результаты.
    public func calculateAllSizes(in directoryURLs: [URL]) -> AsyncThrowingStream<(URL, Int64), Error> {
        let targets = directoryURLs.map(\.standardizedFileURL)
        return AsyncThrowingStream { continuation in
            let worker = Task.detached(priority: .utility) {
                do {
                    for url in targets {
                        try Task.checkCancellation()
                        let size = try Self.computeSizeSync(of: url)
                        continuation.yield((url, size))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                worker.cancel()
            }
        }
    }

    private static func computeSizeSync(of rootURL: URL) throws -> Int64 {
        try Task.checkCancellation()
        var rootStat = Darwin.stat()
        guard Darwin.lstat(rootURL.path, &rootStat) == 0 else {
            if errno == ENOENT {
                throw VFSError.notFound(rootURL.path)
            }
            throw VFSError.ioError("\(rootURL.path): \(String(cString: Darwin.strerror(errno)))")
        }

        let rootType = rootStat.st_mode & mode_t(S_IFMT)
        if rootType == mode_t(S_IFLNK) {
            return 0
        }
        if rootType != mode_t(S_IFDIR) {
            return Int64(rootStat.st_size)
        }

        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }

        var totalBytes: Int64 = 0
        while let element = enumerator.nextObject() {
            try Task.checkCancellation()
            guard let childURL = element as? URL else {
                continue
            }
            var st = Darwin.stat()
            guard Darwin.lstat(childURL.path, &st) == 0 else {
                continue
            }
            let type = st.st_mode & mode_t(S_IFMT)
            if type == mode_t(S_IFLNK) {
                enumerator.skipDescendants()
                continue
            }
            if type == mode_t(S_IFREG) {
                totalBytes += Int64(st.st_size)
            }
        }
        return totalBytes
    }
}
