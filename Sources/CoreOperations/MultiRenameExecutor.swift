import CoreModels
import Darwin
import Foundation

/// Двухфазный исполнитель переименования и отката с защитой `RENAME_EXCL` от TOCTOU.
enum MultiRenameExecutor {
    static func performTwoPhaseRename(entries: [RenameTransactionEntry]) throws {
        try validateNoExternalCollisions(entries: entries)

        let token = UUID().uuidString
        var staged: [(tempURL: URL, entry: RenameTransactionEntry)] = []
        staged.reserveCapacity(entries.count)

        do {
            for (index, entry) in entries.enumerated() {
                try Task.checkCancellation()
                let tempURL = entry.originalURL
                    .deletingLastPathComponent()
                    .appendingPathComponent(".mc_mrt_tmp_\(token)_\(index)")
                guard Darwin.renamex_np(entry.originalURL.path, tempURL.path, UInt32(RENAME_EXCL)) == 0 else {
                    let msg = String(cString: Darwin.strerror(errno))
                    throw VFSError.ioError(L10n.f("rename.err.stage_failed", "Не удалось подготовить %@: %@", entry.originalURL.lastPathComponent, msg))
                }
                staged.append((tempURL, entry))
            }
        } catch {
            for item in staged.reversed() {
                _ = Darwin.renamex_np(item.tempURL.path, item.entry.originalURL.path, UInt32(RENAME_EXCL))
            }
            throw error
        }

        var committed: [(tempURL: URL, entry: RenameTransactionEntry)] = []
        do {
            for item in staged {
                try Task.checkCancellation()
                let rc = Darwin.renamex_np(item.tempURL.path, item.entry.renamedURL.path, UInt32(RENAME_EXCL))
                guard rc == 0 else {
                    let code = errno
                    if code == EEXIST {
                        throw VFSError.alreadyExists(L10n.f("rename.err.exists_fmt", "Файл уже существует: %@", item.entry.renamedURL.lastPathComponent))
                    }
                    let msg = String(cString: Darwin.strerror(code))
                    throw VFSError.ioError(L10n.f("rename.err.rename_to_failed", "Не удалось переименовать в %@: %@", item.entry.renamedURL.lastPathComponent, msg))
                }
                committed.append(item)
            }
        } catch {
            for item in committed.reversed() {
                _ = Darwin.renamex_np(item.entry.renamedURL.path, item.tempURL.path, UInt32(RENAME_EXCL))
            }
            for item in staged.reversed() {
                _ = Darwin.renamex_np(item.tempURL.path, item.entry.originalURL.path, UInt32(RENAME_EXCL))
            }
            throw error
        }
    }

    /// Перепроверяет на диске перед фазой 1, что ни один целевой путь не занят сторонним файлом.
    private static func validateNoExternalCollisions(entries: [RenameTransactionEntry]) throws {
        let participating = Set(entries.map { $0.originalURL.path.lowercased() })
        var seenTargets = Set<String>()
        let fm = FileManager.default

        for entry in entries {
            let targetLower = entry.renamedURL.path.lowercased()
            if !seenTargets.insert(targetLower).inserted {
                throw VFSError.alreadyExists(L10n.f("rename.err.duplicate_target", "Дубликат целевого имени: %@", entry.renamedURL.lastPathComponent))
            }
            if participating.contains(targetLower) {
                continue
            }
            let dirURL = entry.renamedURL.deletingLastPathComponent()
            let existing = (try? fm.contentsOfDirectory(atPath: dirURL.path)) ?? []
            let targetNameLower = entry.renamedURL.lastPathComponent.lowercased()
            if existing.contains(where: { $0.lowercased() == targetNameLower }) {
                throw VFSError.alreadyExists(L10n.f("rename.err.target_exists", "Целевой файл уже существует: %@", entry.renamedURL.lastPathComponent))
            }
        }
    }
}
