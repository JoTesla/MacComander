import CoreModels
import Darwin
import Foundation

/// VFS-провайдер для работы с архивами `.zip`, `.tar`, `.tgz`, `.gz`, `.7z`.
public struct ArchiveVFSProvider: VFSProvider, Sendable {
    private let runner: ArchiveProcessRunner

    public init(runner: ArchiveProcessRunner = ArchiveProcessRunner()) {
        self.runner = runner
    }

    /// Проверяет, что относительный путь внутри архива не содержит Zip-Slip (`..`, `/`, `\`).
    public static func isSafeArchivePath(_ rawPath: String) -> Bool {
        ArchiveListingParser.isSafeArchivePath(rawPath)
    }

    public func listDirectory(at location: VFSLocation, includeHidden: Bool) async throws -> [FileItem] {
        guard case .archive(let archiveURL, let rawInner) = location else {
            throw VFSError.invalidLocation(L10n.f("archive.err.expected_archive_path", "Ожидался путь внутри архива: %@", location.displayPath))
        }
        guard let format = ArchiveFormat.detect(url: archiveURL) else {
            throw VFSError.archiveCorrupted(archiveURL.path)
        }

        let normalizedInner = ArchiveListingParser.normalizeInnerPath(rawInner)
        let rawEntries = try await readAllEntries(archiveURL: archiveURL, format: format)

        var items: [FileItem] = []
        if normalizedInner.isEmpty {
            items.append(FileItem.parentEntry(at: .local(archiveURL.deletingLastPathComponent())))
        } else {
            let parentInner = normalizedInner.split(separator: "/").dropLast().joined(separator: "/")
            items.append(FileItem.parentEntry(at: .archive(archiveURL: archiveURL, innerPath: parentInner)))
        }

        let prefix = normalizedInner.isEmpty ? "" : "\(normalizedInner)/"
        var seenDirs = Set<String>()
        var seenFiles = Set<String>()

        for entry in rawEntries {
            let cleaned = ArchiveListingParser.stripLeadingDotSlash(entry.path)
            guard !cleaned.isEmpty, cleaned.hasPrefix(prefix) else { continue }
            let remainder = String(cleaned.dropFirst(prefix.count))
            guard !remainder.isEmpty, let first = remainder.split(separator: "/", omittingEmptySubsequences: true).first else {
                continue
            }
            let name = String(first)
            let isHidden = name.hasPrefix(".")
            if !includeHidden && isHidden { continue }
            let partsCount = remainder.split(separator: "/", omittingEmptySubsequences: true).count
            let childInner = prefix + name
            if partsCount > 1 || entry.isDirectory {
                guard seenDirs.insert(name).inserted else { continue }
                items.append(FileItem(
                    name: name, isDirectory: true, isSymlink: false, isHidden: isHidden,
                    size: nil, permissions: FilePermissions(mode: 0o040755),
                    location: .archive(archiveURL: archiveURL, innerPath: childInner)
                ))
            } else {
                guard seenFiles.insert(name).inserted else { continue }
                items.append(FileItem(
                    name: name, isDirectory: false, isSymlink: entry.isSymlink, isHidden: isHidden,
                    size: entry.size, permissions: FilePermissions(mode: entry.isSymlink ? 0o120777 : 0o100644),
                    location: .archive(archiveURL: archiveURL, innerPath: childInner)
                ))
            }
        }
        return items
    }

    public func metadata(for location: VFSLocation) async throws -> FileItem {
        guard case .archive(let archiveURL, let rawInner) = location else {
            throw VFSError.invalidLocation(location.displayPath)
        }
        let cleaned = ArchiveListingParser.normalizeInnerPath(rawInner)
        let comps = cleaned.split(separator: "/")
        let parentInner = comps.dropLast().joined(separator: "/")
        let targetName = comps.last.map(String.init) ?? ""
        let list = try await listDirectory(at: .archive(archiveURL: archiveURL, innerPath: parentInner), includeHidden: true)
        guard let found = list.first(where: { $0.name == targetName }) else {
            throw VFSError.notFound(location.displayPath)
        }
        return found
    }

