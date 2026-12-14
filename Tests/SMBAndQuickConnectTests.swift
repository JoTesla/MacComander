import CoreFileSystem
import CoreModels
@testable import CoreNetwork
import Foundation
@testable import MacCommanderUI
import Network
import os
import Testing

private final class MockSMBMounter: SMBMounting, Sendable {
    struct Invocation: Sendable {
        let profile: RemoteConnectionProfile
        let password: String?
    }

    let invocations = OSAllocatedUnfairLock<[Invocation]>(initialState: [])
    let resultDir: URL

    init(resultDir: URL) {
        self.resultDir = resultDir
    }

    func mount(profile: RemoteConnectionProfile, password: String?) async throws -> SMBMountResult {
        invocations.withLock { $0.append(Invocation(profile: profile, password: password)) }
        return SMBMountResult(mountedVolumeURL: resultDir, targetDirectoryURL: resultDir)
    }
}

private final class RecordingRemoteTransport: RemoteTransport, Sendable {
    let seenUsers = OSAllocatedUnfairLock<[String]>(initialState: [])

    func listEntries(profile: RemoteConnectionProfile, password: String?, path: String) async throws -> [RemoteEntry] {
        seenUsers.withLock { $0.append(profile.useAnonymous ? "" : profile.username) }
        return [RemoteEntry(name: "pub", isDirectory: true)]
    }

    func download(profile: RemoteConnectionProfile, password: String?, remotePath: String, to localURL: URL) async throws {}
    func upload(profile: RemoteConnectionProfile, password: String?, from localURL: URL, to remotePath: String) async throws {}
    func makeDirectory(profile: RemoteConnectionProfile, password: String?, path: String) async throws {}
    func delete(profile: RemoteConnectionProfile, password: String?, path: String) async throws {}
}

