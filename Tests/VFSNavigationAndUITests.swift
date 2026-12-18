import CoreArchives
import CoreModels
import CoreNetwork
import Foundation
import MacComanderUI
import os
import Testing

private final class UIMockRemoteTransport: RemoteTransport, Sendable {
    let files = OSAllocatedUnfairLock<[String: Data]>(initialState: [
        "/docs/notes.txt": Data("REMOTE_NOTES".utf8),
        "/readme.md": Data("ROOT_README".utf8)
    ])

    func listEntries(profile: RemoteConnectionProfile, password: String?, path: String) async throws -> [RemoteEntry] {
        let prefix = path.hasSuffix("/") ? path : "\(path)/"
        return files.withLock { dict in
            var dirs = Set<String>()
            var fileSizes: [String: Int64] = [:]
            for (key, data) in dict where key.hasPrefix(prefix) {
                let parts = key.dropFirst(prefix.count).split(separator: "/")
                guard let first = parts.first else { continue }
                let name = String(first)
                if parts.count > 1 {
                    dirs.insert(name)
                } else {
                    fileSizes[name] = Int64(data.count)
                }
            }
            var result = dirs.sorted().map { RemoteEntry(name: $0, isDirectory: true) }
            result.append(contentsOf: fileSizes.keys.sorted().map { RemoteEntry(name: $0, isDirectory: false, size: fileSizes[$0]) })
            return result
        }
    }

    func download(profile: RemoteConnectionProfile, password: String?, remotePath: String, to localURL: URL) async throws {
        guard let data = files.withLock({ $0[remotePath] }) else { throw VFSError.notFound(remotePath) }
        try data.write(to: localURL)
    }

    func upload(profile: RemoteConnectionProfile, password: String?, from localURL: URL, to remotePath: String) async throws {
        files.withLock { $0[remotePath] = try? Data(contentsOf: localURL) }
    }

    func makeDirectory(profile: RemoteConnectionProfile, password: String?, path: String) async throws {}

    func delete(profile: RemoteConnectionProfile, password: String?, path: String) async throws {
        files.withLock { _ = $0.removeValue(forKey: path) }
    }
}