    /// Извлекает элемент из архива в локальный каталог с защитой от Zip-Slip и перезаписи.
    public func copyOut(item: FileItem, to destinationDirectory: URL, overwrite: Bool = false) async throws {
        guard case .archive(let archiveURL, let rawInner) = item.location else {
            throw VFSError.invalidLocation(item.location.displayPath)
        }
        guard let format = ArchiveFormat.detect(url: archiveURL) else {
            throw VFSError.archiveCorrupted(archiveURL.path)
        }

        let entries = try await readAllEntries(archiveURL: archiveURL, format: format)
        try ArchiveListingParser.validateEntriesSafe(entries)

        let fm = FileManager.default
        let dest = destinationDirectory.standardizedFileURL
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let inner = ArchiveListingParser.normalizeInnerPath(rawInner)

        if !overwrite {
            try ArchiveListingParser.checkNoExistingTargets(entries: entries, inner: inner, destination: dest)
        }

        switch format {
        case .zip, .tar, .tgz:
            var args = ["-xf", archiveURL.path, "-C", dest.path]
            if !inner.isEmpty { args.append("--"); args.append(inner) }
            let result = try await runner.run(executablePath: ArchiveProcessRunner.bsdtarPath, arguments: args)
            guard result.exitCode == 0 else { throw VFSError.archiveCorrupted(result.stderrString) }
        case .gz:
            try await extractGzip(archiveURL: archiveURL, to: dest, overwrite: overwrite)
        case .sevenZip:
            guard ArchiveProcessRunner.isSevenZipAvailable else {
                throw VFSError.unsupportedOperation(L10n.t("archive.err.7z_missing", "7z не установлен"))
            }
            var args = ["x", overwrite ? "-aoa" : "-aos", "-y", "-o\(dest.path)", "--", archiveURL.path]
            if !inner.isEmpty { args.append(inner) }
            let result = try await runner.run(executablePath: ArchiveProcessRunner.sevenZipPath, arguments: args)
            guard result.exitCode == 0 else { throw VFSError.archiveCorrupted(result.stderrString) }
        }
    }

    /// Добавляет локальный файл или папку в архив без потери существующего содержимого.
    public func copyIn(localSourceURL: URL, to location: VFSLocation) async throws {
        guard case .archive(let archiveURL, let rawInner) = location else {
            throw VFSError.invalidLocation(location.displayPath)
        }
        guard let format = ArchiveFormat.detect(url: archiveURL) else {
            throw VFSError.archiveCorrupted(archiveURL.path)
        }
        if format.isReadOnly {
            throw VFSError.unsupportedOperation(L10n.t("archive.err.gz_readonly", "Добавление файлов в .gz не поддерживается"))
        }

        let inner = ArchiveListingParser.normalizeInnerPath(rawInner)
        if !inner.isEmpty && !Self.isSafeArchivePath(inner) {
            throw VFSError.invalidLocation(L10n.f("archive.err.unsafe_dest", "Небезопасный путь назначения в архиве: %@", inner))
        }
        let src = localSourceURL.standardizedFileURL
        let fm = FileManager.default
        let archiveExists = fm.fileExists(atPath: archiveURL.path)

        if format == .tgz {
            try await copyInTgz(src: src, archiveURL: archiveURL, inner: inner, archiveExists: archiveExists)
            return
        }

        let workingDir: URL
        let entryArg: String
        var tempStage: URL?
        defer { if let tempStage { try? fm.removeItem(at: tempStage) } }

        if inner.isEmpty {
            workingDir = src.deletingLastPathComponent()
            entryArg = src.lastPathComponent
        } else {
            let stage = fm.temporaryDirectory.appendingPathComponent("mc_stage_\(UUID().uuidString)")
            tempStage = stage
            let targetDir = stage.appendingPathComponent(inner)
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: targetDir.appendingPathComponent(src.lastPathComponent))
            workingDir = stage
            entryArg = "\(inner)/\(src.lastPathComponent)"
        }

