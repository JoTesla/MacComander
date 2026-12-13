import AppKit
@testable import CoreModels
import Foundation
@testable import MacCommanderUI
import Testing

@Suite("Theme VSIX Security and Table Truncation Tests")
struct ThemeVSIXAndTableTests {
    @Test("Нормальный .vsix архив импортирует тему из extension/package.json")
    func importValidVSIX() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mc-test-vsix-ok-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let extDir = dir.appendingPathComponent("extension")
        try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)

        let pkg = #"{"contributes":{"themes":[{"label":"VSIX Test Theme","path":"theme.json"}]}}"#
        let theme = ##"{"name":"VSIX Test Theme","type":"dark","colors":{"editor.background":"#112233","editor.foreground":"#DDEEFF"}}"##
        try Data(pkg.utf8).write(to: extDir.appendingPathComponent("package.json"))
        try Data(theme.utf8).write(to: extDir.appendingPathComponent("theme.json"))

        let vsixURL = dir.appendingPathComponent("valid.vsix")
        _ = try ThemeCatalogService.runBsdtar(arguments: ["-a", "-cf", vsixURL.path, "-C", dir.path, "extension"])

        let service = ThemeCatalogService()
        let imported = try await service.importLocalFile(url: vsixURL)
        #expect(imported.name == "VSIX Test Theme")
        #expect(imported.cardBackground.hexString == "#112233")
    }

    @Test("Zip-Slip путь ../ и симлинки в листинге bsdtar -tvf отклоняются")
    func rejectZipSlipAndSymlinks() {
        let zipSlipListing = """
        -rw-r--r--  0 user staff   12 Dec 12 12:00 extension/package.json
        -rw-r--r--  0 user staff   12 Dec 12 12:00 ../escape.json
        """
        #expect(throws: ThemeCatalogError.self) {
            try ThemeCatalogService.validateArchiveListing(zipSlipListing)
        }

        let symlinkListing = """
        lrwxr-xr-x  0 user staff    0 Dec 12 12:00 extension/theme.json -> /etc/passwd
        """
        #expect(throws: ThemeCatalogError.self) {
            try ThemeCatalogService.validateArchiveListing(symlinkListing)
        }

        let hardlinkListing = """
        hrw-r--r--  0 user staff    0 Dec 12 12:00 extension/theme.json link to /etc/hosts
        """
        #expect(throws: ThemeCatalogError.self) {
            try ThemeCatalogService.validateArchiveListing(hardlinkListing)
        }
    }

    @Test("Реальный .vsix с симлинком наружу блокируется при импорте")
    func rejectRealVSIXWithSymlink() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mc-test-vsix-sym-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let extDir = dir.appendingPathComponent("extension")
        try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)

        let pkg = #"{"contributes":{"themes":[{"label":"Evil","path":"theme.json"}]}}"#
        try Data(pkg.utf8).write(to: extDir.appendingPathComponent("package.json"))
        try FileManager.default.createSymbolicLink(
            at: extDir.appendingPathComponent("theme.json"),
            withDestinationURL: URL(fileURLWithPath: "/etc/hosts")
        )

        let vsixURL = dir.appendingPathComponent("evil.vsix")
        _ = try ThemeCatalogService.runBsdtar(arguments: ["-a", "-cf", vsixURL.path, "-C", dir.path, "extension"])

        let service = ThemeCatalogService()
        await #expect(throws: ThemeCatalogError.self) {
            _ = try await service.importLocalFile(url: vsixURL)
        }
    }

    @Test("Большой листинг bsdtar -tvf (>1500 файлов / >80 КБ stdout) не вызывает deadlock")
    func largeArchiveListingNoDeadlock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mc-test-vsix-big-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let filesDir = dir.appendingPathComponent("extension/assets")
        try FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
        for idx in 0..<1550 {
            let name = String(format: "long_theme_asset_entry_file_%04d.txt", idx)
            try Data("x".utf8).write(to: filesDir.appendingPathComponent(name))
        }
        let vsixURL = dir.appendingPathComponent("large.vsix")
        _ = try ThemeCatalogService.runBsdtar(arguments: ["-a", "-cf", vsixURL.path, "-C", dir.path, "extension"])
        let listing = try ThemeCatalogService.runBsdtar(arguments: ["-tvf", vsixURL.path])
        #expect(listing.utf8.count > 80_000)
        try ThemeCatalogService.validateArchiveListing(listing)
    }

    @Test("Детекция конфликта closeTab и duplicateTab в AppSettingsStore")
    @MainActor
    func closeAndDuplicateShortcutConflict() {
        let suiteName = "mc.conflict.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "k")
        let shared = KeyShortcutSpec(key: "k", command: true, shift: true)
        store.setShortcut(shared, for: .closeTab)
        store.setShortcut(shared, for: .duplicateTab)

        let conflicts = store.shortcutConflicts()
        #expect(conflicts.contains { ($0.0 == .closeTab && $0.1 == .duplicateTab) || ($0.0 == .duplicateTab && $0.1 == .closeTab) })
    }

    @Test("Ячейка таблицы настроена на однострочное усечение с многоточием")
    @MainActor
    func tableCellSingleLineTruncation() throws {
        let cell = TableDragDropSupport.makeCell(identifier: NSUserInterfaceItemIdentifier("name"), fontSize: 13)
        #expect(cell.clipsToBounds)
        let tf = try #require(cell.textField)
        #expect(tf.usesSingleLineMode)
        #expect(tf.maximumNumberOfLines == 1)
        #expect(tf.lineBreakMode == .byTruncatingTail)
        #expect(tf.cell?.wraps == false)
        #expect(tf.cell?.isScrollable == false)
        #expect(tf.cell?.truncatesLastVisibleLine == true)
    }

    @Test("highlightedName сохраняет paragraphStyle с lineBreakMode == .byTruncatingTail")
    @MainActor
    func highlightedNamePreservesTruncation() throws {
        let sample = "Gemini_Generated_Image_172yyh172yyh172y.jpeg"
        let font = NSFont.systemFont(ofSize: 13)

        let emptyQuery = CommanderTableView.highlightedName(sample, query: "", baseColor: .labelColor, font: font)
        let style1 = try #require(emptyQuery.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style1.lineBreakMode == .byTruncatingTail)

        let withQuery = CommanderTableView.highlightedName(sample, query: "Image", baseColor: .labelColor, font: font)
        let style2 = try #require(withQuery.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style2.lineBreakMode == .byTruncatingTail)
    }
}
