import CoreFileSystem
import CoreModels
import Darwin
import Foundation

/// Низкоуровневые POSIX и APFS примитивы копирования с нулевыми ObjC-аллокациями на чанк.
internal enum FileCopyIO {
    static let maxBufferSize = 4 * 1024 * 1024
    static let minBufferSize = 65_536
    static let noCacheThreshold: Int64 = 32 * 1024 * 1024

    static func copyRegularFileAtomically(
        from srcURL: URL,
        to dstURL: URL,
        fileSize: Int64,
        allowClonefile: Bool,
        onChunk: (String, Int64) -> Void
    ) throws {
        try Task.checkCancellation()
        let tempURL = dstURL.deletingLastPathComponent()
            .appendingPathComponent(".mc_tmp_\(UUID().uuidString)")
        let name = srcURL.lastPathComponent
        var committed = false
        defer {
            if !committed {
                _ = Darwin.unlink(tempURL.path)
            }
        }

        if allowClonefile, Darwin.clonefile(srcURL.path, tempURL.path, 0) == 0 {
            guard Darwin.rename(tempURL.path, dstURL.path) == 0 else {
                throw posixError(errno, path: dstURL.path)
            }
            committed = true
            if fileSize > 0 {
                onChunk(name, fileSize)
            }
            return
        }
        _ = Darwin.unlink(tempURL.path)

        let srcFD = Darwin.open(srcURL.path, O_RDONLY | O_CLOEXEC)
        guard srcFD >= 0 else {
            throw posixError(errno, path: srcURL.path)
        }
        defer { _ = Darwin.close(srcFD) }

        var dstFD = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard dstFD >= 0 else {
            throw posixError(errno, path: tempURL.path)
        }
        defer {
            if dstFD >= 0 {
                _ = Darwin.close(dstFD)
            }
        }

        if fileSize >= noCacheThreshold {
            _ = Darwin.fcntl(srcFD, F_RDAHEAD, 1)
            _ = Darwin.fcntl(srcFD, F_NOCACHE, 1)
            _ = Darwin.fcntl(dstFD, F_NOCACHE, 1)
        }

        if fileSize > 0 {
            let clampedSize = Int(min(fileSize, Int64(maxBufferSize)))
            let bufSize = min(maxBufferSize, max(minBufferSize, clampedSize))
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 4096)
            defer { buffer.deallocate() }

            while true {
                try Task.checkCancellation()
                let bytesRead = try readWithEINTR(fd: srcFD, buffer: buffer, count: bufSize, path: srcURL.path)
                if bytesRead == 0 {
                    break
                }
                try writeAll(fd: dstFD, buffer: buffer, count: bytesRead, path: tempURL.path)
                onChunk(name, Int64(bytesRead))
            }
        }

        let fdToClose = dstFD
        dstFD = -1
        guard Darwin.close(fdToClose) == 0 else {
            throw posixError(errno, path: tempURL.path)
        }
        guard Darwin.rename(tempURL.path, dstURL.path) == 0 else {
            throw posixError(errno, path: dstURL.path)
        }
        committed = true
    }

    static func applyMetadata(
        from srcURL: URL,
        to dstURL: URL,
        stat st: Darwin.stat,
        isSymlink: Bool,
        xattrManager: ExtendedAttributesManager
    ) {
        if !isSymlink {
            _ = Darwin.chmod(dstURL.path, st.st_mode & 0o7777)
            var times = [st.st_atimespec, st.st_mtimespec]
            _ = Darwin.utimensat(AT_FDCWD, dstURL.path, &times, 0)
        }
        autoreleasepool {
            try? xattrManager.copyAttributes(from: srcURL, to: dstURL)
        }
    }

    static func posixError(_ code: Int32, path: String) -> VFSError {
        switch code {
        case EACCES, EPERM:
            return .permissionDenied(path)
        case ENOENT:
            return .notFound(path)
        default:
            return .ioError("\(path): \(String(cString: Darwin.strerror(code)))")
        }
    }

    private static func readWithEINTR(
        fd: Int32,
        buffer: UnsafeMutableRawPointer,
        count: Int,
        path: String
    ) throws -> Int {
        while true {
            let n = Darwin.read(fd, buffer, count)
            if n < 0 {
                if errno == EINTR {
                    continue
                }
                throw posixError(errno, path: path)
            }
            return n
        }
    }

    private static func writeAll(
        fd: Int32,
        buffer: UnsafeMutableRawPointer,
        count: Int,
        path: String
    ) throws {
        var totalWritten = 0
        while totalWritten < count {
            try Task.checkCancellation()
            let n = Darwin.write(fd, buffer.advanced(by: totalWritten), count - totalWritten)
            if n < 0 {
                if errno == EINTR {
                    continue
                }
                throw posixError(errno, path: path)
            }
            if n == 0 {
                throw VFSError.ioError(L10n.f("op.err.write_interrupted", "Прервана запись во временный файл: %@", path))
            }
            totalWritten += n
        }
    }
}
