import CoreFileSystem
import CoreModels
import Darwin
import Foundation

/// Обновление байтового и файлового прогресса операции.
public struct OperationProgressUpdate: Sendable {
    public let currentFileName: String
    public let processedFiles: Int
    public let totalFiles: Int
    public let processedBytes: Int64
    public let totalBytes: Int64

    public init(
        currentFileName: String,
        processedFiles: Int,
        totalFiles: Int,
        processedBytes: Int64,
        totalBytes: Int64
    ) {
        self.currentFileName = currentFileName
        self.processedFiles = processedFiles
        self.totalFiles = totalFiles
        self.processedBytes = processedBytes
        self.totalBytes = totalBytes
    }
}

/// Низкоуровневый движок безопасного потокового копирования, симлинков и метаданных.
struct FileCopyEngine: Sendable {
    private let xattrManager: ExtendedAttributesManager
    let allowClonefile: Bool

    init(
        xattrManager: ExtendedAttributesManager = ExtendedAttributesManager(),
        allowClonefile: Bool = true
    ) {
        self.xattrManager = xattrManager
        self.allowClonefile = allowClonefile
    }

    /// Возвращает `true`, если элемент (и все его дети) были успешно скопированы/заменены.
    @discardableResult
    func copyEntry(
        from srcURL: URL,
        to initialDstURL: URL,
        matcher: WildcardMaskMatcher?,
        conflictPolicy: ConflictPolicySession,
        isRootSelection: Bool,
        deleteSourceOnSuccess: Bool,
        onChunk: (String, Int64) -> Void,
        onFileFinished: (String) -> Void
    ) async throws -> Bool {
        try Task.checkCancellation()
        let src = srcURL.standardizedFileURL
        let dst = initialDstURL.standardizedFileURL

        var st = Darwin.stat()
        guard Darwin.lstat(src.path, &st) == 0 else {
            throw VFSError.notFound(src.path)
        }
        let fileType = st.st_mode & mode_t(S_IFMT)
        let fm = FileManager.default

        if fileType == mode_t(S_IFDIR) {
            if isSameOrDescendant(target: dst, of: src) {
                throw VFSError.invalidLocation(L10n.f("op.err.copy_into_self", "Нельзя копировать или перемещать папку внутрь самой себя: %@", src.path))
            }
            try autoreleasepool {
                try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            }
            let children = try autoreleasepool {
                try fm.contentsOfDirectory(atPath: src.path)
            }
            var allCopied = true
            for childName in children {
                let childCopied = try await copyEntry(
                    from: src.appendingPathComponent(childName),
                    to: dst.appendingPathComponent(childName),
                    matcher: matcher,
                    conflictPolicy: conflictPolicy,
                    isRootSelection: false,
                    deleteSourceOnSuccess: deleteSourceOnSuccess,
                    onChunk: onChunk,
                    onFileFinished: onFileFinished
                )
                if !childCopied {
                    allCopied = false
                }
            }
            applyMetadata(from: src, to: dst, stat: st, isSymlink: false)
            if deleteSourceOnSuccess && allCopied {
                autoreleasepool {
                    let remaining = (try? fm.contentsOfDirectory(atPath: src.path)) ?? ["nonempty"]
                    if remaining.isEmpty {
                        try? fm.removeItem(at: src)
                    }
                }
            }
            return allCopied
        }

        if let matcher, (!isRootSelection || fileType == mode_t(S_IFREG)), !matcher.matches(src.lastPathComponent) {
            return false
        }

        try validateNotSameObject(sourceURL: src, sourceStat: st, destinationURL: dst)

        guard let finalDstURL = try await resolveDestination(
            sourceURL: src,
            sourceStat: st,
            initialDstURL: dst,
            conflictPolicy: conflictPolicy
        ) else {
            onFileFinished(src.lastPathComponent)
            return false
        }

        if fileType == mode_t(S_IFLNK) {
            try copySymlinkAtomically(from: src, to: finalDstURL)
            applyMetadata(from: src, to: finalDstURL, stat: st, isSymlink: true)
        } else {
            try FileCopyIO.copyRegularFileAtomically(
                from: src,
                to: finalDstURL,
                fileSize: Int64(st.st_size),
                allowClonefile: allowClonefile,
                onChunk: onChunk
            )
            applyMetadata(from: src, to: finalDstURL, stat: st, isSymlink: false)
        }

        if deleteSourceOnSuccess {
            try autoreleasepool {
                try fm.removeItem(at: src)
            }
        }
        onFileFinished(src.lastPathComponent)
        return true
    }

