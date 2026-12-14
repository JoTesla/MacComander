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
}
