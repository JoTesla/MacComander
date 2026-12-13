import CoreModels
import Darwin
import Foundation
import Testing
@testable import CoreOperations

@Suite("FileSearch Tests")
struct FileSearchTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderSearch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func collect(_ query: FileSearchQuery, engine: FileSearchEngine = FileSearchEngine()) async throws -> [FileItem] {
        var results: [FileItem] = []
        for try await item in engine.search(query) {
            results.append(item)
        }
        return results
    }

    @Test("Поиск по wildcard-маске и RegEx")
    func nameMaskAndRegexSearch() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("1".utf8).write(to: root.appendingPathComponent("app.log"))
        try Data("2".utf8).write(to: root.appendingPathComponent("report_2026.txt"))
        try Data("3".utf8).write(to: root.appendingPathComponent("inv_2026.txt"))
        try Data("4".utf8).write(to: root.appendingPathComponent("notes.md"))

        let wildcardQuery = FileSearchQuery(rootURL: root, namePattern: "*.log; report_*", includeDirectories: false)
        let wildcardNames = Set(try await collect(wildcardQuery).map(\.name))
        #expect(wildcardNames == Set(["app.log", "report_2026.txt"]))

        let regexQuery = FileSearchQuery(
            rootURL: root,
            namePattern: #"^inv_\d{4}\.txt$"#,
            isRegexName: true,
            includeDirectories: false
        )
        let regexNames = Set(try await collect(regexQuery).map(\.name))
        #expect(regexNames == Set(["inv_2026.txt"]))
    }

    @Test("Поиск содержимого UTF-8, Windows-1251 и слова на границе чанка")
    func contentSearchEncodingsAndChunkBoundary() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let utf8File = root.appendingPathComponent("utf8.txt")
        try Data("Привет Мир и Swift 6".utf8).write(to: utf8File)

        let cp1251File = root.appendingPathComponent("cp1251.txt")
        let cpBytes = try #require("Отчёт по продажам".data(using: .windowsCP1251))
        try cpBytes.write(to: cp1251File)

        // Создаём файл со словом точно на границе чанка (chunkSize = 64).
        let boundaryFile = root.appendingPathComponent("boundary.txt")
        let prefix = String(repeating: "A", count: 59)
        try Data((prefix + "BOUNDARY_TOKEN_END" + String(repeating: "Z", count: 32)).utf8).write(to: boundaryFile)

        let engine = FileSearchEngine(chunkSize: 64)

        let utf8CI = try await collect(
            FileSearchQuery(rootURL: root, contentQuery: "привет мир", contentEncoding: .utf8, isCaseSensitiveContent: false),
            engine: engine
        )
        #expect(utf8CI.map(\.name) == ["utf8.txt"])

        let utf8CS = try await collect(
            FileSearchQuery(rootURL: root, contentQuery: "привет мир", contentEncoding: .utf8, isCaseSensitiveContent: true),
            engine: engine
        )
        #expect(utf8CS.isEmpty)

        let cpFound = try await collect(
            FileSearchQuery(rootURL: root, contentQuery: "продаж", contentEncoding: .windows1251, isCaseSensitiveContent: false),
            engine: engine
        )
        #expect(cpFound.map(\.name) == ["cp1251.txt"])

        let boundaryFound = try await collect(
            FileSearchQuery(rootURL: root, contentQuery: "BOUNDARY_TOKEN_END", contentEncoding: .utf8, isCaseSensitiveContent: true),
            engine: engine
        )
        #expect(boundaryFound.map(\.name) == ["boundary.txt"])
    }

    @Test("Фильтры по размеру, дате, скрытым файлам и исполняемому атрибуту")
    func metadataFilters() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let small = root.appendingPathComponent("small.bin")
        let exact = root.appendingPathComponent("exact.bin")
        let large = root.appendingPathComponent("large.bin")
        let hidden = root.appendingPathComponent(".hidden.txt")
        let exec = root.appendingPathComponent("tool.sh")

        try Data(repeating: 1, count: 10).write(to: small)
        try Data(repeating: 2, count: 100).write(to: exact)
        try Data(repeating: 3, count: 500).write(to: large)
        try Data("secret".utf8).write(to: hidden)
        try Data("#!/bin/sh\n".utf8).write(to: exec)
        #expect(Darwin.chmod(exec.path, 0o755) == 0)

        let oldDate = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: small.path)

        let gt = try await collect(FileSearchQuery(rootURL: root, sizeFilter: FileSizeFilter(op: .greaterThan, bytes: 200), includeDirectories: false))
        #expect(gt.map(\.name) == ["large.bin"])

        let eq = try await collect(FileSearchQuery(rootURL: root, sizeFilter: FileSizeFilter(op: .equal, bytes: 100), includeDirectories: false))
        #expect(eq.map(\.name) == ["exact.bin"])

        let lt = try await collect(FileSearchQuery(rootURL: root, sizeFilter: FileSizeFilter(op: .lessThan, bytes: 12), includeDirectories: false))
        #expect(Set(lt.map(\.name)).contains("small.bin"))

        let byDate = try await collect(FileSearchQuery(rootURL: root, dateTo: Date(timeIntervalSince1970: 1_650_000_000), includeDirectories: false))
        #expect(byDate.map(\.name) == ["small.bin"])

        let noHidden = try await collect(FileSearchQuery(rootURL: root, includeHidden: false, includeDirectories: false))
        #expect(!noHidden.contains(where: { $0.name == ".hidden.txt" }))

        let withHidden = try await collect(FileSearchQuery(rootURL: root, includeHidden: true, includeDirectories: false))
        #expect(withHidden.contains(where: { $0.name == ".hidden.txt" }))

        let execOnly = try await collect(FileSearchQuery(rootURL: root, includeDirectories: false, onlyExecutable: true))
        #expect(execOnly.map(\.name) == ["tool.sh"])
    }

    @Test("Прерывание потребления AsyncThrowingStream отменяет поиск")
    func streamCancellationStopsSearch() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        for i in 0..<50 {
            try Data("x".utf8).write(to: root.appendingPathComponent("f_\(i).txt"))
        }

        let engine = FileSearchEngine()
        var received = 0
        for try await _ in engine.search(FileSearchQuery(rootURL: root, includeDirectories: false)) {
            received += 1
            if received == 3 {
                break
            }
        }
        #expect(received == 3)
    }
}
