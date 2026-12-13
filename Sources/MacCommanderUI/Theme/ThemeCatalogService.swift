import CoreModels
import Foundation

/// Протокол загрузки данных из сети для каталога тем (подменяется моком в тестах).
public protocol ThemeNetworkFetching: Sendable {
    func fetchData(from url: URL) async throws -> Data
}

/// Дефолтная реализация сетевого загрузчика на `URLSession.shared` с лимитом 50 МБ.
public struct URLSessionThemeFetcher: ThemeNetworkFetching {
    public static let maxResponseBytes = 50 * 1024 * 1024
    public init() {}

    public func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("MacCommander/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ThemeCatalogError.httpError((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let expected = http.expectedContentLength
        if expected > Int64(Self.maxResponseBytes) || data.count > Self.maxResponseBytes {
            throw ThemeCatalogError.responseTooLarge(maxBytes: Self.maxResponseBytes)
        }
        return data
    }
}

/// Источник онлайн-каталога тем.
public enum ThemeCatalogSource: String, CaseIterable, Sendable, Identifiable {
    case iterm2GitHub = "iTerm2-Color-Schemes (GitHub)"
    case openVSX = "Open VSX Themes"
    public var id: String { rawValue }
}

/// Элемент каталога доступных к установке тем.
public struct ThemeCatalogItem: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let source: ThemeCatalogSource
    public let downloadURL: URL
    public let isVSIX: Bool

    public init(id: String, name: String, subtitle: String, source: ThemeCatalogSource, downloadURL: URL, isVSIX: Bool) {
        self.id = id; self.name = name; self.subtitle = subtitle
        self.source = source; self.downloadURL = downloadURL; self.isVSIX = isVSIX
    }
}

public enum ThemeCatalogError: LocalizedError, Sendable {
    case httpError(Int)
    case responseTooLarge(maxBytes: Int)
    case invalidCatalogResponse
    case archiveExtractionFailed(String)
    case themeNotFoundInVSIX
    case unsafeArchivePath(String)

    public var errorDescription: String? {
        switch self {
        case .httpError(let code): return "Ошибка сети (HTTP \(code))"
        case .responseTooLarge(let maxBytes): return "Файл темы превышает лимит \(maxBytes / (1024 * 1024)) МБ"
        case .invalidCatalogResponse: return "Не удалось разобрать ответ каталога тем"
        case .archiveExtractionFailed(let msg): return "Ошибка распаковки VSIX: \(msg)"
        case .themeNotFoundInVSIX: return "В пакете VSIX не найден файл темы"
        case .unsafeArchivePath(let path): return "Небезопасный путь или ссылка в архиве: \(path)"
        }
    }
}

/// Сервис загрузки онлайн-каталогов, локального импорта и безопасной распаковки `.vsix`.
public struct ThemeCatalogService: Sendable {
    private let fetcher: any ThemeNetworkFetching

    public init(fetcher: any ThemeNetworkFetching = URLSessionThemeFetcher()) {
        self.fetcher = fetcher
    }