    func validateNotSameObject(sourceURL: URL, sourceStat: Darwin.stat, destinationURL: URL) throws {
        if sourceURL.standardizedFileURL.path == destinationURL.standardizedFileURL.path {
            throw VFSError.invalidLocation(L10n.f("op.err.same_object", "Нельзя копировать или перемещать объект сам на себя: %@", sourceURL.path))
        }
        var dstStat = Darwin.stat()
        if Darwin.lstat(destinationURL.path, &dstStat) == 0,
           dstStat.st_dev == sourceStat.st_dev,
           dstStat.st_ino == sourceStat.st_ino {
            throw VFSError.invalidLocation(L10n.f("op.err.same_object", "Нельзя копировать или перемещать объект сам на себя: %@", sourceURL.path))
        }
    }

    func isSameOrDescendant(target: URL, of source: URL) -> Bool {
        let srcPath = source.standardizedFileURL.path
        let dstPath = target.standardizedFileURL.path
        if srcPath == "/" {
            return dstPath.hasPrefix("/")
        }
        return dstPath == srcPath || dstPath.hasPrefix(srcPath + "/")
    }

    func collectPlan(sources: [URL], matcher: WildcardMaskMatcher?) throws -> (fileCount: Int, totalBytes: Int64) {
        let fm = FileManager.default
        var count = 0
        var bytes: Int64 = 0
        for source in sources {
            try Task.checkCancellation()
            var st = Darwin.stat()
            guard Darwin.lstat(source.path, &st) == 0 else { continue }
            let type = st.st_mode & mode_t(S_IFMT)
            if type == mode_t(S_IFDIR) {
                if let enumerator = fm.enumerator(at: source, includingPropertiesForKeys: nil) {
                    while let child = autoreleasepool(invoking: { enumerator.nextObject() as? URL }) {
                        autoreleasepool {
                            var cst = Darwin.stat()
                            guard Darwin.lstat(child.path, &cst) == 0 else { return }
                            let ctype = cst.st_mode & mode_t(S_IFMT)
                            if ctype == mode_t(S_IFLNK) {
                                enumerator.skipDescendants()
                                count += 1
                            } else if ctype == mode_t(S_IFREG),
                                      matcher == nil || matcher?.matches(child.lastPathComponent) == true {
                                count += 1
                                bytes += Int64(cst.st_size)
                            }
                        }
                    }
                }
            } else {
                count += 1
                bytes += Int64(st.st_size)
            }
        }
        return (count, bytes)
    }

    func pathExists(_ url: URL) -> Bool {
        var st = Darwin.stat()
        return Darwin.lstat(url.path, &st) == 0
    }

    private func resolveDestination(
        sourceURL: URL,
        sourceStat: Darwin.stat,
        initialDstURL: URL,
        conflictPolicy: ConflictPolicySession
    ) async throws -> URL? {
        guard pathExists(initialDstURL) else { return initialDstURL }
        var dstStat = Darwin.stat()
        Darwin.lstat(initialDstURL.path, &dstStat)
        let conflict = FileConflict(
            sourceURL: sourceURL,
            destinationURL: initialDstURL,
            sourceSize: Int64(sourceStat.st_size),
            destinationSize: Int64(dstStat.st_size),
            sourceDate: modDate(from: sourceStat),
            destinationDate: modDate(from: dstStat),
            isDirectory: (dstStat.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        )
        switch try await conflictPolicy.resolve(conflict) {
        case .skip, .skipAll:
            return nil
        case .replace, .replaceAll, .overwriteOlder:
            return initialDstURL
        case .rename(let newName):
            return initialDstURL.deletingLastPathComponent().appendingPathComponent(newName)
        }
    }

    private func copySymlinkAtomically(from srcURL: URL, to dstURL: URL) throws {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let len = Darwin.readlink(srcURL.path, &buffer, buffer.count - 1)
        guard len >= 0 else { throw VFSError.ioError("readlink failed: \(srcURL.path)") }
        let target = String(decoding: buffer.prefix(len).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let tempURL = dstURL.deletingLastPathComponent().appendingPathComponent(".mc_tmp_\(UUID().uuidString)")
        guard Darwin.symlink(target, tempURL.path) == 0 else {
            throw VFSError.ioError("symlink failed: \(dstURL.path)")
        }
        guard Darwin.rename(tempURL.path, dstURL.path) == 0 else {
            try? FileManager.default.removeItem(at: tempURL)
            throw VFSError.ioError("rename symlink failed: \(dstURL.path)")
        }
    }

    private func applyMetadata(from srcURL: URL, to dstURL: URL, stat st: Darwin.stat, isSymlink: Bool) {
        FileCopyIO.applyMetadata(
            from: srcURL,
            to: dstURL,
            stat: st,
            isSymlink: isSymlink,
            xattrManager: xattrManager
        )
    }

    private func modDate(from st: Darwin.stat) -> Date {
        Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0)
    }
}
