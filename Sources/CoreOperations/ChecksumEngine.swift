import CoreModels
import CryptoKit
import Darwin
import Foundation

/// Алгоритм контрольной суммы.
public enum ChecksumAlgorithm: String, CaseIterable, Codable, Sendable {
    case sha256
    case md5
    case crc32

    public var fileExtension: String {
        switch self {
        case .sha256: return "sha256"
        case .md5: return "md5"
        case .crc32: return "sfv"
        }
    }

    public var displayName: String {
        switch self {
        case .sha256: return "SHA-256"
        case .md5: return "MD5"
        case .crc32: return "CRC32 (SFV)"
        }
    }
}

/// Статус проверки одной записи манифеста.
public enum ChecksumVerificationStatus: String, Codable, Sendable {
    case ok
    case mismatch
    case missing
    case unreadable
    case invalidEntry
}

/// Результат проверки файла по манифесту контрольных сумм.
public struct ChecksumVerificationResult: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let relativePath: String
    public let expectedHash: String
    public let actualHash: String?
    public let status: ChecksumVerificationStatus

    public init(
        id: UUID = UUID(),
        relativePath: String,
        expectedHash: String,
        actualHash: String?,
        status: ChecksumVerificationStatus
    ) {
        self.id = id
        self.relativePath = relativePath
        self.expectedHash = expectedHash
        self.actualHash = actualHash
        self.status = status
    }
}

/// Потоковый движок расчёта и верификации контрольных сумм (`SHA256`, `MD5`, `CRC32/.sfv`).
public struct ChecksumEngine: Sendable {
    private static let chunkSize = 256 * 1024

