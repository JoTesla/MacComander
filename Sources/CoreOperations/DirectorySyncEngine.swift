import CoreModels
import Darwin
import Foundation

/// Движок безопасной двусторонней синхронизации директорий (TOCTOU + регистровые конфликты APFS).
public struct DirectorySyncEngine: Sendable {
    private static let dateTolerance: TimeInterval = 1.0
    private let checksumEngine = ChecksumEngine()

    public init() {}

    /// Сканирует две директории в фоне (без перехода по симлинкам) и классифицирует расхождения.
    public func scan(
        leftRoot: URL,
        rightRoot: URL,
        includeHidden: Bool = false,
        compareByContent: Bool = false
    ) async throws -> [SyncEntry] {
        try Task.checkCancellation()
        let leftBase = leftRoot.standardizedFileURL
        let rightBase = rightRoot.standardizedFileURL
        let hasher = checksumEngine

        let work = Task.detached(priority: .userInitiated) {
            let leftFiles = try Self.collectFiles(under: leftBase, includeHidden: includeHidden)
            let rightFiles = try Self.collectFiles(under: rightBase, includeHidden: includeHidden)
            let allKeys = Set(leftFiles.keys).union(rightFiles.keys).sorted()

            var entries: [SyncEntry] = []
            entries.reserveCapacity(allKeys.count)

            for key in allKeys {
                try Task.checkCancellation()
                let lMeta = leftFiles[key]
                let rMeta = rightFiles[key]
                let displayRel = lMeta?.relPath ?? rMeta?.relPath ?? key
                let lURL = leftBase.appendingPathComponent(lMeta?.relPath ?? displayRel)
                let rURL = rightBase.appendingPathComponent(rMeta?.relPath ?? displayRel)

                let status: SyncStatus
                if lMeta != nil && rMeta == nil {
                    status = .copyToRight
                } else if lMeta == nil && rMeta != nil {
                    status = .copyToLeft
                } else if let lm = lMeta, let rm = rMeta {
                    if lm.relPath != rm.relPath {
                        // Несовпадение регистра на case-insensitive APFS -> конфликт.
                        status = .conflict
                    } else if lm.size != rm.size {
                        status = lm.date > rm.date ? .copyToRight : (rm.date > lm.date ? .copyToLeft : .different)
                    } else if compareByContent {
                        let lHash = try hasher.computeHashSync(of: lURL, algorithm: .sha256)
                        let rHash = try hasher.computeHashSync(of: rURL, algorithm: .sha256)
                        if lHash == rHash {
                            status = .identical
                        } else {
                            status = lm.date > rm.date + Self.dateTolerance ? .copyToRight
                                : (rm.date > lm.date + Self.dateTolerance ? .copyToLeft : .different)
                        }
                    } else if abs(lm.date.timeIntervalSince(rm.date)) <= Self.dateTolerance {
                        status = .identical
                    } else {
                        status = lm.date > rm.date ? .copyToRight : .copyToLeft
                    }
                } else {
                    continue
                }

                entries.append(
                    SyncEntry(
                        relativePath: displayRel,
                        leftURL: lURL,
                        rightURL: rURL,
                        leftSize: lMeta?.size,
                        rightSize: rMeta?.size,
                        leftDate: lMeta?.date,
                        rightDate: rMeta?.date,
                        status: status
                    )
                )
            }
            return entries
        }

        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Атомарно синхронизирует выбранные записи с проверкой границ корней и защитой TOCTOU.
    public func synchronize(
        entries: [SyncEntry],
        leftRoot: URL,
        rightRoot: URL
    ) async throws -> SyncExecutionResult {
        try Task.checkCancellation()
        let leftResolvedPrefix = Self.directoryPrefix(for: leftRoot)
        let rightResolvedPrefix = Self.directoryPrefix(for: rightRoot)

        let work = Task.detached(priority: .userInitiated) {
            var copied = 0
            var skipped: [String] = []
            var errors: [String] = []

            for entry in entries {
                try Task.checkCancellation()
                let action = entry.selectedAction
                guard action == .copyToRight || action == .copyToLeft else {
                    continue
                }

                let src = action == .copyToRight ? entry.leftURL : entry.rightURL
                let dst = action == .copyToRight ? entry.rightURL : entry.leftURL
                let srcPrefix = action == .copyToRight ? leftResolvedPrefix : rightResolvedPrefix
                let dstPrefix = action == .copyToRight ? rightResolvedPrefix : leftResolvedPrefix
                let preserveDate = action == .copyToRight ? entry.leftDate : entry.rightDate
                let expectedDstSize = action == .copyToRight ? entry.rightSize : entry.leftSize
                let expectedDstDate = action == .copyToRight ? entry.rightDate : entry.leftDate

                guard Self.isInsidePrefix(src, prefix: srcPrefix),
                      Self.isInsidePrefix(dst, prefix: dstPrefix) else {
                    errors.append(L10n.f("sync.err.outside_root", "Путь вне корня синхронизации: %@", entry.relativePath))
                    continue
                }

                if let expectedSize = expectedDstSize {
                    guard Self.matchesExpectedDestination(dst, size: expectedSize, date: expectedDstDate) else {
                        skipped.append(entry.relativePath)
                        continue
                    }
                }

                do {
                    let committed = try Self.copyAtomically(
                        from: src,
                        to: dst,
                        preserveDate: preserveDate,
                        requireExclusive: expectedDstSize == nil
                    )
                    if committed {
                        copied += 1
                    } else {
                        skipped.append(entry.relativePath)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    errors.append("\(entry.relativePath): \(error.localizedDescription)")
                }
            }
            return SyncExecutionResult(copiedCount: copied, skippedConflicts: skipped, errors: errors)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private struct FileMeta {
        let relPath: String
        let size: Int64
        let date: Date
    }

    private static func normalizedKey(_ relativePath: String) -> String {
        relativePath.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func directoryPrefix(for url: URL) -> String {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        return resolved.hasSuffix("/") ? resolved : resolved + "/"
    }

    private static func isInsidePrefix(_ url: URL, prefix: String) -> Bool {
        let parentResolved = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let fullResolved = parentResolved.appendingPathComponent(url.lastPathComponent).path
        return fullResolved.hasPrefix(prefix)
    }

    private static func matchesExpectedDestination(_ dst: URL, size expectedSize: Int64, date expectedDate: Date?) -> Bool {
        var st = Darwin.stat()
        guard Darwin.lstat(dst.path, &st) == 0 else { return false }
        guard Int64(st.st_size) == expectedSize else { return false }
        if let expectedDate {
            let actualDate = Date(
                timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)
                    + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
            )
            if abs(actualDate.timeIntervalSince(expectedDate)) > dateTolerance {
                return false
            }
        }
        return true
    }

    private static func collectFiles(under root: URL, includeHidden: Bool) throws -> [String: FileMeta] {
        let fm = FileManager.default
        var map: [String: FileMeta] = [:]
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: includeHidden ? [] : [.skipsHiddenFiles]
        ) else {
            return map
        }

        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            var st = Darwin.stat()
            guard Darwin.lstat(url.path, &st) == 0 else { continue }
            let type = st.st_mode & mode_t(S_IFMT)
            if type == mode_t(S_IFLNK) {
                enumerator.skipDescendants()
                continue
            }
            guard type == mode_t(S_IFREG) else { continue }
            let standardized = url.standardizedFileURL.path
            guard standardized.hasPrefix(prefix) else { continue }
            let rel = String(standardized.dropFirst(prefix.count))
            let date = Date(
                timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)
                    + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
            )
            map[normalizedKey(rel)] = FileMeta(relPath: rel, size: Int64(st.st_size), date: date)
        }
        return map
    }

    /// Возвращает `false` при `EEXIST` в режиме `requireExclusive` (TOCTOU защита).
    private static func copyAtomically(
        from src: URL,
        to dst: URL,
        preserveDate: Date?,
        requireExclusive: Bool
    ) throws -> Bool {
        let fm = FileManager.default
        let parent = dst.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let tempURL = parent.appendingPathComponent(".mc_sync_tmp_\(UUID().uuidString)")
        guard fm.createFile(atPath: tempURL.path, contents: nil) else {
            throw VFSError.ioError(L10n.f("sync.err.temp_create_failed", "Не удалось создать временный файл: %@", tempURL.path))
        }
        var committed = false
        defer {
            if !committed { try? fm.removeItem(at: tempURL) }
        }
        let reader = try FileHandle(forReadingFrom: src)
        let writer = try FileHandle(forWritingTo: tempURL)
        defer {
            try? reader.close()
            try? writer.close()
        }
        while true {
            try Task.checkCancellation()
            guard let chunk = try reader.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
            try writer.write(contentsOf: chunk)
        }
        if let preserveDate {
            try? fm.setAttributes([.modificationDate: preserveDate], ofItemAtPath: tempURL.path)
        }
        if requireExclusive {
            let rc = Darwin.renamex_np(tempURL.path, dst.path, UInt32(RENAME_EXCL))
            if rc != 0 {
                if errno == EEXIST { return false }
                throw VFSError.ioError(L10n.f("sync.err.create_failed", "Не удалось создать %@: %@", dst.path, String(cString: Darwin.strerror(errno))))
            }
        } else {
            guard Darwin.rename(tempURL.path, dst.path) == 0 else {
                throw VFSError.ioError(L10n.f("sync.err.replace_failed", "Не удалось заменить %@: %@", dst.path, String(cString: Darwin.strerror(errno))))
            }
        }
        committed = true
        return true
    }
}
