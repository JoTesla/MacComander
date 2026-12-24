import CoreModels
import CryptoKit
import Foundation

/// Ошибки проверки, загрузки, верификации и установки обновлений MacComander.
public enum AppUpdateError: LocalizedError, Sendable, Equatable {
    case invalidReleaseResponse
    case httpError(Int)
    case noStableRelease
    case noDMGAssetFound
    case insecureDownloadURL
    case checksumMismatch(expected: String, actual: String)
    case notRunningFromAppBundle
    case readOnlyInstallLocation(String)
    case mountFailed(String)
    case appNotFoundInDMG
    case invalidBundleSignature(String)
    case copyFailed(String)
    case helperLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidReleaseResponse: return L10n.t("update.err.invalid_response", "Некорректный ответ GitHub Releases API.")
        case .httpError(let code): return L10n.f("update.err.http", "Ошибка HTTP %d при обращении к GitHub.", code)
        case .noStableRelease: return L10n.t("update.err.no_stable", "Стабильный релиз пока не опубликован.")
        case .noDMGAssetFound: return L10n.t("update.err.no_dmg", "В релизе не найден образ .dmg для установки.")
        case .insecureDownloadURL: return L10n.t("update.err.insecure_url", "Ссылка на загрузку обновления должна использовать HTTPS.")
        case .checksumMismatch: return L10n.t("update.err.checksum_mismatch", "Контрольная сумма SHA-256 загруженного образа не совпадает.")
        case .notRunningFromAppBundle: return L10n.t("update.err.not_app_bundle", "Автообновление доступно только при запуске из бандла .app.")
        case .readOnlyInstallLocation(let path): return L10n.f("update.err.read_only", "Нет прав на запись в папку «%@». Переместите приложение в /Applications.", path)
        case .mountFailed(let msg): return L10n.f("update.err.mount_failed", "Не удалось смонтировать образ DMG: %@", msg)
        case .appNotFoundInDMG: return L10n.t("update.err.app_not_in_dmg", "Внутри образа DMG не найдено приложение MacComander.app.")
        case .invalidBundleSignature(let msg): return L10n.f("update.err.invalid_signature", "Проверка подписи нового приложения не пройдена: %@", msg)
        case .copyFailed(let msg): return L10n.f("update.err.copy_failed", "Не удалось скопировать новую версию: %@", msg)
        case .helperLaunchFailed(let msg): return L10n.f("update.err.helper_failed", "Не удалось запустить установщик обновления: %@", msg)
        }
    }
}

/// Абстракция сетевого транспорта для проверки и скачивания релизов.
public protocol UpdateHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
    func download(from url: URL, to destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws
}

/// Системный сетевой транспорт поверх одноразовых `URLSession.ephemeral` без переиспользования битых HTTP/2-сокетов.
public final class URLSessionUpdateTransport: UpdateHTTPTransport {
    public init() {}

    private static func makeEphemeralSession(resourceTimeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = resourceTimeout
        return URLSession(configuration: config)
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let session = Self.makeEphemeralSession(resourceTimeout: max(30, request.timeoutInterval))
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    public func download(from url: URL, to destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.setValue("MacComander-Updater", forHTTPHeaderField: "User-Agent")
        let session = Self.makeEphemeralSession(resourceTimeout: 180)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AppUpdateError.httpError(http.statusCode)
        }

        FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }

        let expectedBytes = max(Int64(0), response.expectedContentLength)
        var receivedBytes: Int64 = 0
        var lastReported: Double = 0
        var chunk: [UInt8] = []
        chunk.reserveCapacity(65536)

        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count >= 65536 {
                try Task.checkCancellation()
                try handle.write(contentsOf: Data(chunk))
                receivedBytes += Int64(chunk.count)
                chunk.removeAll(keepingCapacity: true)
                if expectedBytes > 0 {
                    let progress = min(1.0, Double(receivedBytes) / Double(expectedBytes))
                    if progress - lastReported >= 0.01 {
                        lastReported = progress
                        onProgress(progress)
                    }
                }
            }
        }
        if !chunk.isEmpty {
            try Task.checkCancellation()
            try handle.write(contentsOf: Data(chunk))
        }
        onProgress(1.0)
    }
}

/// Клиент GitHub Releases API с проверкой SHA-256 загружаемых образов.
public final class GitHubReleaseClient: Sendable {
    private struct GitHubReleaseDTO: Decodable {
        struct AssetDTO: Decodable {
            let name: String
            let size: Int64
            let browser_download_url: String
        }
        let tag_name: String
        let name: String?
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let published_at: String?
        let html_url: String
        let assets: [AssetDTO]
    }

    public let owner: String
    public let repo: String
    private let transport: any UpdateHTTPTransport
    private let maxRetryAttempts: Int
    private let retryBaseDelayNanoseconds: UInt64

    public init(
        owner: String = "JoTesla",
        repo: String = "MacComander",
        transport: any UpdateHTTPTransport = URLSessionUpdateTransport(),
        maxRetryAttempts: Int = 3,
        retryBaseDelayNanoseconds: UInt64 = 400_000_000
    ) {
        self.owner = owner
        self.repo = repo
        self.transport = transport
        self.maxRetryAttempts = max(1, maxRetryAttempts)
        self.retryBaseDelayNanoseconds = retryBaseDelayNanoseconds
    }