        let result: ArchiveProcessResult
        switch format {
        case .zip:
            result = try await runner.run(
                executablePath: ArchiveProcessRunner.zipPath,
                arguments: ["-r", archiveURL.path, "--", entryArg],
                currentDirectory: workingDir
            )
        case .tar:
            let flag = archiveExists ? "-rf" : "-cf"
            result = try await runner.run(
                executablePath: ArchiveProcessRunner.bsdtarPath,
                arguments: [flag, archiveURL.path, "-C", workingDir.path, "--", entryArg]
            )
        case .sevenZip:
            guard ArchiveProcessRunner.isSevenZipAvailable else {
                throw VFSError.unsupportedOperation(L10n.t("archive.err.7z_missing", "7z не установлен"))
            }
            result = try await runner.run(
                executablePath: ArchiveProcessRunner.sevenZipPath,
                arguments: ["a", archiveURL.path, "--", entryArg],
                currentDirectory: workingDir
            )
        case .tgz, .gz:
            throw VFSError.unsupportedOperation(L10n.t("archive.err.format_unsupported", "Формат не поддерживается"))
        }
        guard result.exitCode == 0 else { throw VFSError.ioError(result.stderrString) }
    }

    public func createDirectory(named name: String, in parent: VFSLocation) async throws -> VFSLocation {
        throw VFSError.unsupportedOperation(L10n.t("archive.err.mkdir_unsupported", "Создание папок напрямую внутри архива не поддерживается"))
    }

    public func deleteItem(at location: VFSLocation) async throws {
        throw VFSError.unsupportedOperation(L10n.t("archive.err.delete_unsupported", "Удаление отдельных записей архива не поддерживается"))
    }

    public func renameItem(at location: VFSLocation, to newName: String) async throws -> VFSLocation {
        throw VFSError.unsupportedOperation(L10n.t("archive.err.rename_unsupported", "Переименование внутри архива не поддерживается"))
    }

    public func exists(at location: VFSLocation) async -> Bool {
        (try? await metadata(for: location)) != nil
    }

    private func extractGzip(archiveURL: URL, to dest: URL, overwrite: Bool) async throws {
        let baseName = archiveURL.deletingPathExtension().lastPathComponent
        let outURL = dest.appendingPathComponent(baseName)
        let tmpURL = dest.appendingPathComponent(".mc_gz_tmp_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let result = try await runner.runToFile(
            executablePath: ArchiveProcessRunner.gzipPath,
            arguments: ["-dc", "--", archiveURL.path],
            outputFileURL: tmpURL
        )
        guard result.exitCode == 0 else { throw VFSError.archiveCorrupted(result.stderrString) }

        let status = overwrite
            ? Darwin.rename(tmpURL.path, outURL.path)
            : Darwin.renamex_np(tmpURL.path, outURL.path, UInt32(RENAME_EXCL))
        if status != 0 {
            if errno == EEXIST { throw VFSError.alreadyExists(outURL.path) }
            throw VFSError.ioError(String(cString: strerror(errno)))
        }
    }

    private func copyInTgz(src: URL, archiveURL: URL, inner: String, archiveExists: Bool) async throws {
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("mc_tgz_\(UUID().uuidString)")
        let tmpArchive = archiveURL.deletingLastPathComponent().appendingPathComponent(".mc_tgz_tmp_\(UUID().uuidString).tgz")
        defer {
            try? fm.removeItem(at: stage)
            try? fm.removeItem(at: tmpArchive)
        }
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)

        if archiveExists {
            let existing = try await readAllEntries(archiveURL: archiveURL, format: .tgz)
            try ArchiveListingParser.validateEntriesSafe(existing)
            let extractRes = try await runner.run(
                executablePath: ArchiveProcessRunner.bsdtarPath,
                arguments: ["-xf", archiveURL.path, "-C", stage.path]
            )
            guard extractRes.exitCode == 0 else { throw VFSError.archiveCorrupted(extractRes.stderrString) }
        }

        let targetDir = inner.isEmpty ? stage : stage.appendingPathComponent(inner)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let targetURL = targetDir.appendingPathComponent(src.lastPathComponent)
        if fm.fileExists(atPath: targetURL.path) { try fm.removeItem(at: targetURL) }
        try fm.copyItem(at: src, to: targetURL)

        let packRes = try await runner.run(
            executablePath: ArchiveProcessRunner.bsdtarPath,
            arguments: ["-czf", tmpArchive.path, "-C", stage.path, "."]
        )
        guard packRes.exitCode == 0 else { throw VFSError.ioError(packRes.stderrString) }
        if archiveExists {
            _ = try fm.replaceItemAt(archiveURL, withItemAt: tmpArchive)
        } else if Darwin.rename(tmpArchive.path, archiveURL.path) != 0 {
            throw VFSError.ioError(String(cString: strerror(errno)))
        }
    }

    private func readAllEntries(archiveURL: URL, format: ArchiveFormat) async throws -> [ArchiveRawEntry] {
        switch format {
        case .gz:
            let virtualName = archiveURL.deletingPathExtension().lastPathComponent
            let attrs = try? FileManager.default.attributesOfItem(atPath: archiveURL.path)
            return [ArchiveRawEntry(path: virtualName, isDirectory: false, isSymlink: false, size: (attrs?[.size] as? Int64) ?? 0)]
        case .zip, .tar, .tgz:
            let res = try await runner.run(executablePath: ArchiveProcessRunner.bsdtarPath, arguments: ["-tvf", archiveURL.path])
            guard res.exitCode == 0 else { throw VFSError.archiveCorrupted(res.stderrString) }
            return ArchiveListingParser.parseBsdtarListing(res.stdoutString)
        case .sevenZip:
            guard ArchiveProcessRunner.isSevenZipAvailable else { throw VFSError.unsupportedOperation(L10n.t("archive.err.7z_missing", "7z не установлен")) }
            let res = try await runner.run(executablePath: ArchiveProcessRunner.sevenZipPath, arguments: ["l", "-slt", "--", archiveURL.path])
            guard res.exitCode == 0 else { throw VFSError.archiveCorrupted(res.stderrString) }
            return ArchiveListingParser.parseSevenZipListing(res.stdoutString)
        }
    }
}
