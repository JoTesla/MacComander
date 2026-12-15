import CoreFileSystem
import CoreModels
import Darwin
import Foundation

/// Воркер фоновых файловых операций (копирование 1 МБ блоками, F6, F7, F8, Shift+F6).
public struct FileOperationsWorker: Sendable {
    public static let trashUnsupportedErrorPrefix = "Том не поддерживает Корзину:"

    private let copyEngine = FileCopyEngine()

    public init() {}

    /// Определяет ошибку неподдержки Корзины (характерно для сетевых томов SMB/FTP и части внешних ФС).
    public static func isTrashUnsupportedError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFeatureUnsupportedError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(ENOTSUP) || nsError.code == Int(EXDEV)) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isTrashUnsupportedError(underlying)
        }
        return false
    }

    /// Копирует список элементов в целевую директорию с разрешением конфликтов и фильтром по маске.
    public func copyItems(
        _ sources: [URL],
        to destinationDirectory: URL,
        mask: String? = nil,
        conflictPolicy: ConflictPolicySession,
        onProgress: @escaping @Sendable (OperationProgressUpdate) -> Void = { _ in }
    ) async throws {
        try await transferItems(
            sources,
            to: destinationDirectory,
            mask: mask,
            deleteSourceOnSuccess: false,
            conflictPolicy: conflictPolicy,
            onProgress: onProgress
        )
    }

    /// Перемещает элементы (`F6`): быстрый `rename` без конфликта и маски, иначе безопасное копирование+удаление.
    public func moveItems(
        _ sources: [URL],
        to destinationDirectory: URL,
        mask: String? = nil,
        conflictPolicy: ConflictPolicySession,
        onProgress: @escaping @Sendable (OperationProgressUpdate) -> Void = { _ in }
    ) async throws {
        try Task.checkCancellation()
        let destRoot = destinationDirectory.standardizedFileURL
        try FileManager.default.createDirectory(at: destRoot, withIntermediateDirectories: true)

        let matcher = makeMatcher(from: mask)
        var processedFiles = 0

        for source in sources {
            try Task.checkCancellation()
            let srcURL = source.standardizedFileURL
            let dstURL = destRoot.appendingPathComponent(srcURL.lastPathComponent)

            var st = Darwin.stat()
            guard Darwin.lstat(srcURL.path, &st) == 0 else {
                throw VFSError.notFound(srcURL.path)
            }
            if (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) {
                if copyEngine.isSameOrDescendant(target: dstURL, of: srcURL) {
                    throw VFSError.invalidLocation("Нельзя перемещать папку внутрь самой себя: \(srcURL.path)")
                }
            } else {
                try copyEngine.validateNotSameObject(sourceURL: srcURL, sourceStat: st, destinationURL: dstURL)
            }

            if matcher == nil, !copyEngine.pathExists(dstURL), Darwin.rename(srcURL.path, dstURL.path) == 0 {
                processedFiles += 1
                onProgress(
                    OperationProgressUpdate(
                        currentFileName: srcURL.lastPathComponent,
                        processedFiles: processedFiles,
                        totalFiles: sources.count,
                        processedBytes: Int64(st.st_size),
                        totalBytes: Int64(st.st_size)
                    )
                )
                continue
            }

            try await transferItems(
                [srcURL],
                to: destRoot,
                mask: mask,
                deleteSourceOnSuccess: true,
                conflictPolicy: conflictPolicy,
                onProgress: onProgress
            )
        }
    }

    /// Создаёт каталог или цепочку вложенных каталогов (`F7`: `"2026/12/Project_A"`).
    @discardableResult
    public func createDirectory(named relativePath: String, in parentURL: URL) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw VFSError.invalidLocation("Имя директории не может быть пустым")
        }
        let targetURL = parentURL.standardizedFileURL.appendingPathComponent(trimmed)
        try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)
        return targetURL.standardizedFileURL
    }

    /// Переименовывает один элемент (`Shift+F6`).
    @discardableResult
    public func renameItem(at sourceURL: URL, toNewName newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw VFSError.invalidLocation("Некорректное новое имя: \(newName)")
        }
        let src = sourceURL.standardizedFileURL
        let dst = src.deletingLastPathComponent().appendingPathComponent(trimmed)
        guard !copyEngine.pathExists(dst) else {
            throw VFSError.alreadyExists(dst.path)
        }
        guard Darwin.rename(src.path, dst.path) == 0 else {
            throw VFSError.ioError("Не удалось переименовать \(src.path): \(String(cString: Darwin.strerror(errno)))")
        }
        return dst
    }

    /// Удаляет элементы в Корзину (`F8`) или безвозвратно (`Shift+F8`).
    public func deleteItems(_ urls: [URL], moveToTrash: Bool) throws {
        let fm = FileManager.default
        for url in urls {
            try Task.checkCancellation()
            let target = url.standardizedFileURL
            if moveToTrash {
                var resultingURL: NSURL?
                do {
                    try fm.trashItem(at: target, resultingItemURL: &resultingURL)
                } catch {
                    if Self.isTrashUnsupportedError(error) {
                        throw VFSError.ioError("\(Self.trashUnsupportedErrorPrefix) \(target.lastPathComponent)")
                    }
                    throw error
                }
            } else {
                try fm.removeItem(at: target)
            }
        }
    }

    private func transferItems(
        _ sources: [URL],
        to destinationDirectory: URL,
        mask: String?,
        deleteSourceOnSuccess: Bool,
        conflictPolicy: ConflictPolicySession,
        onProgress: @escaping @Sendable (OperationProgressUpdate) -> Void
    ) async throws {
        try Task.checkCancellation()
        let destRoot = destinationDirectory.standardizedFileURL
        try FileManager.default.createDirectory(at: destRoot, withIntermediateDirectories: true)

        let matcher = makeMatcher(from: mask)
        let plan = try copyEngine.collectPlan(sources: sources, matcher: matcher)
        var processedFiles = 0
        var processedBytes: Int64 = 0

        for source in sources {
            try Task.checkCancellation()
            let srcURL = source.standardizedFileURL
            let targetURL = destRoot.appendingPathComponent(srcURL.lastPathComponent)
            try await copyEngine.copyEntry(
                from: srcURL,
                to: targetURL,
                matcher: matcher,
                conflictPolicy: conflictPolicy,
                isRootSelection: true,
                deleteSourceOnSuccess: deleteSourceOnSuccess,
                onChunk: { fileName, deltaBytes in
                    processedBytes += deltaBytes
                    onProgress(
                        OperationProgressUpdate(
                            currentFileName: fileName,
                            processedFiles: processedFiles,
                            totalFiles: plan.fileCount,
                            processedBytes: processedBytes,
                            totalBytes: plan.totalBytes
                        )
                    )
                },
                onFileFinished: { fileName in
                    processedFiles += 1
                    onProgress(
                        OperationProgressUpdate(
                            currentFileName: fileName,
                            processedFiles: processedFiles,
                            totalFiles: plan.fileCount,
                            processedBytes: processedBytes,
                            totalBytes: plan.totalBytes
                        )
                    )
                }
            )
        }
    }

    private func makeMatcher(from mask: String?) -> WildcardMaskMatcher? {
        mask.flatMap { pattern in
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : WildcardMaskMatcher(pattern: trimmed)
        }
    }
}