    public func fetchITerm2Catalog() async throws -> [ThemeCatalogItem] {
        guard let url = URL(string: "https://api.github.com/repos/mbadolato/iTerm2-Color-Schemes/contents/vscode") else {
            throw ThemeCatalogError.invalidCatalogResponse
        }
        let data = try await fetcher.fetchData(from: url)
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ThemeCatalogError.invalidCatalogResponse
        }
        return entries.compactMap { entry in
            guard let fileName = entry["name"] as? String, fileName.lowercased().hasSuffix(".json") else { return nil }
            let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
            let rawString = (entry["download_url"] as? String)
                ?? "https://raw.githubusercontent.com/mbadolato/iTerm2-Color-Schemes/master/vscode/\(encoded)"
            guard let dlURL = URL(string: rawString) else { return nil }
            return ThemeCatalogItem(id: "gh.\(fileName)", name: String(fileName.dropLast(5)), subtitle: "iTerm2-Color-Schemes", source: .iterm2GitHub, downloadURL: dlURL, isVSIX: false)
        }
    }

    public func fetchOpenVSXCatalog(query: String = "") async throws -> [ThemeCatalogItem] {
        var comps = URLComponents(string: "https://open-vsx.org/api/-/search")!
        var items = [
            URLQueryItem(name: "category", value: "Themes"),
            URLQueryItem(name: "size", value: "25"),
            URLQueryItem(name: "sortBy", value: "downloadCount"),
            URLQueryItem(name: "sortOrder", value: "desc")
        ]
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { items.append(URLQueryItem(name: "query", value: query)) }
        comps.queryItems = items
        guard let url = comps.url else { throw ThemeCatalogError.invalidCatalogResponse }
        let data = try await fetcher.fetchData(from: url)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let extensions = root["extensions"] as? [[String: Any]] else {
            throw ThemeCatalogError.invalidCatalogResponse
        }
        return extensions.compactMap { ext in
            guard let files = ext["files"] as? [String: Any],
                  let dlString = files["download"] as? String,
                  let dlURL = URL(string: dlString) else { return nil }
            let name = (ext["displayName"] as? String) ?? (ext["name"] as? String) ?? "Theme"
            let ns = (ext["namespace"] as? String) ?? "Open VSX"
            return ThemeCatalogItem(id: "ovsx.\(ns).\(name)", name: name, subtitle: ns, source: .openVSX, downloadURL: dlURL, isVSIX: true)
        }
    }

    public func install(item: ThemeCatalogItem) async throws -> AppColorTheme {
        let data = try await fetcher.fetchData(from: item.downloadURL)
        try Task.checkCancellation()
        if item.isVSIX { return try await importVSIX(data: data, fallbackName: item.name) }
        return try ExternalThemeImporter.importTheme(from: data, fallbackName: item.name, fileExtension: "json")
    }

    public func importLocalFile(url: URL) async throws -> AppColorTheme {
        let ext = url.pathExtension.lowercased()
        let fallback = url.deletingPathExtension().lastPathComponent
        let work = Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }
        let data = try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
        if ext == "vsix" { return try await importVSIX(data: data, fallbackName: fallback) }
        return try ExternalThemeImporter.importTheme(from: data, fallbackName: fallback, fileExtension: ext)
    }

    private func importVSIX(data: Data, fallbackName: String) async throws -> AppColorTheme {
        let processBox = ProcessCancellationBox()
        let work = Task.detached(priority: .userInitiated) { () throws -> AppColorTheme in
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mc-vsix-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tempDir) }
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let vsixURL = tempDir.appendingPathComponent("theme.vsix")
            try data.write(to: vsixURL)
            try Task.checkCancellation()
            let listing = try Self.runBsdtar(arguments: ["-tvf", vsixURL.path], box: processBox)
            try Self.validateArchiveListing(listing)
            try Task.checkCancellation()
            let extractDir = tempDir.appendingPathComponent("extracted")
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
            _ = try Self.runBsdtar(
                arguments: ["--no-same-owner", "--no-same-permissions", "-xf", vsixURL.path, "-C", extractDir.path],
                box: processBox
            )
            let resolvedRoot = extractDir.resolvingSymlinksInPath().path
            let pkgURL = extractDir.appendingPathComponent("extension/package.json").resolvingSymlinksInPath()
            guard pkgURL.path.hasPrefix(resolvedRoot + "/") else {
                throw ThemeCatalogError.unsafeArchivePath("extension/package.json")
            }
            guard let pkgData = try? Data(contentsOf: pkgURL),
                  let pkg = try? JSONSerialization.jsonObject(with: pkgData) as? [String: Any],
                  let contributes = pkg["contributes"] as? [String: Any],
                  let themes = contributes["themes"] as? [[String: Any]],
                  let first = themes.first,
                  let relPath = first["path"] as? String else {
                throw ThemeCatalogError.themeNotFoundInVSIX
            }
            let themeURL = extractDir.appendingPathComponent("extension").appendingPathComponent(relPath).resolvingSymlinksInPath()
            guard themeURL.path.hasPrefix(resolvedRoot + "/") else {
                throw ThemeCatalogError.unsafeArchivePath(relPath)
            }
            let themeData = try Data(contentsOf: themeURL)
            let name = (first["label"] as? String) ?? fallbackName
            return try ExternalThemeImporter.importTheme(from: themeData, fallbackName: name, fileExtension: "json")
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            processBox.terminate()
            work.cancel()
        }
    }

    static func validateArchiveListing(_ listing: String) throws {
        for rawLine in listing.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let typeChar = line.first
            if typeChar == "l" || typeChar == "h" {
                throw ThemeCatalogError.unsafeArchivePath(line)
            }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 9 else { continue }
            let path = parts[8...].joined(separator: " ")
            if path.hasPrefix("/") || path.split(separator: "/").contains("..") {
                throw ThemeCatalogError.unsafeArchivePath(path)
            }
        }
    }

    static func runBsdtar(arguments: [String], box: ProcessCancellationBox = ProcessCancellationBox()) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        proc.arguments = arguments
        let outPipe = Pipe(), errPipe = Pipe()
        proc.standardOutput = outPipe; proc.standardError = errPipe
        box.set(proc)
        defer { box.clear() }
        if box.isCancelledState || Task.isCancelled { throw CancellationError() }
        try proc.run()
        if box.terminateIfCancelled() || Task.isCancelled {
            if proc.isRunning { proc.terminate() }
            throw CancellationError()
        }
        // Читаем stdout и stderr до EOF до waitUntilExit(), чтобы избежать deadlock при >64 КБ вывода.
        let dataBox = PipeDataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            dataBox.stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            dataBox.stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.wait()
        proc.waitUntilExit()
        if Task.isCancelled { throw CancellationError() }
        let out = String(decoding: dataBox.stdout, as: UTF8.self)
        if proc.terminationStatus != 0 {
            let err = String(decoding: dataBox.stderr, as: UTF8.self)
            throw ThemeCatalogError.archiveExtractionFailed(err.isEmpty ? "exit \(proc.terminationStatus)" : err)
        }
        return out
    }
}

final class ProcessCancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isCancelled = false

    var isCancelledState: Bool {
        lock.lock(); defer { lock.unlock() }
        return isCancelled
    }

    func set(_ proc: Process) {
        lock.lock(); process = proc; lock.unlock()
    }

    func clear() {
        lock.lock(); process = nil; isCancelled = false; lock.unlock()
    }

    func terminateIfCancelled() -> Bool {
        lock.lock()
        let cancelled = isCancelled
        let proc = process
        lock.unlock()
        if cancelled, let proc, proc.isRunning { proc.terminate() }
        return cancelled
    }

    func terminate() {
        lock.lock()
        isCancelled = true
        let proc = process
        lock.unlock()
        if let proc, proc.isRunning { proc.terminate() }
    }
}

private final class PipeDataBox: @unchecked Sendable {
    var stdout = Data()
    var stderr = Data()
}