@Suite("VFSNavigationAndUI Tests")
struct VFSNavigationAndUITests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderVFSUI-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func waitUntilLoaded(_ pane: FilePaneViewModel, condition: @escaping () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if !pane.isLoading && condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test("RemoteConnectionsViewModel: профиль, InMemoryCredentialsStore, подключение к панели и удаление")
    @MainActor
    func remoteConnectionsLifecycle() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let profilesStore = ConnectionProfilesStore(fileURL: root.appendingPathComponent("profiles.json"))
        let credsStore = InMemoryCredentialsStore()
        let netProvider = NetworkVFSProvider(
            profilesStore: profilesStore,
            credentialsStore: credsStore,
            transport: UIMockRemoteTransport()
        )
        let vm = RemoteConnectionsViewModel(
            profilesStore: profilesStore,
            credentialsStore: credsStore,
            networkProvider: netProvider
        )
        vm.startNewProfile()
        vm.draftName = "Test SFTP"
        vm.draftProtocol = .sftp
        vm.draftHost = "sftp.local"
        vm.draftUsername = "alice"
        vm.draftPassword = "secret"
        vm.draftInitialPath = "/docs"

        let saved = try #require(vm.saveDraft())
        let service = RemoteConnectionsViewModel.keychainService(for: saved.id)
        #expect(try credsStore.readPassword(forAccount: "alice", service: service) == "secret")

        let pane = FilePaneViewModel(initialURL: root)
        #expect(vm.connect(to: pane))
        try await waitUntilLoaded(pane) { pane.items.contains(where: { $0.name == "notes.txt" }) }
        #expect(pane.items.contains(where: { $0.name == "notes.txt" }))
        #expect(pane.currentDisplayPath == "/docs")

        pane.goUp()
        try await waitUntilLoaded(pane) { pane.currentDisplayPath == "/" && pane.items.contains(where: { $0.name == "readme.md" }) }
        #expect(pane.items.contains(where: { $0.name == "readme.md" }))
        let docsDir = try #require(pane.items.first(where: { $0.name == "docs" && $0.isDirectory }))
        pane.openItem(docsDir)
        try await waitUntilLoaded(pane) { pane.currentDisplayPath == "/docs" && pane.items.contains(where: { $0.name == "notes.txt" }) }
        #expect(pane.items.contains(where: { $0.name == "notes.txt" }))
        let parentEntry = try #require(pane.items.first(where: { $0.isParentEntry }))
        pane.openItem(parentEntry)
        try await waitUntilLoaded(pane) { pane.currentDisplayPath == "/" }
        #expect(pane.currentDisplayPath == "/")
        #expect(pane.cursorID == docsDir.id)

        vm.deleteSelectedProfile()
        #expect(vm.profiles.isEmpty)
        #expect(try credsStore.readPassword(forAccount: "alice", service: service) == nil)
    }

    @Test("Навигация в реальный .zip через FilePaneViewModel, возврат с курсором и copyOut/copyIn (F5)")
    @MainActor
    func archivePaneNavigationAndCopy() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src")
        let subDir = srcDir.appendingPathComponent("sub")
        let destDir = root.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        try Data("TOP_DATA".utf8).write(to: srcDir.appendingPathComponent("top.txt"))
        try Data("SUB_DATA".utf8).write(to: subDir.appendingPathComponent("inside.txt"))
        let extraFile = root.appendingPathComponent("extra.txt")
        try Data("EXTRA_DATA".utf8).write(to: extraFile)

        let zipURL = root.appendingPathComponent("bundle.zip")
        let archiver = ArchiveVFSProvider()
        try await archiver.copyIn(localSourceURL: srcDir.appendingPathComponent("top.txt"), to: .archive(archiveURL: zipURL, innerPath: ""))
        try await archiver.copyIn(localSourceURL: subDir, to: .archive(archiveURL: zipURL, innerPath: ""))

        let suiteName = "MacComanderVFSNav.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        _ = workspace.leftPane.navigate(to: root)
        _ = workspace.rightPane.navigate(to: destDir)
        try await waitUntilLoaded(workspace.leftPane) { workspace.leftPane.items.contains(where: { $0.name == "bundle.zip" }) }

        let zipItem = try #require(workspace.leftPane.items.first(where: { $0.name == "bundle.zip" }))
        workspace.leftPane.openItem(zipItem)
        try await waitUntilLoaded(workspace.leftPane) { workspace.leftPane.items.contains(where: { $0.name == "sub" }) }
        #expect(workspace.leftPane.currentDisplayPath == "bundle.zip")

        // Вход в подпапку архива
        let subItem = try #require(workspace.leftPane.items.first(where: { $0.name == "sub" }))
        workspace.leftPane.openItem(subItem)
        try await waitUntilLoaded(workspace.leftPane) { workspace.leftPane.items.contains(where: { $0.name == "inside.txt" }) }
        #expect(workspace.leftPane.currentDisplayPath == "bundle.zip:/sub")

        // Выход через ".." в корень архива с сохранением курсора на sub
        let parentInSub = try #require(workspace.leftPane.items.first(where: { $0.isParentEntry }))
        workspace.leftPane.openItem(parentInSub)
        try await waitUntilLoaded(workspace.leftPane) { workspace.leftPane.currentDisplayPath == "bundle.zip" && workspace.leftPane.items.contains(where: { $0.name == "top.txt" }) }
        #expect(workspace.leftPane.cursorID == subItem.id)

        // F5 copyOut из корня архива в правую локальную панель
        let coordinator = OperationsCoordinator(workspace: workspace)
        let topItem = try #require(workspace.leftPane.items.first(where: { $0.name == "top.txt" }))
        await coordinator.performVFSCopy(items: [topItem], from: workspace.leftPane, to: workspace.rightPane, workspace: workspace)
        #expect(try String(contentsOf: destDir.appendingPathComponent("top.txt"), encoding: .utf8) == "TOP_DATA")

        // F5 copyIn из локальной папки обратно в архив
        let extraItem = FileItem(name: "extra.txt", isDirectory: false, size: 10, location: .local(extraFile))
        await coordinator.performVFSCopy(items: [extraItem], from: workspace.rightPane, to: workspace.leftPane, workspace: workspace)
        try await waitUntilLoaded(workspace.leftPane) { workspace.leftPane.items.contains(where: { $0.name == "extra.txt" }) }
        #expect(workspace.leftPane.items.contains(where: { $0.name == "extra.txt" }))

        // Выход из корня архива обратно в локальную папку с сохранением курсора на bundle.zip
        let parentInRoot = try #require(workspace.leftPane.items.first(where: { $0.isParentEntry }))
        workspace.leftPane.openItem(parentInRoot)
        try await waitUntilLoaded(workspace.leftPane) { workspace.leftPane.currentLocation == .local(root.standardizedFileURL) && workspace.leftPane.cursorID == zipItem.id }
        #expect(workspace.leftPane.currentLocation == .local(root.standardizedFileURL))
        #expect(workspace.leftPane.cursorID == zipItem.id)
    }
}
