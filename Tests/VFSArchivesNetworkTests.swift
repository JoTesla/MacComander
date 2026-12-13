import CoreArchives
import CoreModels
import CoreNetwork
import Foundation
import os
import Testing

private final class MockRemoteTransport: RemoteTransport, Sendable {
    let files = OSAllocatedUnfairLock<[String: Data]>(initialState: [
        "/docs/readme.txt": Data("HELLO_REMOTE".utf8)
    ])

    func listEntries(profile: RemoteConnectionProfile, password: String?, path: String) async throws -> [RemoteEntry] {
        let prefix = path.hasSuffix("/") ? path : "\(path)/"
        return files.withLock { dict in
            dict.keys
                .filter { $0.hasPrefix(prefix) }
                .map { String($0.dropFirst(prefix.count)) }
                .filter { !$0.contains("/") }
                .sorted()
                .map { RemoteEntry(name: $0, isDirectory: false, size: Int64(dict["\(prefix)\($0)"]?.count ?? 0)) }
        }
    }

    func download(profile: RemoteConnectionProfile, password: String?, remotePath: String, to localURL: URL) async throws {
        guard let data = files.withLock({ $0[remotePath] }) else {
            throw VFSError.notFound(remotePath)
        }
        try data.write(to: localURL)
    }

    func upload(profile: RemoteConnectionProfile, password: String?, from localURL: URL, to remotePath: String) async throws {
        let data = try Data(contentsOf: localURL)
        files.withLock { $0[remotePath] = data }
    }

    func makeDirectory(profile: RemoteConnectionProfile, password: String?, path: String) async throws {}

    func delete(profile: RemoteConnectionProfile, password: String?, path: String) async throws {
        files.withLock { _ = $0.removeValue(forKey: path) }
    }
}

