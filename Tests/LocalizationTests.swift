import CoreFileSystem
import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Localization & External .lang Pack Tests", .serialized)
struct LocalizationTests {

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MC-L10n-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("LangFileParser: разбор key=value, комментариев, BOM, кавычек, escape и round-trip")
    func langFileParserRoundTrip() {
        let raw = """
        \u{FEFF}# Comment
        ; Semicolon comment
        // Slash comment

        _meta.code = de
        _meta.name = Deutsch
        _meta.english_name = German

        app.title = MacComander
        formula.eq = "a = b + c"
        multiline.text = Line 1\\nLine 2\\tOK
        escaped.slash = C:\\\\Users\\\\Test
        broken_line_without_equals
        = ignored_empty_key
        """
        let parsed = LangFileParser.parse(raw, fallbackCode: "xx")
        #expect(parsed.code == "de")
        #expect(parsed.displayName == "Deutsch")
        #expect(parsed.englishName == "German")
        #expect(parsed.strings["app.title"] == "MacComander")
        #expect(parsed.strings["formula.eq"] == "a = b + c")
        #expect(parsed.strings["multiline.text"] == "Line 1\nLine 2\tOK")
        #expect(parsed.strings["escaped.slash"] == "C:\\Users\\Test")
        #expect(parsed.strings.count == 4)

        let serialized = LangFileParser.serialize(
            metaCode: parsed.code,
            displayName: parsed.displayName,
            englishName: parsed.englishName,
            strings: parsed.strings
        )
        let reparsed = LangFileParser.parse(serialized, fallbackCode: "xx")
        #expect(reparsed == parsed)
    }

    @Test("100% паритет ключей между встроенными ru.lang и en.lang и отсутствие пустых значений")
    func builtinRuAndEnKeyParity() {
        let manager = LocalizationManager.shared
        let ruKeys = manager.allKeys(for: "ru")
        let enKeys = manager.allKeys(for: "en")

        #expect(!ruKeys.isEmpty)
        #expect(ruKeys == enKeys)

        defer { manager.setLanguage("ru") }
        manager.setLanguage("ru")
        for key in ruKeys {
            #expect(!manager.text(key).isEmpty, "Пустое значение в ru.lang для ключа: \(key)")
        }
        manager.setLanguage("en")
        for key in enKeys {
            #expect(!manager.text(key).isEmpty, "Пустое значение в en.lang для ключа: \(key)")
        }
    }

    @Test("Живое переключение ru <-> en и сохранение appLanguageCode в UserDefaults")
    @MainActor
    func liveLanguageSwitchAndPersistence() {
        let suite = "MC-L10n-Store-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            LocalizationManager.shared.setLanguage("ru")
        }

        let store = AppSettingsStore(defaults: defaults, storageKey: "l10n.settings")
        #expect(store.appLanguageCode == "ru")
        #expect(ToolbarItemID.showHidden.title == "Скрытые")
        #expect(ToolbarItemID.syncPanels.title == "Синхр. путь")
        #expect(ToolbarItemID.syncPanels.symbolName == "arrow.left.arrow.right.square")
        #expect(ToolbarItemID.syncDirs.symbolName == "arrow.triangle.2.circlepath")
        #expect(ToolbarItemID.diskAnalyzer.title == "Диск")
        #expect(InterfaceScale.compact.displayName == "Компактный")
        #expect(SettingsTab.toolbar.localizedTitle == "Кнопки тулбара")

