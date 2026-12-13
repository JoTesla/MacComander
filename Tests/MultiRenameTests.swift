import CoreModels
import Foundation
import Testing
@testable import CoreOperations

@Suite("MultiRename Tests")
struct MultiRenameTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderMRT-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeItem(url: URL, date: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> FileItem {
        FileItem(name: url.lastPathComponent, isDirectory: false, modificationDate: date, location: .local(url))
    }

    @Test("Плейсхолдеры [N], [N1-5], [N2-], [N-4] (Unicode), [E], [C], [YMD], [hms]")
    func placeholdersAndUnicodeSlices() {
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000) // UTC 2023-11-14
        let url1 = URL(fileURLWithPath: "/tmp/Документация.pdf")
        let url2 = URL(fileURLWithPath: "/tmp/ОтчётФинал.pdf")
        let items = [makeItem(url: url1, date: fixedDate), makeItem(url: url2, date: fixedDate)]

        let engine = MultiRenameEngine()

        let sliceRule = MultiRenameRule(
            nameTemplate: "[N1-5]_[N-4]_[C]",
            extensionTemplate: "[E]",
            counterStart: 10,
            counterStep: 5,
            counterDigits: 3,
            dateTimeSource: fixedDate
        )
        let preview = engine.buildPreview(for: items, rule: sliceRule)
        #expect(preview[0].newName == "Докум_ация_010.pdf")
        #expect(preview[1].newName == "Отчёт_инал_015.pdf")

        let tailRule = MultiRenameRule(nameTemplate: "[N2-]_[YMD]_[hms]", extensionTemplate: "[E]", dateTimeSource: fixedDate)
        let tailPreview = engine.buildPreview(for: [items[0]], rule: tailRule)
        let ymd = { let f = DateFormatter(); f.dateFormat = "yyyyMMdd"; return f.string(from: fixedDate) }()
        let hms = { let f = DateFormatter(); f.dateFormat = "HHmmss"; return f.string(from: fixedDate) }()
        #expect(tailPreview[0].newName == "окументация_\(ymd)_\(hms).pdf")
    }

    @Test("Поиск/замена (обычный и RegEx с $1) и все 5 режимов CaseTransformMode")
    func searchReplaceAndCaseModes() {
        let engine = MultiRenameEngine()
        let item = makeItem(url: URL(fileURLWithPath: "/tmp/img_2026_01.jpg"))

        let regexRule = MultiRenameRule(
            searchPattern: #"img_(\d{4})_(\d{2})"#,
            replacePattern: "photo-$2-$1",
            useRegex: true
        )
        let regexPreview = engine.buildPreview(for: [item], rule: regexRule)
        #expect(regexPreview[0].newName == "photo-01-2026.jpg")

        let invalidRegex = engine.buildPreview(for: [item], rule: MultiRenameRule(searchPattern: "[unclosed", useRegex: true))
        #expect(invalidRegex[0].errorMessage != nil)

        let text = "hello WORLD test"
        #expect(CaseTransformMode.unchanged.apply(to: text) == "hello WORLD test")
        #expect(CaseTransformMode.lowercase.apply(to: text) == "hello world test")
        #expect(CaseTransformMode.uppercase.apply(to: text) == "HELLO WORLD TEST")
        #expect(CaseTransformMode.firstUpper.apply(to: text) == "Hello world test")
        #expect(CaseTransformMode.titleCase.apply(to: text) == "Hello World Test")
    }

    @Test("Детекция коллизий в пачке, с внешним файлом и запрет недопустимых символов")
    func collisionAndValidation() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let a = root.appendingPathComponent("a.txt")
        let b = root.appendingPathComponent("b.txt")
        let external = root.appendingPathComponent("taken.txt")
        try Data("1".utf8).write(to: a)
        try Data("2".utf8).write(to: b)
        try Data("3".utf8).write(to: external)

        let engine = MultiRenameEngine()

        // Дубликат в пачке (case-insensitive)
        let dupPreview = engine.buildPreview(
            for: [makeItem(url: a), makeItem(url: b)],
            rule: MultiRenameRule(nameTemplate: "same", extensionTemplate: "txt")
        )
        #expect(dupPreview.allSatisfy { $0.hasCollision })

        // Коллизия с внешним файлом, не участвующим в переименовании
        let extPreview = engine.buildPreview(
            for: [makeItem(url: a)],
            rule: MultiRenameRule(nameTemplate: "TAKEN", extensionTemplate: "txt")
        )
        #expect(extPreview[0].hasCollision)

        // Запрет '/'
        let slashPreview = engine.buildPreview(
            for: [makeItem(url: a)],
            rule: MultiRenameRule(nameTemplate: "sub/name", extensionTemplate: "txt")
        )
        #expect(slashPreview[0].errorMessage != nil)
    }

    @Test("Двухфазный обмен A <-> B, смена регистра hello.txt -> HELLO.txt и полный Undo")
    func twoPhaseCyclicSwapCaseOnlyAndUndo() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let a = root.appendingPathComponent("a.txt")
        let b = root.appendingPathComponent("b.txt")
        let h = root.appendingPathComponent("hello.txt")
        try Data("CONTENT_A".utf8).write(to: a)
        try Data("CONTENT_B".utf8).write(to: b)
        try Data("CONTENT_H".utf8).write(to: h)

        let preview = [
            MultiRenamePreviewItem(sourceURL: a, oldName: "a.txt", newName: "b.txt"),
            MultiRenamePreviewItem(sourceURL: b, oldName: "b.txt", newName: "a.txt"),
            MultiRenamePreviewItem(sourceURL: h, oldName: "hello.txt", newName: "HELLO.txt")
        ]

        let engine = MultiRenameEngine()
        let tx = try await engine.execute(preview: preview)

        #expect(try String(contentsOf: a, encoding: .utf8) == "CONTENT_B")
        #expect(try String(contentsOf: b, encoding: .utf8) == "CONTENT_A")
        let entriesAfter = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(entriesAfter.contains("HELLO.txt"))

        try await engine.undo(tx)
        #expect(try String(contentsOf: a, encoding: .utf8) == "CONTENT_A")
        #expect(try String(contentsOf: b, encoding: .utf8) == "CONTENT_B")
        let entriesUndo = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(entriesUndo.contains("hello.txt"))
    }

    @Test("Защита TOCTOU: execute и undo не перезаписывают сторонний файл")
    func toctouProtectionOnExecuteAndUndo() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let oldURL = root.appendingPathComponent("old.txt")
        let newURL = root.appendingPathComponent("new.txt")
        try Data("ORIGINAL".utf8).write(to: oldURL)

        let engine = MultiRenameEngine()
        let preview = engine.buildPreview(
            for: [makeItem(url: oldURL)],
            rule: MultiRenameRule(nameTemplate: "new", extensionTemplate: "txt")
        )
        #expect(!preview[0].hasCollision)

        // (а) Появляется сторонний файл между buildPreview и execute.
        try Data("EXTERNAL".utf8).write(to: newURL)
        await #expect(throws: VFSError.self) {
            _ = try await engine.execute(preview: preview)
        }
        #expect(try String(contentsOf: oldURL, encoding: .utf8) == "ORIGINAL")
        #expect(try String(contentsOf: newURL, encoding: .utf8) == "EXTERNAL")

        // (б) Успешное переименование, затем появление нового файла на старом имени перед undo.
        try FileManager.default.removeItem(at: newURL)
        let tx = try await engine.execute(preview: preview)
        try Data("NEW_OCCUPANT".utf8).write(to: oldURL)

        await #expect(throws: VFSError.self) {
            try await engine.undo(tx)
        }
        #expect(try String(contentsOf: oldURL, encoding: .utf8) == "NEW_OCCUPANT")
        #expect(try String(contentsOf: newURL, encoding: .utf8) == "ORIGINAL")
    }

    @Test("Производительность annotateCollisions O(N+M) на 3000 файлах (< 1.0 с)")
    func buildPreviewPerformanceOn3000Files() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        var items: [FileItem] = []
        items.reserveCapacity(3000)
        for i in 0..<3000 {
            let url = root.appendingPathComponent("file_\(i).txt")
            try Data().write(to: url)
            items.append(makeItem(url: url))
        }

        let engine = MultiRenameEngine()
        let start = ContinuousClock.now
        let preview = engine.buildPreview(
            for: items,
            rule: MultiRenameRule(nameTemplate: "item_[C]", extensionTemplate: "[E]", counterDigits: 4)
        )
        let elapsed = ContinuousClock.now - start

        #expect(preview.count == 3000)
        #expect(preview.allSatisfy { !$0.hasCollision && $0.errorMessage == nil })
        #expect(elapsed < .seconds(1))
    }
}
