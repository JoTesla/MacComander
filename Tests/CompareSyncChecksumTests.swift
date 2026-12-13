import Foundation
import Testing
@testable import CoreOperations

@Suite("CompareSyncChecksum Tests")
struct CompareSyncChecksumTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderCSC-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("FileCompareEngine: равные, модифицированные с внутристрочными диапазонами, вставки и удаления")
    func fileCompareDiffAndLargeInput() throws {
        let engine = FileCompareEngine()
        let left = "line1\nhello world\nremove me\nline4"
        let right = "line1\nhello swift\nline4\nadded line"

        let result = try engine.compare(leftText: left, rightText: right)
        #expect(result.rows.contains(where: { $0.status == .equal && $0.leftText == "line1" }))
        let modified = try #require(result.rows.first(where: { $0.status == .modified }))
        #expect(modified.leftChangedRange != nil)
        #expect(modified.rightChangedRange != nil)
        #expect(result.rows.contains(where: { $0.status == .deletedLeft && $0.leftText == "remove me" }))
        #expect(result.rows.contains(where: { $0.status == .insertedRight && $0.rightText == "added line" }))
        #expect(result.totalDifferences == 3)

        // Большой файл (> 5000 строк) обрабатывается быстро и без O(N*M) матрицы.
        let bigLeft = (0..<5000).map { "row_\($0)" }.joined(separator: "\n")
        var bigRightLines = (0..<5000).map { "row_\($0)" }
        bigRightLines[2500] = "row_2500_CHANGED"
        let bigResult = try engine.compare(leftText: bigLeft, rightText: bigRightLines.joined(separator: "\n"))
        #expect(bigResult.totalDifferences == 1)
    }

    @Test("DirectorySyncEngine: scan (->, <-, =, !=) и synchronize приводят к identical")
    func directorySyncScanAndApply() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)

        let sameDate = Date(timeIntervalSince1970: 1_700_000_000)
        let write: (URL, String, Date) throws -> Void = { url, text, date in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }

        try write(left.appendingPathComponent("only_left.txt"), "L", sameDate)
        try write(right.appendingPathComponent("only_right.txt"), "R", sameDate)
        try write(left.appendingPathComponent("same.txt"), "EQ", sameDate)
        try write(right.appendingPathComponent("same.txt"), "EQ", sameDate)
        try write(left.appendingPathComponent("diff.txt"), "AAA", sameDate)
        try write(right.appendingPathComponent("diff.txt"), "BBB", sameDate)

        let engine = DirectorySyncEngine()
        let initial = try await engine.scan(leftRoot: left, rightRoot: right, includeHidden: false, compareByContent: true)
        let byPath = Dictionary(initial.map { ($0.relativePath, $0) }, uniquingKeysWith: { _, b in b })

        #expect(byPath["only_left.txt"]?.status == .copyToRight)
        #expect(byPath["only_right.txt"]?.status == .copyToLeft)
        #expect(byPath["same.txt"]?.status == .identical)
        #expect(byPath["diff.txt"]?.status == .different)

        var toApply = initial
        if let idx = toApply.firstIndex(where: { $0.relativePath == "diff.txt" }) {
            toApply[idx].selectedAction = .copyToRight
        }
        let syncedResult = try await engine.synchronize(entries: toApply, leftRoot: left, rightRoot: right)
        #expect(syncedResult.copiedCount == 3)
        #expect(syncedResult.skippedConflicts.isEmpty)
        #expect(syncedResult.errors.isEmpty)

        let after = try await engine.scan(leftRoot: left, rightRoot: right, includeHidden: false, compareByContent: true)
        #expect(after.allSatisfy { $0.status == .identical })
    }

    @Test("DirectorySyncEngine: защита TOCTOU при synchronize и регистровый конфликт A.txt vs a.txt")
    func directorySyncTOCTOUAndCaseConflict() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)

        try Data("SRC".utf8).write(to: left.appendingPathComponent("new.txt"))
        try Data("CASE_L".utf8).write(to: left.appendingPathComponent("CaseFile.txt"))
        try Data("CASE_R".utf8).write(to: right.appendingPathComponent("casefile.txt"))

        let engine = DirectorySyncEngine()
        let entries = try await engine.scan(leftRoot: left, rightRoot: right)
        let byLower = Dictionary(entries.map { ($0.relativePath.lowercased(), $0) }, uniquingKeysWith: { _, b in b })
        #expect(byLower["casefile.txt"]?.status == .conflict)
        #expect(byLower["casefile.txt"]?.selectedAction == .conflict)

        // Создаём сторонний файл в приёмнике между scan и synchronize -> TOCTOU!
        let unexpectedDst = right.appendingPathComponent("new.txt")
        try Data("EXTERNAL_WRITE".utf8).write(to: unexpectedDst)

        let result = try await engine.synchronize(entries: entries, leftRoot: left, rightRoot: right)
        #expect(result.copiedCount == 0)
        #expect(result.skippedConflicts.contains("new.txt"))
        #expect(try String(contentsOf: unexpectedDst, encoding: .utf8) == "EXTERNAL_WRITE")
    }

    @Test("ChecksumEngine: точные векторы SHA256/MD5/CRC32, Path Traversal (симлинк), каталог и unreadable")
    func checksumVectorsManifestAndTraversalGuard() async throws {
        let root = try makeTempDir()
        let outside = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let file = root.appendingPathComponent("sample.txt")
        try Data("123456789".utf8).write(to: file)

        let subDir = root.appendingPathComponent("dir_entry")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let outsideFile = outside.appendingPathComponent("secret.txt")
        try Data("topsecret".utf8).write(to: outsideFile)
        let escapeLink = root.appendingPathComponent("escape.txt")
        try FileManager.default.createSymbolicLink(atPath: escapeLink.path, withDestinationPath: outsideFile.path)

        let unreadable = root.appendingPathComponent("locked.txt")
        try Data("locked".utf8).write(to: unreadable)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }

        let engine = ChecksumEngine()
        #expect(try await engine.computeHash(of: file, algorithm: .crc32) == "cbf43926")
        #expect(try await engine.computeHash(of: file, algorithm: .md5) == "25f9e794323b453885f5181f1b624d0b")
        #expect(
            try await engine.computeHash(of: file, algorithm: .sha256)
                == "15e2b0d3c33891ebb0f1ef609ec419420c20e320ce94c65fbc8c3312448eb225"
        )

        let sfvContent = try await engine.createManifest(for: [file], baseDirectory: root, algorithm: .crc32)
        let sfvURL = root.appendingPathComponent("check.sfv")
        try Data(sfvContent.utf8).write(to: sfvURL)
        let sfvResults = try await engine.verifyManifest(at: sfvURL, baseDirectory: root)
        #expect(sfvResults.first?.status == .ok)

        let shaURL = root.appendingPathComponent("check.sha256")
        let h = "15e2b0d3c33891ebb0f1ef609ec419420c20e320ce94c65fbc8c3312448eb225"
        let shaManifest = """
        \(h)  sample.txt
        0000000000000000000000000000000000000000000000000000000000000000  sample.txt
        \(h)  missing.txt
        \(h)  ../../etc/passwd
        \(h)  escape.txt
        \(h)  dir_entry
        \(h)  locked.txt
        """
        try Data(shaManifest.utf8).write(to: shaURL)

        let verified = try await engine.verifyManifest(at: shaURL, baseDirectory: root)
        #expect(verified.count == 7)
        #expect(verified[0].status == .ok)
        #expect(verified[1].status == .mismatch)
        #expect(verified[2].status == .missing)
        #expect(verified[3].status == .invalidEntry)
        #expect(verified[4].status == .invalidEntry)
        #expect(verified[5].status == .invalidEntry)
        #expect(verified[6].status == .unreadable)
    }
}