@Suite("VFSArchivesNetwork Tests")
struct VFSArchivesNetworkTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCommanderVFS-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("ArchiveVFSProvider: реальные .zip, .tgz, .gz — листинг, вложенность, copyOut и copyIn")
    func archiveFormatsRoundTrip() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcFolder = root.appendingPathComponent("src")
        let subFolder = srcFolder.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: subFolder, withIntermediateDirectories: true)
        try Data("ROOT_FILE".utf8).write(to: srcFolder.appendingPathComponent("hello.txt"))
        try Data("NESTED_FILE".utf8).write(to: subFolder.appendingPathComponent("inner.txt"))

        let provider = ArchiveVFSProvider()
        let runner = ArchiveProcessRunner()

        // ZIP: copyIn -> listDirectory -> copyOut
        let zipURL = root.appendingPathComponent("test.zip")
        try await provider.copyIn(localSourceURL: srcFolder.appendingPathComponent("hello.txt"), to: .archive(archiveURL: zipURL, innerPath: ""))
        try await provider.copyIn(localSourceURL: subFolder, to: .archive(archiveURL: zipURL, innerPath: ""))

        let zipRoot = try await provider.listDirectory(at: .archive(archiveURL: zipURL, innerPath: ""), includeHidden: false)
        #expect(zipRoot.contains(where: { $0.isParentEntry }))
        #expect(zipRoot.contains(where: { $0.name == "hello.txt" && !$0.isDirectory }))
        #expect(zipRoot.contains(where: { $0.name == "sub" && $0.isDirectory }))

        let zipSub = try await provider.listDirectory(at: .archive(archiveURL: zipURL, innerPath: "sub"), includeHidden: false)
        #expect(zipSub.contains(where: { $0.name == "inner.txt" }))

        let outZipDir = root.appendingPathComponent("out_zip")
        let helloItem = try #require(zipRoot.first(where: { $0.name == "hello.txt" }))
        try await provider.copyOut(item: helloItem, to: outZipDir)
        #expect(try String(contentsOf: outZipDir.appendingPathComponent("hello.txt"), encoding: .utf8) == "ROOT_FILE")
        let tgzURL = root.appendingPathComponent("test.tgz")
        try await provider.copyIn(localSourceURL: subFolder, to: .archive(archiveURL: tgzURL, innerPath: ""))
        #expect(try await provider.listDirectory(at: .archive(archiveURL: tgzURL, innerPath: ""), includeHidden: false).contains(where: { $0.name == "sub" }))
        let gzSource = root.appendingPathComponent("single.txt")
        try Data("GZ_DATA".utf8).write(to: gzSource)
        #expect(try await runner.run(executablePath: ArchiveProcessRunner.gzipPath, arguments: ["-k", "--", gzSource.path]).exitCode == 0)
        let gzURL = root.appendingPathComponent("single.txt.gz")
        let gzItem = try #require(try await provider.listDirectory(at: .archive(archiveURL: gzURL, innerPath: ""), includeHidden: false).first(where: { $0.name == "single.txt" }))
        let outGzDir = root.appendingPathComponent("out_gz")
        try await provider.copyOut(item: gzItem, to: outGzDir)
        #expect(try String(contentsOf: outGzDir.appendingPathComponent("single.txt"), encoding: .utf8) == "GZ_DATA")
        await #expect(throws: VFSError.self) { try await provider.copyIn(localSourceURL: gzSource, to: .archive(archiveURL: gzURL, innerPath: "")) }
        let gzExistingFile = outGzDir.appendingPathComponent("single.txt")
        try Data("KEEP_GZ".utf8).write(to: gzExistingFile)
        await #expect(throws: VFSError.self) { try await provider.copyOut(item: gzItem, to: outGzDir) }
        #expect(try String(contentsOf: gzExistingFile, encoding: .utf8) == "KEEP_GZ")
        let zipExistingFile = outZipDir.appendingPathComponent("hello.txt")
        try Data("KEEP_ZIP".utf8).write(to: zipExistingFile)
        await #expect(throws: VFSError.self) { try await provider.copyOut(item: helloItem, to: outZipDir) }
        #expect(try String(contentsOf: zipExistingFile, encoding: .utf8) == "KEEP_ZIP")
    }

    @Test("ArchiveVFSProvider: copyIn в .zip/.tar/.tgz сохраняет старые файлы и поддерживает innerPath")
    func archiveCopyInPreservesExistingEntries() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = root.appendingPathComponent("one.txt")
        let f2 = root.appendingPathComponent("two.txt")
        let f3 = root.appendingPathComponent("three.txt")
        try Data("ONE".utf8).write(to: f1)
        try Data("TWO".utf8).write(to: f2)
        try Data("THREE".utf8).write(to: f3)

        let provider = ArchiveVFSProvider()
        for ext in ["zip", "tar", "tgz"] {
            let archiveURL = root.appendingPathComponent("preserve.\(ext)")
            try await provider.copyIn(localSourceURL: f1, to: .archive(archiveURL: archiveURL, innerPath: ""))
            try await provider.copyIn(localSourceURL: f2, to: .archive(archiveURL: archiveURL, innerPath: ""))
            try await provider.copyIn(localSourceURL: f3, to: .archive(archiveURL: archiveURL, innerPath: "nested"))

            let rootItems = try await provider.listDirectory(at: .archive(archiveURL: archiveURL, innerPath: ""), includeHidden: false)
            #expect(rootItems.contains(where: { $0.name == "one.txt" }))
            #expect(rootItems.contains(where: { $0.name == "two.txt" }))
            #expect(rootItems.contains(where: { $0.name == "nested" && $0.isDirectory }))

            let nestedItems = try await provider.listDirectory(at: .archive(archiveURL: archiveURL, innerPath: "nested"), includeHidden: false)
            #expect(nestedItems.contains(where: { $0.name == "three.txt" }))

            let extractDir = root.appendingPathComponent("ext_\(ext)")
            let oneItem = try #require(rootItems.first(where: { $0.name == "one.txt" }))
            try await provider.copyOut(item: oneItem, to: extractDir)
            #expect(try String(contentsOf: extractDir.appendingPathComponent("one.txt"), encoding: .utf8) == "ONE")
        }
    }

    @Test("ArchiveVFSProvider: реальный .7z листинг без заголовка и copyOut")
    func sevenZipRoundTrip() async throws {
        guard ArchiveProcessRunner.isSevenZipAvailable else { return }
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = root.appendingPathComponent("alpha.txt")
        let f2 = root.appendingPathComponent("beta.txt")
        try Data("ALPHA_7Z".utf8).write(to: f1)
        try Data("BETA_7Z".utf8).write(to: f2)

        let provider = ArchiveVFSProvider()
        let sevenZipURL = root.appendingPathComponent("pack.7z")
        try await provider.copyIn(localSourceURL: f1, to: .archive(archiveURL: sevenZipURL, innerPath: ""))
        try await provider.copyIn(localSourceURL: f2, to: .archive(archiveURL: sevenZipURL, innerPath: ""))

        let items = try await provider.listDirectory(at: .archive(archiveURL: sevenZipURL, innerPath: ""), includeHidden: false)
        #expect(items.contains(where: { $0.name == "alpha.txt" }))
        #expect(items.contains(where: { $0.name == "beta.txt" }))
        #expect(!items.contains(where: { $0.name == "pack.7z" }))

        let outDir = root.appendingPathComponent("out_7z")
        let alpha = try #require(items.first(where: { $0.name == "alpha.txt" }))
        try await provider.copyOut(item: alpha, to: outDir)
        #expect(try String(contentsOf: outDir.appendingPathComponent("alpha.txt"), encoding: .utf8) == "ALPHA_7Z")
    }

    @Test("Zip-Slip: проверка isSafeArchivePath и отказ распаковки архива с ../escape.txt")
    func zipSlipGuard() async throws {
        #expect(ArchiveVFSProvider.isSafeArchivePath("folder/file.txt"))
        #expect(!ArchiveVFSProvider.isSafeArchivePath("../escape.txt"))
        #expect(!ArchiveVFSProvider.isSafeArchivePath("sub/../../escape.txt"))
        #expect(!ArchiveVFSProvider.isSafeArchivePath("/etc/passwd"))
        #expect(!ArchiveVFSProvider.isSafeArchivePath("a\\..\\b"))

        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let maliciousZip = root.appendingPathComponent("evil.zip")
        let script = """
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as zf:
            zf.writestr('../escape.txt', 'PWNED')
        """
        let runner = ArchiveProcessRunner()
        let pyRes = try await runner.run(executablePath: "/usr/bin/python3", arguments: ["-c", script, maliciousZip.path])
        guard pyRes.exitCode == 0 else { return }

        let extractDir = root.appendingPathComponent("extract")
        let provider = ArchiveVFSProvider()
        let evilItem = FileItem(name: "escape.txt", isDirectory: false, location: .archive(archiveURL: maliciousZip, innerPath: ""))
        await #expect(throws: VFSError.self) {
            try await provider.copyOut(item: evilItem, to: extractDir)
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.txt").path))
    }

    @Test("CredentialsStore, ConnectionProfilesStore и санитизация curl --config -")
    func credentialsProfilesAndCurlSanitizer() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let memStore = InMemoryCredentialsStore()
        try memStore.savePassword("s3cr3t\"\\", forAccount: "alice", service: "svc")
        #expect(try memStore.readPassword(forAccount: "alice", service: "svc") == "s3cr3t\"\\")
        try memStore.deletePassword(forAccount: "alice", service: "svc")
        #expect(try memStore.readPassword(forAccount: "alice", service: "svc") == nil)

        let profilesStore = ConnectionProfilesStore(fileURL: root.appendingPathComponent("profiles.json"))
        let profile = RemoteConnectionProfile(name: "NAS", protocolType: .sftp, host: "nas.local", username: "bob")
        try profilesStore.upsert(profile)
        let loaded = try profilesStore.loadProfiles()
        #expect(loaded.count == 1)
        #expect(loaded[0].host == "nas.local")

        // Отклонение CRLF / NUL в полях curl --config -
        #expect(throws: VFSError.self) {
            _ = try CurlConfigSanitizer.buildConfig(urlString: "sftp://host/", username: "bad\nuser", password: "pw")
        }
        #expect(throws: VFSError.self) {
            _ = try CurlConfigSanitizer.buildConfig(urlString: "sftp://host/", username: "user", password: "pw\r\nurl=evil")
        }

        let validCfg = try CurlConfigSanitizer.buildConfig(urlString: "sftp://host/path", username: "u\"1", password: "p\\2")
        let cfgText = String(decoding: validCfg, as: UTF8.self)
        #expect(cfgText.contains(#"user = "u\"1:p\\2""#))
    }

    @Test("NetworkVFSProvider: полный цикл listDirectory/copyOut/copyIn/delete на MockRemoteTransport")
    func networkProviderMockLifecycle() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let profilesStore = ConnectionProfilesStore(fileURL: root.appendingPathComponent("net.json"))
        let credsStore = InMemoryCredentialsStore()
        let profile = RemoteConnectionProfile(name: "Dev", protocolType: .sftp, host: "dev.local", username: "user")
        try profilesStore.upsert(profile)
        try credsStore.savePassword("pass", forAccount: "user", service: "com.maccommander.remote.\(profile.id.uuidString)")

        let provider = NetworkVFSProvider(
            profilesStore: profilesStore,
            credentialsStore: credsStore,
            transport: MockRemoteTransport()
        )

        let listed = try await provider.listDirectory(at: .remote(profileID: profile.id, path: "/docs"), includeHidden: false)
        #expect(listed.contains(where: { $0.name == "readme.txt" }))

        let downloaded = root.appendingPathComponent("dl.txt")
        let readmeItem = try #require(listed.first(where: { $0.name == "readme.txt" }))
        try await provider.copyOut(item: readmeItem, to: downloaded)
        #expect(try String(contentsOf: downloaded, encoding: .utf8) == "HELLO_REMOTE")

        let uploaded = root.appendingPathComponent("up.txt")
        try Data("UPLOADED".utf8).write(to: uploaded)
        try await provider.copyIn(localURL: uploaded, to: .remote(profileID: profile.id, path: "/docs/up.txt"))
        let listedAfter = try await provider.listDirectory(at: .remote(profileID: profile.id, path: "/docs"), includeHidden: false)
        #expect(listedAfter.contains(where: { $0.name == "up.txt" }))

        try await provider.deleteItem(at: .remote(profileID: profile.id, path: "/docs/up.txt"))
        let listedFinal = try await provider.listDirectory(at: .remote(profileID: profile.id, path: "/docs"), includeHidden: false)
        #expect(!listedFinal.contains(where: { $0.name == "up.txt" }))

        // Отказ перезаписи при copyOut поверх существующего файла
        try Data("KEEP_LOCAL".utf8).write(to: downloaded)
        await #expect(throws: VFSError.self) {
            try await provider.copyOut(item: readmeItem, to: downloaded)
        }
        #expect(try String(contentsOf: downloaded, encoding: .utf8) == "KEEP_LOCAL")

        // Отказ перезаписи при copyIn поверх существующего удалённого файла
        await #expect(throws: VFSError.self) {
            try await provider.copyIn(localURL: uploaded, to: .remote(profileID: profile.id, path: "/docs/readme.txt"))
        }

        // Ошибка транспорта при copyOut НЕ оставляет целевой файл
        let missingTarget = root.appendingPathComponent("should_not_exist.txt")
        let missingItem = FileItem(name: "missing.txt", isDirectory: false, location: .remote(profileID: profile.id, path: "/docs/missing.txt"))
        await #expect(throws: VFSError.self) {
            try await provider.copyOut(item: missingItem, to: missingTarget)
        }
        #expect(!FileManager.default.fileExists(atPath: missingTarget.path))
    }

    @Test("RemoteListingParser: парсинг UNIX ls -l (папка, файл с пробелами, симлинк)")
    func remoteListingParserUnixLong() {
        let output = """
        total 16
        drwxr-xr-x  2 user group  4096 Dec 12 18:00 my folder
        -rw-r--r--  1 user group  1234 Dec 12 18:01 hello world.txt
        lrwxrwxrwx  1 user group    11 Dec 12 18:02 link -> target.txt
        """
        let entries = RemoteListingParser.parseUnixListing(output)
        #expect(entries.count == 3)
        #expect(entries[0].name == "my folder" && entries[0].isDirectory)
        #expect(entries[1].name == "hello world.txt" && !entries[1].isDirectory && entries[1].size == 1234)
        #expect(entries[2].name == "link" && entries[2].isSymlink)
    }
}