    private static func isTransientNetworkError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .networkConnectionLost, .timedOut, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }

    private func performWithTransientRetry<T>(_ operation: () async throws -> T) async throws -> T {
        var attempt = 1
        while true {
            try Task.checkCancellation()
            do {
                return try await operation()
            } catch {
                guard attempt < maxRetryAttempts, Self.isTransientNetworkError(error) else {
                    throw error
                }
                if retryBaseDelayNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: retryBaseDelayNanoseconds * UInt64(attempt))
                }
                attempt += 1
            }
        }
    }

    /// Получает информацию о последнем стабильном релизе с GitHub.
    public func fetchLatestRelease() async throws -> AppReleaseInfo {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest") else {
            throw AppUpdateError.invalidReleaseResponse
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacComander-Updater", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await performWithTransientRetry { try await transport.data(for: request) }
        guard let http = response as? HTTPURLResponse else { throw AppUpdateError.invalidReleaseResponse }
        guard (200...299).contains(http.statusCode) else { throw AppUpdateError.httpError(http.statusCode) }
        guard let dto = try? JSONDecoder().decode(GitHubReleaseDTO.self, from: data) else {
            throw AppUpdateError.invalidReleaseResponse
        }
        guard !dto.draft && !dto.prerelease else { throw AppUpdateError.noStableRelease }
        guard let version = SemanticVersion(string: dto.tag_name),
              let htmlURL = URL(string: dto.html_url), htmlURL.scheme?.lowercased() == "https" else {
            throw AppUpdateError.invalidReleaseResponse
        }

        let dmgAsset = dto.assets.first(where: { $0.name.caseInsensitiveCompare("MacComander.dmg") == .orderedSame })
            ?? dto.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
        guard let dmgAsset else { throw AppUpdateError.noDMGAssetFound }
        guard let dmgURL = URL(string: dmgAsset.browser_download_url), dmgURL.scheme?.lowercased() == "https" else {
            throw AppUpdateError.insecureDownloadURL
        }

        let checksumURL: URL? = dto.assets.first(where: { $0.name.caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame })
            .flatMap { URL(string: $0.browser_download_url) }
        if let checksumURL, checksumURL.scheme?.lowercased() != "https" {
            throw AppUpdateError.insecureDownloadURL
        }

        return AppReleaseInfo(
            tagName: dto.tag_name,
            version: version,
            name: (dto.name?.isEmpty == false) ? dto.name! : dto.tag_name,
            notes: dto.body ?? "",
            publishedAt: Self.parseISODate(dto.published_at),
            htmlURL: htmlURL,
            dmgDownloadURL: dmgURL,
            dmgFileName: dmgAsset.name,
            dmgSize: dmgAsset.size,
            checksumsDownloadURL: checksumURL
        )
    }

    /// Скачивает DMG в `stagingDir` и при наличии `SHA256SUMS.txt` сверяет SHA-256.
    public func downloadAndVerifyDMG(
        for release: AppReleaseInfo,
        in stagingDir: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let dmgURL = stagingDir.appendingPathComponent(release.dmgFileName)
        try await performWithTransientRetry {
            if FileManager.default.fileExists(atPath: dmgURL.path) {
                try? FileManager.default.removeItem(at: dmgURL)
            }
            try await transport.download(from: release.dmgDownloadURL, to: dmgURL, onProgress: onProgress)
        }

        if let checksumsURL = release.checksumsDownloadURL {
            var req = URLRequest(url: checksumsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            req.setValue("MacComander-Updater", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await performWithTransientRetry { try await transport.data(for: req) }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AppUpdateError.httpError(http.statusCode)
            }
            let text = String(decoding: data, as: UTF8.self)
            if let expected = Self.parseSHA256Checksum(from: text, matchingFileName: release.dmgFileName) {
                let actual = try Self.computeSHA256(for: dmgURL)
                if actual != expected {
                    try? FileManager.default.removeItem(at: dmgURL)
                    throw AppUpdateError.checksumMismatch(expected: expected, actual: actual)
                }
            }
        }
        return dmgURL
    }

    /// Извлекает эталонный SHA-256 для указанного файла из содержимого `SHA256SUMS.txt`.
    public static func parseSHA256Checksum(from text: String, matchingFileName fileName: String) -> String? {
        let targetName = URL(fileURLWithPath: fileName).lastPathComponent.lowercased()
        let fallbackName = "maccomander.dmg"
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.trimmingCharacters(in: .whitespaces).split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let hash = String(parts[0]).lowercased()
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
            var namePart = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if namePart.hasPrefix("*") { namePart.removeFirst() }
            let base = URL(fileURLWithPath: namePart).lastPathComponent.lowercased()
            if base == targetName || base == fallbackName {
                return hash
            }
        }
        return nil
    }

    /// Вычисляет SHA-256 для файла на диске поточно чанками 64 КБ.
    public static func computeSHA256(for fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 65536) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func parseISODate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = full.date(from: value) { return parsed }
        return ISO8601DateFormatter().date(from: value)
    }
}
