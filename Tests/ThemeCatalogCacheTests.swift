import CoreModels
import Foundation
@testable import MacComanderUI
import os
import Testing

private final class MockITerm2CatalogFetcher: ThemeNetworkFetching, Sendable {
    private let responses = OSAllocatedUnfairLock<[String]>(initialState: [])

    init(fileNamesQueue: [[String]]) {
        let encoded = fileNamesQueue.map { names in
            let entries = names.map { "{\"name\":\"\($0)\"}" }.joined(separator: ",")
            return "[\(entries)]"
        }
        responses.withLock { $0 = encoded }
    }

    func fetchData(from url: URL) async throws -> Data {
        let json = responses.withLock { queue -> String in
            guard !queue.isEmpty else { return "[]" }
            return queue.removeFirst()
        }
        return Data(json.utf8)
    }
}

private final class MockRawPayloadFetcher: ThemeNetworkFetching, Sendable {
    private let payload: Data

    init(_ jsonString: String) {
        self.payload = Data(jsonString.utf8)
    }

    func fetchData(from url: URL) async throws -> Data {
        payload
    }
}

@Suite("Theme Catalog Cache Tests")
struct ThemeCatalogCacheTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mc-theme-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func sampleItem(id: String, name: String, source: ThemeCatalogSource) -> ThemeCatalogItem {
        ThemeCatalogItem(
            id: id,
            name: name,
            subtitle: source.rawValue,
            source: source,
            downloadURL: URL(string: "https://example.com/\(id).json")!,
            isVSIX: source == .openVSX
        )
    }

    @Test("ThemeCatalogCacheStore: списки iTerm2 и Open VSX сохраняются и читаются независимо")
    func catalogSaveAndReloadPerSource() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let itermItems = [
            sampleItem(id: "gh.Nord.json", name: "Nord", source: .iterm2GitHub),
            sampleItem(id: "gh.Dracula.json", name: "Dracula", source: .iterm2GitHub)
        ]
        let ovsxItems = [
            sampleItem(id: "ovsx.github.GitHub", name: "GitHub Theme", source: .openVSX)
        ]

        let writer = ThemeCatalogCacheStore(cacheDirectory: tempDir)
        try await writer.saveCatalog(itermItems, for: .iterm2GitHub)
        try await writer.saveCatalog(ovsxItems, for: .openVSX)

        let reader = ThemeCatalogCacheStore(cacheDirectory: tempDir)
        let loadedITerm = await reader.loadCatalog(for: .iterm2GitHub)
        let loadedOVSX = await reader.loadCatalog(for: .openVSX)

        #expect(loadedITerm?.items == itermItems)
        #expect(loadedOVSX?.items == ovsxItems)
    }

    @Test("ThemeCatalogCacheStore: mergeExisting объединяет результаты поиска Open VSX без дубликатов")
    func catalogMergeExistingPreservesPreviousItems() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ThemeCatalogCacheStore(cacheDirectory: tempDir)
        let a = sampleItem(id: "ovsx.a", name: "Alpha", source: .openVSX)
        let b = sampleItem(id: "ovsx.b", name: "Beta", source: .openVSX)
        try await store.saveCatalog([a, b], for: .openVSX)

        let bUpdated = ThemeCatalogItem(
            id: "ovsx.b",
            name: "Beta Updated",
            subtitle: "new-author",
            source: .openVSX,
            downloadURL: URL(string: "https://example.com/b2.vsix")!,
            isVSIX: true
        )
        let c = sampleItem(id: "ovsx.c", name: "Gamma", source: .openVSX)
        let merged = try await store.saveCatalog([bUpdated, c], for: .openVSX, mergeExisting: true)

        #expect(merged.items.count == 3)
        #expect(merged.items.map(\.id) == ["ovsx.b", "ovsx.c", "ovsx.a"])
        #expect(merged.items.first(where: { $0.id == "ovsx.b" })?.name == "Beta Updated")
    }

    @Test("ThemeCatalogCacheStore: превью-палитры сохраняются на диске между сессиями")
    func previewPalettePersistsAcrossStoreInstances() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let writer = ThemeCatalogCacheStore(cacheDirectory: tempDir)
        try await writer.savePreview(AppColorTheme.solarizedDark, for: "gh.Solarized Dark.json")

        let reader = ThemeCatalogCacheStore(cacheDirectory: tempDir)
        let loaded = await reader.loadPreviews()
        #expect(loaded["gh.Solarized Dark.json"] == AppColorTheme.solarizedDark)
    }

    @Test("ThemeCatalogCacheStore: повреждённый JSON безопасно игнорируется без сбоев")
    func corruptedCacheFilesFailGracefully() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try Data("not-json".utf8).write(to: tempDir.appendingPathComponent(ThemeCatalogSource.iterm2GitHub.cacheFileName))
        try Data("{broken".utf8).write(to: tempDir.appendingPathComponent("previews.json"))

        let store = ThemeCatalogCacheStore(cacheDirectory: tempDir)
        #expect(await store.loadCatalog(for: .iterm2GitHub) == nil)
        #expect((await store.loadPreviews()).isEmpty)
    }

    @Test("ThemeCatalogViewState: восстанавливает каталог и превью при повторном открытии и сохраняет палитры после Обновить")
    @MainActor
    func viewStateRestoresCatalogAndPreviewsWithoutNetwork() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ThemeCatalogCacheStore(cacheDirectory: tempDir)
        let fetcher = MockITerm2CatalogFetcher(fileNamesQueue: [
            ["Dracula.json", "Nord.json"],
            ["Dracula.json", "Nord.json", "Gruvbox.json"]
        ])
        let service = ThemeCatalogService(fetcher: fetcher)

        let firstVM = ThemeCatalogViewState(cacheStore: store)
        firstVM.loadCatalog(using: service)
        await firstVM.catalogTask?.value
        #expect(firstVM.catalogItems.map(\.name) == ["Dracula", "Nord"])

        firstVM.cachePreview(AppColorTheme.oneDarkPro, for: "gh.Dracula.json")
        try await Task.sleep(for: .milliseconds(50))

        // Имитируем повторное открытие окна настроек с новым ThemeCatalogViewState.
        let reopenedVM = ThemeCatalogViewState(cacheStore: store)
        reopenedVM.restoreFromCache()
        await reopenedVM.cacheTask?.value

        #expect(reopenedVM.catalogItems.map(\.name) == ["Dracula", "Nord"])
        #expect(reopenedVM.previewCache["gh.Dracula.json"] == AppColorTheme.oneDarkPro)

        // При нажатии «Обновить» список обновляется из сети, а кэш превью сохраняется.
        reopenedVM.loadCatalog(using: service)
        await reopenedVM.catalogTask?.value

        #expect(reopenedVM.catalogItems.map(\.name) == ["Dracula", "Nord", "Gruvbox"])
        #expect(reopenedVM.previewCache["gh.Dracula.json"] == AppColorTheme.oneDarkPro)
    }

    @Test("ThemeCatalogService: отфильтровывает icon-пакеты Open VSX, оставляя цветовые темы")
    func openVSXFiltersIconOnlyPackages() async throws {
        let json = """
        {
          "extensions": [
            { "name": "vscode-theme-seti", "displayName": "Seti File Icon Theme (built-in)", "namespace": "vscode", "files": { "download": "https://example.com/1.vsix" } },
            { "name": "material-icon-theme", "displayName": "Material Icon Theme", "namespace": "PKief", "files": { "download": "https://example.com/2.vsix" } },
            { "name": "vscode-icons", "displayName": "vscode-icons", "namespace": "vscode-icons-team", "files": { "download": "https://example.com/3.vsix" } },
            { "name": "theme-monokai-pro-vscode", "displayName": "Monokai Pro", "namespace": "monokai", "files": { "download": "https://example.com/4.vsix" } },
            { "name": "gitpod-theme", "displayName": "Gitpod Theme", "namespace": "gitpod", "files": { "download": "https://example.com/5.vsix" } }
          ]
        }
        """
        let service = ThemeCatalogService(fetcher: MockRawPayloadFetcher(json))
        let items = try await service.fetchOpenVSXCatalog()
        #expect(items.map(\.name) == ["Monokai Pro", "Gitpod Theme"])
    }

    @Test("VSIXThemeExtractor: явная ошибка для icon-пакета, поддержка UTF-8 BOM и выбор второй валидной темы")
    func vsixIconPackReturnsClearErrorAndBOMWorks() async throws {
        let iconZip = try buildVSIXArchive(files: [
            "extension/package.json": Data("""
            {"contributes":{"iconThemes":[{"id":"city","path":"./icons.json"}]}}
            """.utf8)
        ])
        do {
            _ = try await VSIXThemeExtractor.importVSIX(data: iconZip, fallbackName: "City Icon")
            Issue.record("Ожидалась ошибка iconPackNotColorTheme")
        } catch let error as ThemeCatalogError {
            #expect(error == .iconPackNotColorTheme)
        }

        let bom = Data([0xEF, 0xBB, 0xBF])
        let pkgWithBOM = bom + Data("""
        {"contributes":{"themes":[{"label":"Broken","path":"./themes/missing.json"},{"label":"Valid Dark","path":"./themes/ok.json"}]}}
        """.utf8)
        let themeJSON = Data("""
        {"name":"Valid Dark","type":"dark","colors":{"editor.background":"#1E1E1E","editor.foreground":"#D4D4D4"}}
        """.utf8)
        let multiZip = try buildVSIXArchive(files: [
            "extension/package.json": pkgWithBOM,
            "extension/themes/ok.json": themeJSON
        ])
        let imported = try await VSIXThemeExtractor.importVSIX(data: multiZip, fallbackName: "Fallback")
        #expect(imported.name == "Valid Dark")
        #expect(imported.isDark)
    }

    @Test("ThemeCatalogViewState.isItemInstalled: точно сверяет Gitpod Dark, встроенные темы, превью без ложных совпадений")
    @MainActor
    func catalogMatcherDetectsInstalledThemesAccurately() {
        let base = AppColorTheme.oneDarkPro
        let gitpodDark = AppColorTheme(
            id: "vscode.gitpod-dark", name: "Gitpod Dark", source: .vscode, isDark: true,
            windowBackground: base.windowBackground, cardBackground: base.cardBackground,
            elevatedBackground: base.elevatedBackground, primaryText: base.primaryText,
            secondaryText: base.secondaryText, accentColor: base.accentColor,
            selectionBackground: base.selectionBackground, borderColor: base.borderColor,
            fileColors: base.fileColors, syntax: base.syntax, terminal: base.terminal
        )
        let monokaiPro = AppColorTheme(
            id: "vscode.monokai-pro", name: "Monokai Pro", source: .vscode, isDark: true,
            windowBackground: base.windowBackground, cardBackground: base.cardBackground,
            elevatedBackground: base.elevatedBackground, primaryText: base.primaryText,
            secondaryText: base.secondaryText, accentColor: base.accentColor,
            selectionBackground: base.selectionBackground, borderColor: base.borderColor,
            fileColors: base.fileColors, syntax: base.syntax, terminal: base.terminal
        )
        let installed: [AppColorTheme] = [
            .macComanderAdaptive, .solarizedDark, .oneDarkPro, gitpodDark, monokaiPro
        ]

        let gitpodItem = sampleItem(id: "ovsx.gitpod.Gitpod Theme", name: "Gitpod Theme", source: .openVSX)
        let oneDarkItem = sampleItem(id: "ovsx.zhuangtongfa.One Dark Pro", name: "One Dark Pro", source: .openVSX)
        let solarizedBuiltIn = sampleItem(id: "ovsx.vscode.Solarized Dark Theme (built-in)", name: "Solarized Dark Theme (built-in)", source: .openVSX)
        let monokaiBuiltIn = sampleItem(id: "ovsx.vscode.Monokai Theme (built-in)", name: "Monokai Theme (built-in)", source: .openVSX)
        let unknownItem = sampleItem(id: "ovsx.other.Custom", name: "Completely Different Name", source: .openVSX)

        #expect(ThemeCatalogViewState.isItemInstalled(gitpodItem, cachedPreview: nil, installedThemes: installed))
        #expect(ThemeCatalogViewState.isItemInstalled(oneDarkItem, cachedPreview: nil, installedThemes: installed))
        #expect(ThemeCatalogViewState.isItemInstalled(solarizedBuiltIn, cachedPreview: nil, installedThemes: installed))
        #expect(!ThemeCatalogViewState.isItemInstalled(monokaiBuiltIn, cachedPreview: nil, installedThemes: installed))
        #expect(ThemeCatalogViewState.isItemInstalled(unknownItem, cachedPreview: monokaiPro, installedThemes: installed))
    }

    private func buildVSIXArchive(files: [String: Data]) throws -> Data {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        for (relPath, content) in files {
            let fileURL = dir.appendingPathComponent(relPath)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: fileURL)
        }
        let zipURL = dir.appendingPathComponent("test.vsix")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        proc.currentDirectoryURL = dir
        proc.arguments = ["--format", "zip", "-cf", zipURL.path, "extension"]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
        return try Data(contentsOf: zipURL)
    }
}
