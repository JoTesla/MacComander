import CoreModels
@testable import CoreNetwork
import Foundation
import os
import Testing

private final class FlakyUpdateTransport: UpdateHTTPTransport {
    private let dataFailuresRemaining: OSAllocatedUnfairLock<Int>
    private let downloadFailuresRemaining: OSAllocatedUnfairLock<Int>
    private let nonTransientError: URLError?
    private let releaseJSON: Data
    private let dmgData: Data
    private let checksumsText: String

    let dataCallCount = OSAllocatedUnfairLock<Int>(initialState: 0)
    let downloadCallCount = OSAllocatedUnfairLock<Int>(initialState: 0)

    init(
        failDataCount: Int = 0,
        failDownloadCount: Int = 0,
        nonTransientError: URLError? = nil,
        releaseJSON: Data,
        dmgData: Data = Data("dmg-content".utf8),
        checksumsText: String = ""
    ) {
        self.dataFailuresRemaining = OSAllocatedUnfairLock(initialState: failDataCount)
        self.downloadFailuresRemaining = OSAllocatedUnfairLock(initialState: failDownloadCount)
        self.nonTransientError = nonTransientError
        self.releaseJSON = releaseJSON
        self.dmgData = dmgData
        self.checksumsText = checksumsText
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        dataCallCount.withLock { $0 += 1 }
        if let nonTransientError { throw nonTransientError }
        let shouldFail = dataFailuresRemaining.withLock { remaining -> Bool in
            if remaining > 0 {
                remaining -= 1
                return true
            }
            return false
        }
        if shouldFail {
            throw URLError(.networkConnectionLost)
        }
        guard let url = request.url else { throw AppUpdateError.invalidReleaseResponse }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if url.lastPathComponent == "SHA256SUMS.txt" {
            return (Data(checksumsText.utf8), response)
        }
        return (releaseJSON, response)
    }

    func download(from url: URL, to destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        downloadCallCount.withLock { $0 += 1 }
        let shouldFail = downloadFailuresRemaining.withLock { remaining -> Bool in
            if remaining > 0 {
                remaining -= 1
                return true
            }
            return false
        }
        if shouldFail {
            try Data("partial".utf8).write(to: destinationURL)
            throw URLError(.networkConnectionLost)
        }
        try dmgData.write(to: destinationURL)
        onProgress(1.0)
    }
}

@Suite("GitHub Release Retry Tests")
struct GitHubReleaseRetryTests {
    private static let sampleReleaseJSON = Data("""
    {"tag_name":"v1.3.6","name":"MacComander v1.3.6","body":"Улучшения","draft":false,"prerelease":false,"published_at":"2026-12-24T10:00:00Z","html_url":"https://github.com/JoTesla/MacComander/releases/tag/v1.3.6","assets":[{"name":"MacComander.dmg","size":1024,"browser_download_url":"https://github.com/JoTesla/MacComander/releases/download/v1.3.6/MacComander.dmg"},{"name":"SHA256SUMS.txt","size":82,"browser_download_url":"https://github.com/JoTesla/MacComander/releases/download/v1.3.6/SHA256SUMS.txt"}]}
    """.utf8)

    @Test("fetchLatestRelease повторяет запрос после обрыва сети (-1005) и завершается успешно")
    func fetchRecoversAfterConnectionLost() async throws {
        let transport = FlakyUpdateTransport(failDataCount: 1, releaseJSON: Self.sampleReleaseJSON)
        let client = GitHubReleaseClient(transport: transport, maxRetryAttempts: 3, retryBaseDelayNanoseconds: 0)

        let release = try await client.fetchLatestRelease()
        #expect(release.version == SemanticVersion(string: "1.3.6"))
        #expect(transport.dataCallCount.withLock { $0 } == 2)
    }

    @Test("fetchLatestRelease не повторяет нетранзиентные ошибки URLError")
    func fetchDoesNotRetryNonTransientError() async {
        let transport = FlakyUpdateTransport(nonTransientError: URLError(.badURL), releaseJSON: Self.sampleReleaseJSON)
        let client = GitHubReleaseClient(transport: transport, maxRetryAttempts: 3, retryBaseDelayNanoseconds: 0)

        do {
            _ = try await client.fetchLatestRelease()
            Issue.record("Ожидалась ошибка URLError(.badURL)")
        } catch let error as URLError {
            #expect(error.code == .badURL)
        } catch {
            Issue.record("Неожиданная ошибка: \(error)")
        }
        #expect(transport.dataCallCount.withLock { $0 } == 1)
    }

    @Test("downloadAndVerifyDMG повторяет загрузку после обрыва (-1005) и проверяет SHA-256")
    func downloadRecoversAfterConnectionLostAndVerifiesHash() async throws {
        let dmgData = Data("verified-dmg-bytes".utf8)
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("MCRetry-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let refFile = staging.appendingPathComponent("ref.dmg")
        try dmgData.write(to: refFile)
        let validHash = try GitHubReleaseClient.computeSHA256(for: refFile)

        let transport = FlakyUpdateTransport(
            failDownloadCount: 1,
            releaseJSON: Self.sampleReleaseJSON,
            dmgData: dmgData,
            checksumsText: "\(validHash)  MacComander.dmg\n"
        )
        let client = GitHubReleaseClient(transport: transport, maxRetryAttempts: 3, retryBaseDelayNanoseconds: 0)
        let release = try await client.fetchLatestRelease()
        let dmgURL = try await client.downloadAndVerifyDMG(for: release, in: staging) { _ in }

        #expect(transport.downloadCallCount.withLock { $0 } == 2)
        #expect(try Data(contentsOf: dmgURL) == dmgData)
    }
}