        let prevRevision = store.localizationRevision
        store.appLanguageCode = "en"
        #expect(store.localizationRevision > prevRevision)
        #expect(ToolbarItemID.showHidden.title == "Hidden")
        #expect(ToolbarItemID.syncPanels.title == "Sync Path")
        #expect(ToolbarItemID.diskAnalyzer.title == "Disk")
        #expect(InterfaceScale.compact.displayName == "Compact")
        #expect(SettingsTab.toolbar.localizedTitle == "Toolbar Buttons")
        #expect(L10n.f("status_bar.selected", nil, 3, 10, "4 KB") == "Selected 3 of 10 files (4 KB)")

        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "l10n.settings")
        #expect(reloaded.appLanguageCode == "en")
        #expect(ToolbarItemID.terminal.title == "Terminal")

        // Откат на русский восстанавливает прежние строки
        reloaded.appLanguageCode = "ru"
        #expect(ToolbarItemID.terminal.title == "Терминал")
    }

    @Test("Импорт пользовательского .lang, fallback на en/ru и перекрытие встроенного ключа")
    func customUserPackImportOverrideAndFallback() throws {
        let builtinDir = try makeTempDir("Builtin")
        let userDir = try makeTempDir("User")
        let sourceDir = try makeTempDir("Source")
        defer {
            try? FileManager.default.removeItem(at: builtinDir)
            try? FileManager.default.removeItem(at: userDir)
            try? FileManager.default.removeItem(at: sourceDir)
        }

        try """
        _meta.code = ru
        _meta.name = Русский
        _meta.english_name = Russian
        greeting = Привет
        only_in_ru = Только RU
        """.write(to: builtinDir.appendingPathComponent("ru.lang"), atomically: true, encoding: .utf8)

        try """
        _meta.code = en
        _meta.name = English
        _meta.english_name = English
        greeting = Hello
        only_in_en = Only EN
        """.write(to: builtinDir.appendingPathComponent("en.lang"), atomically: true, encoding: .utf8)

        let manager = LocalizationManager(builtinDirectoryURL: builtinDir, userDirectoryURL: userDir)
        #expect(manager.availableLanguages.map(\.code) == ["ru", "en"])

        let germanSource = sourceDir.appendingPathComponent("de.lang")
        try """
        _meta.code = de
        _meta.name = Deutsch
        _meta.english_name = German
        greeting = Hallo
        """.write(to: germanSource, atomically: true, encoding: .utf8)

        let imported = try manager.importLanguageFile(from: germanSource)
        #expect(imported.code == "de")
        #expect(imported.isUserProvided)
        manager.setLanguage("de")
        #expect(manager.text("greeting") == "Hallo")
        // Fallback цепочка: de -> en -> ru
        #expect(manager.text("only_in_en") == "Only EN")
        #expect(manager.text("only_in_ru") == "Только RU")

        // Пользовательский en.lang перекрывает встроенный ключ, сохраняя остальные
        let customEn = sourceDir.appendingPathComponent("en.lang")
        try """
        _meta.code = en
        _meta.name = English (Custom)
        _meta.english_name = English
        greeting = Howdy
        """.write(to: customEn, atomically: true, encoding: .utf8)
        _ = try manager.importLanguageFile(from: customEn)
        manager.setLanguage("en")
        #expect(manager.text("greeting") == "Howdy")
        #expect(manager.text("only_in_en") == "Only EN")

        // Пустой .lang файл отклоняется явной ошибкой
        let emptyFile = sourceDir.appendingPathComponent("empty.lang")
        try "# only comments\n".write(to: emptyFile, atomically: true, encoding: .utf8)
        #expect(throws: LocalizationError.self) {
            _ = try manager.importLanguageFile(from: emptyFile)
        }
    }

    @Test("L10n.formatBytes следует выбранному языку интерфейса (GB/B vs ГБ/Б)")
    func formatBytesFollowsSelectedAppLanguage() {
        let manager = LocalizationManager.shared
        defer { manager.setLanguage("ru") }

        manager.setLanguage("en")
        #expect(L10n.formatBytes(124_550_000_000) == "124.55 GB")
        #expect(L10n.formatBytes(512) == "512 B")
        #expect(L10n.formatBytes(1_500) == "1.5 KB")
        #expect(L10n.formatBytes(12_000_000) == "12 MB")

        manager.setLanguage("ru")
        #expect(L10n.formatBytes(124_550_000_000) == "124.55 ГБ")
        #expect(L10n.formatBytes(512) == "512 Б")
    }

    @Test("VolumeEntry.displayName локализует системный том .home по выбранному языку")
    func volumeHomeDisplayNameFollowsLanguage() {
        let manager = LocalizationManager.shared
        defer { manager.setLanguage("ru") }

        let home = VolumeEntry(
            url: URL(fileURLWithPath: "/Users/test"),
            name: "Домой",
            kind: .home,
            availableBytes: 0,
            totalBytes: 0
        )
        let ext = VolumeEntry(
            url: URL(fileURLWithPath: "/Volumes/SSD"),
            name: "SSD",
            kind: .external,
            availableBytes: 0,
            totalBytes: 0
        )

        manager.setLanguage("en")
        #expect(home.displayName == "Home")
        #expect(ext.displayName == "SSD")

        manager.setLanguage("ru")
        #expect(home.displayName == "Домой")
        #expect(ext.displayName == "SSD")
    }
}