@Suite("SMB, FTP Quick Connect & Discovery Tests")
struct SMBAndQuickConnectTests {
    @Test("QuickServerURLParser: SMB, UNC, SFTP, percent-encoding, IPv6, formatAddress и ошибки")
    func quickServerURLParsing() throws {
        let smb = try QuickServerURLParser.parse("smb://192.168.1.1/My%20Share")
        #expect(smb.protocolType == .smb)
        #expect(smb.host == "192.168.1.1")
        #expect(smb.port == 445)
        #expect(smb.initialPath == "/My Share")
        #expect(!smb.useAnonymous)

        let unc = try QuickServerURLParser.parse(#"\\192.168.1.1\RouterDisk\Movies"#)
        #expect(unc.protocolType == .smb)
        #expect(unc.host == "192.168.1.1")
        #expect(unc.initialPath == "/RouterDisk/Movies")

        let sftp = try QuickServerURLParser.parse("sftp://jake:p%40ss@nas.local:2222/srv/data")
        #expect(sftp.protocolType == .sftp)
        #expect(sftp.port == 2222)
        #expect(sftp.username == "jake")
        #expect(sftp.password == "p@ss")
        #expect(sftp.initialPath == "/srv/data")

        let bareIP = try QuickServerURLParser.parse("192.168.1.1")
        #expect(bareIP.protocolType == .smb && bareIP.port == 445 && bareIP.initialPath == "/")

        let ipv6 = try QuickServerURLParser.parse("smb://[fe80::1]/usb")
        #expect(ipv6.host == "[fe80::1]")
        #expect(ipv6.initialPath == "/usb")

        let guest = try QuickServerURLParser.parse("smb://guest@192.168.1.1/public")
        #expect(guest.useAnonymous && guest.username.isEmpty)

        let profileWithSpaces = RemoteConnectionProfile(
            name: "Space",
            protocolType: .ftp,
            host: "192.168.1.1",
            port: 2121,
            username: "user name",
            initialPath: "/My Share"
        )
        let formatted = QuickServerURLParser.formatAddress(for: profileWithSpaces)
        let roundTrip = try QuickServerURLParser.parse(formatted)
        #expect(roundTrip.username == "user name")
        #expect(roundTrip.port == 2121)
        #expect(roundTrip.initialPath == "/My Share")

        #expect(throws: QuickServerURLParseError.emptyInput) { _ = try QuickServerURLParser.parse("   ") }
        #expect(throws: QuickServerURLParseError.invalidHost) { _ = try QuickServerURLParser.parse("smb:///onlypath") }
    }

    @Test("NetFSSMBMounter: splitShareAndSubpath и немедленная отмена Task без утечки continuation")
    func smbShareSplitAndCancellation() async throws {
        let full = NetFSSMBMounter.splitShareAndSubpath("/usb/Movies/2026")
        #expect(full.share == "usb" && full.subpath == "Movies/2026")
        #expect(NetFSSMBMounter.splitShareAndSubpath("/").share.isEmpty)

        let task = Task {
            let profile = RemoteConnectionProfile(name: "Cancel", protocolType: .smb, host: "192.0.2.1", initialPath: "/share")
            _ = try await NetFSSMBMounter().mount(profile: profile, password: nil)
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Отменённое монтирование должно завершаться ошибкой")
        } catch {
            #expect(error is CancellationError || (error as? SMBMountError) == .cancelled)
        }
    }

    @Test("RemoteConnectionsViewModel: быстрое подключение, ручные правки, очистка Keychain и невалидный адрес")
    @MainActor
    func quickSMBConnectFormPreservationAndKeychainCleanup() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MC-SMB-\(UUID().uuidString)")
        let mountedDir = tmp.appendingPathComponent("RouterUSB")
        try FileManager.default.createDirectory(at: mountedDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let profilesStore = ConnectionProfilesStore(fileURL: tmp.appendingPathComponent("profiles.json"))
        let credsStore = InMemoryCredentialsStore()
        let mounter = MockSMBMounter(resultDir: mountedDir)
        let vm = RemoteConnectionsViewModel(profilesStore: profilesStore, credentialsStore: credsStore, smbMounter: mounter)
        let pane = FilePaneViewModel(initialURL: tmp, volumeReader: VolumeInfoReader())

        vm.startNewProfile()
        vm.quickAddress = "ftp://alice:secret@192.168.1.10:2121/files"
        #expect(vm.applyQuickAddress())
        #expect(vm.draftPort == "2121")
        vm.setProtocol(.smb)
        #expect(vm.draftPort == "445")

        vm.quickAddress = "smb://192.168.1.1/usb"
        #expect(vm.applyQuickAddress())
        vm.draftUsername = "alice"
        vm.draftPassword = "pw1"
        vm.draftInitialPath = "/usb/manual"
        let saved = try #require(vm.saveDraft())
        let service = RemoteConnectionsViewModel.keychainService(for: saved.id)
        #expect(try credsStore.readPassword(forAccount: "alice", service: service) == "pw1")

        // Выбор профиля и ручная правка пути не затираются в connectAsync; затем смена на гостя чистит Keychain
        vm.selectProfile(saved)
        vm.draftInitialPath = "/usb/custom"
        vm.draftUseAnonymous = true
        let ok = await vm.connectAsync(to: pane)
        #expect(ok)
        #expect(try credsStore.readPassword(forAccount: "alice", service: service) == nil)
        let lastCall = try #require(mounter.invocations.withLock { $0.last })
        #expect(lastCall.profile.initialPath == "/usb/custom")
        #expect(lastCall.profile.useAnonymous)

        // Невалидный отредактированный quickAddress должен прерывать connectAsync
        vm.quickAddress = "smb:///badhost"
        #expect(await !vm.connectAsync(to: pane))
    }

    @Test("NetworkVFSProvider и FilePaneViewModel.evacuateVolume: анонимный FTP и границы путей тома")
    @MainActor
    func anonymousFTPAndVolumeBoundaryEvacuation() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MC-EVAC-\(UUID().uuidString)")
        let vol1 = tmp.appendingPathComponent("usb")
        let vol2 = tmp.appendingPathComponent("usb2")
        let home = tmp.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: vol1.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vol2.appendingPathComponent("movies"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let pane1 = FilePaneViewModel(initialURL: vol1.appendingPathComponent("docs"), volumeReader: VolumeInfoReader())
        pane1.toggleLock(at: 0)
        #expect(pane1.activeTab.isLocked)
        let pane2 = FilePaneViewModel(initialURL: vol2.appendingPathComponent("movies"), volumeReader: VolumeInfoReader())

        #expect(pane1.evacuateVolume(rootURL: vol1, fallbackURL: home))
        #expect(pane1.currentURL.standardizedFileURL == home.standardizedFileURL)
        #expect(!pane1.activeTab.isLocked)
        #expect(!pane2.evacuateVolume(rootURL: vol1, fallbackURL: home))
        #expect(pane2.currentURL.standardizedFileURL == vol2.appendingPathComponent("movies").standardizedFileURL)

        let entry = VolumeEntry(url: vol1, name: "usb", kind: .network, availableBytes: 0, totalBytes: 0, isEjectable: true)
        #expect(entry.kind == .network && entry.isEjectable)

        let profilesStore = ConnectionProfilesStore(fileURL: tmp.appendingPathComponent("profiles.json"))
        let profile = RemoteConnectionProfile(name: "FTP", protocolType: .ftp, host: "192.168.1.1", username: "u", initialPath: "/", useAnonymous: true)
        try profilesStore.upsert(profile)
        let transport = RecordingRemoteTransport()
        let provider = NetworkVFSProvider(profilesStore: profilesStore, credentialsStore: InMemoryCredentialsStore(), transport: transport)
        let items = try await provider.listDirectory(at: .remote(profileID: profile.id, path: "/"), includeHidden: false)
        #expect(items.contains(where: { $0.name == "pub" }))
        #expect(transport.seenUsers.withLock { $0 } == [""])
    }
}