    private static let crc32Table: [UInt32] = {
        (0..<256).map { i in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    public init() {}

    /// Асинхронно вычисляет хэш файла чанками (без загрузки целиком в память).
    public func computeHash(of fileURL: URL, algorithm: ChecksumAlgorithm) async throws -> String {
        try Task.checkCancellation()
        let url = fileURL.standardizedFileURL
        let work = Task.detached(priority: .userInitiated) {
            try self.computeHashSync(of: url, algorithm: algorithm)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    func computeHashSync(of fileURL: URL, algorithm: ChecksumAlgorithm) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        switch algorithm {
        case .sha256:
            var hasher = SHA256()
            while true {
                try Task.checkCancellation()
                guard let chunk = try handle.read(upToCount: Self.chunkSize), !chunk.isEmpty else { break }
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        case .md5:
            var hasher = Insecure.MD5()
            while true {
                try Task.checkCancellation()
                guard let chunk = try handle.read(upToCount: Self.chunkSize), !chunk.isEmpty else { break }
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        case .crc32:
            var crc: UInt32 = 0xFFFF_FFFF
            while true {
                try Task.checkCancellation()
                guard let chunk = try handle.read(upToCount: Self.chunkSize), !chunk.isEmpty else { break }
                for byte in chunk {
                    let idx = Int((crc ^ UInt32(byte)) & 0xFF)
                    crc = Self.crc32Table[idx] ^ (crc >> 8)
                }
            }
            return String(format: "%08x", crc ^ 0xFFFF_FFFF)
        }
    }

    /// Создаёт текст манифеста контрольных сумм для набора файлов относительно `baseDirectory`.
    public func createManifest(
        for files: [URL],
        baseDirectory: URL,
        algorithm: ChecksumAlgorithm
    ) async throws -> String {
        try Task.checkCancellation()
        let base = baseDirectory.standardizedFileURL
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        var lines: [String] = []
        lines.reserveCapacity(files.count)

        for file in files {
            try Task.checkCancellation()
            let url = file.standardizedFileURL
            let hash = try await computeHash(of: url, algorithm: algorithm)
            let rel = url.path.hasPrefix(prefix) ? String(url.path.dropFirst(prefix.count)) : url.lastPathComponent
            lines.append(algorithm == .crc32 ? "\(rel) \(hash.uppercased())" : "\(hash)  \(rel)")
        }
        return lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    /// Проверяет манифест контрольных сумм с защитой от Path Traversal (включая симлинки наружу) и ошибок чтения.
    public func verifyManifest(
        at manifestURL: URL,
        baseDirectory: URL,
        algorithm: ChecksumAlgorithm? = nil
    ) async throws -> [ChecksumVerificationResult] {
        try Task.checkCancellation()
        let resolvedBase = baseDirectory.resolvingSymlinksInPath().standardizedFileURL
        let basePrefix = resolvedBase.path.hasSuffix("/") ? resolvedBase.path : resolvedBase.path + "/"
        let resolvedAlgo = algorithm ?? detectAlgorithm(from: manifestURL)
        let content = try String(contentsOf: manifestURL, encoding: .utf8)

        var results: [ChecksumVerificationResult] = []
        for rawLine in content.split(whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }

            guard let (relPath, expected) = parseManifestLine(line, algorithm: resolvedAlgo) else {
                results.append(ChecksumVerificationResult(relativePath: line, expectedHash: "", actualHash: nil, status: .invalidEntry))
                continue
            }

            if relPath.hasPrefix("/") || relPath.contains("\\") {
                results.append(ChecksumVerificationResult(relativePath: relPath, expectedHash: expected, actualHash: nil, status: .invalidEntry))
                continue
            }

            let candidate = resolvedBase.appendingPathComponent(relPath).standardizedFileURL
            guard candidate.path.hasPrefix(basePrefix) else {
                results.append(ChecksumVerificationResult(relativePath: relPath, expectedHash: expected, actualHash: nil, status: .invalidEntry))
                continue
            }

            var st = Darwin.stat()
            guard Darwin.lstat(candidate.path, &st) == 0 else {
                results.append(ChecksumVerificationResult(relativePath: relPath, expectedHash: expected, actualHash: nil, status: .missing))
                continue
            }

            let resolvedEntry = candidate.resolvingSymlinksInPath().standardizedFileURL
            guard resolvedEntry.path.hasPrefix(basePrefix) else {
                results.append(ChecksumVerificationResult(relativePath: relPath, expectedHash: expected, actualHash: nil, status: .invalidEntry))
                continue
            }

            var targetStat = Darwin.stat()
            guard Darwin.fstatat(AT_FDCWD, resolvedEntry.path, &targetStat, 0) == 0 else {
                results.append(ChecksumVerificationResult(relativePath: relPath, expectedHash: expected, actualHash: nil, status: .missing))
                continue
            }
            guard (targetStat.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
                results.append(ChecksumVerificationResult(relativePath: relPath, expectedHash: expected, actualHash: nil, status: .invalidEntry))
                continue
            }

            do {
                let actual = try await computeHash(of: resolvedEntry, algorithm: resolvedAlgo)
                let status: ChecksumVerificationStatus = actual.lowercased() == expected.lowercased() ? .ok : .mismatch
                results.append(
                    ChecksumVerificationResult(relativePath: relPath, expectedHash: expected.lowercased(), actualHash: actual, status: status)
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                results.append(
                    ChecksumVerificationResult(relativePath: relPath, expectedHash: expected.lowercased(), actualHash: nil, status: .unreadable)
                )
            }
        }
        return results
    }

    private func detectAlgorithm(from url: URL) -> ChecksumAlgorithm {
        switch url.pathExtension.lowercased() {
        case "sfv": return .crc32
        case "md5": return .md5
        default: return .sha256
        }
    }

    private func parseManifestLine(_ line: String, algorithm: ChecksumAlgorithm) -> (String, String)? {
        if algorithm == .crc32 {
            guard let space = line.lastIndex(of: " ") else { return nil }
            let path = String(line[..<space]).trimmingCharacters(in: .whitespaces)
            let crc = String(line[line.index(after: space)...]).trimmingCharacters(in: .whitespaces)
            guard !path.isEmpty, crc.count == 8 else { return nil }
            return (path, crc)
        }
        for sep in ["  ", " *"] {
            if let range = line.range(of: sep) {
                let hash = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let path = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                guard !hash.isEmpty, !path.isEmpty else { return nil }
                return (path, hash)
            }
        }
        return nil
    }
}
