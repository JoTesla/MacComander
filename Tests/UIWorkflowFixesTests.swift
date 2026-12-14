import AppKit
import CoreModels
@testable import CoreNetwork
import Foundation
@testable import MacComanderUI
import Network
import Testing

@Suite("UI Workflow Fixes Tests")
struct UIWorkflowFixesTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacComanderUIFixes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeItem(
        name: String,
        isDirectory: Bool = false,
        isParentEntry: Bool = false,
        size: Int64? = 100,
        modificationDate: Date = Date(timeIntervalSince1970: 1_700_000_000),
        baseURL: URL
    ) -> FileItem {
        FileItem(
            name: name,
            isDirectory: isDirectory,
            isParentEntry: isParentEntry,
            size: isDirectory ? nil : size,
            modificationDate: modificationDate,
            location: .local(baseURL.appendingPathComponent(name))
        )
    }

    @Test("compareDirectories: выделение различающихся, новых и конфликтных записей с пропуском .. и равных папок")
    @MainActor
    func compareDirectoriesHighlightsDifferences() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let leftDir = root.appendingPathComponent("left")
        let rightDir = root.appendingPathComponent("right")

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let leftPane = FilePaneViewModel(initialURL: leftDir)
        let rightPane = FilePaneViewModel(initialURL: rightDir)

        let lParent = makeItem(name: "..", isDirectory: true, isParentEntry: true, baseURL: leftDir)
        let lBin = makeItem(name: "bin", isDirectory: true, baseURL: leftDir)
        let lUniqueDir = makeItem(name: "only_left_dir", isDirectory: true, baseURL: leftDir)
        let lCfg = makeItem(name: "pyvenv.cfg", size: 293, modificationDate: baseDate, baseURL: leftDir)
        let lSame = makeItem(name: "same.txt", size: 50, modificationDate: baseDate, baseURL: leftDir)
        let lNewer = makeItem(name: "log.txt", size: 50, modificationDate: baseDate.addingTimeInterval(10), baseURL: leftDir)
        let lOnly = makeItem(name: "left_only.txt", size: 10, modificationDate: baseDate, baseURL: leftDir)
        let lKindConflict = makeItem(name: "conflict", isDirectory: false, size: 12, modificationDate: baseDate, baseURL: leftDir)

        let rParent = makeItem(name: "..", isDirectory: true, isParentEntry: true, baseURL: rightDir)
        let rBin = makeItem(name: "bin", isDirectory: true, baseURL: rightDir)
        let rCfg = makeItem(name: "pyvenv.cfg", size: 296, modificationDate: baseDate, baseURL: rightDir)
        let rSame = makeItem(name: "same.txt", size: 50, modificationDate: baseDate.addingTimeInterval(1.5), baseURL: rightDir)
        let rOlder = makeItem(name: "log.txt", size: 50, modificationDate: baseDate, baseURL: rightDir)
        let rOnly = makeItem(name: "right_only.txt", size: 20, modificationDate: baseDate, baseURL: rightDir)
        let rKindConflict = makeItem(name: "conflict", isDirectory: true, baseURL: rightDir)

        leftPane.replaceItemsForTesting([lParent, lBin, lUniqueDir, lCfg, lSame, lNewer, lOnly, lKindConflict])
        rightPane.replaceItemsForTesting([rParent, rBin, rCfg, rSame, rOlder, rOnly, rKindConflict])

        let tools = ToolsCoordinator()
        let summary = tools.compareDirectories(leftPane: leftPane, rightPane: rightPane)

        #expect(summary.leftSelectedCount == 5)
        #expect(summary.rightSelectedCount == 3)
        #expect(summary.hasDifferences)
        #expect(leftPane.selectedIDs == [lUniqueDir.id, lCfg.id, lNewer.id, lOnly.id, lKindConflict.id])
        #expect(rightPane.selectedIDs == [rCfg.id, rOnly.id, rKindConflict.id])

        leftPane.replaceItemsForTesting([lParent, lBin, lSame])
        rightPane.replaceItemsForTesting([rParent, rBin, rSame])
        let equalSummary = tools.compareDirectories(leftPane: leftPane, rightPane: rightPane)
        #expect(!equalSummary.hasDifferences)
        #expect(equalSummary.statusMessage == "Каталоги совпадают: различий не найдено")
        #expect(leftPane.selectedIDs.isEmpty)
        #expect(rightPane.selectedIDs.isEmpty)
    }

    @Test("openCompare: при курсоре на .. или папке выделяет отличия, а при 2 файлах открывает окно сравнения")
    @MainActor
    func openCompareFallsBackToDirectoryCompare() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let leftDir = root.appendingPathComponent("a")
        let rightDir = root.appendingPathComponent("b")

        let leftPane = FilePaneViewModel(initialURL: leftDir)
        let rightPane = FilePaneViewModel(initialURL: rightDir)

        let lParent = makeItem(name: "..", isDirectory: true, isParentEntry: true, baseURL: leftDir)
        let rParent = makeItem(name: "..", isDirectory: true, isParentEntry: true, baseURL: rightDir)
        let lCfg = makeItem(name: "pyvenv.cfg", size: 293, baseURL: leftDir)
        let rCfg = makeItem(name: "pyvenv.cfg", size: 296, baseURL: rightDir)

        leftPane.replaceItemsForTesting([lParent, lCfg])
        rightPane.replaceItemsForTesting([rParent, rCfg])
        leftPane.cursorID = lParent.id
        rightPane.cursorID = rParent.id

        let tools = ToolsCoordinator()
        let message = tools.openCompare(activePane: rightPane, leftPane: leftPane, rightPane: rightPane)
        #expect(!tools.isComparePresented)
        #expect(message == "Сравнение каталогов: выделено слева 1, справа 1")
        #expect(leftPane.selectedIDs == [lCfg.id])
        #expect(rightPane.selectedIDs == [rCfg.id])

        let explicitOnlyMsg = tools.openCompareFilesOnly(activePane: rightPane, leftPane: leftPane, rightPane: rightPane)
        #expect(explicitOnlyMsg != nil)
        #expect(!tools.isComparePresented)

        leftPane.cursorID = lCfg.id
        rightPane.cursorID = rCfg.id
        let fileCompareMsg = tools.openCompare(activePane: rightPane, leftPane: leftPane, rightPane: rightPane)
        #expect(fileCompareMsg == nil)
        #expect(tools.isComparePresented)
    }

    @Test("WorkspaceFunctionKeyMonitor: классификация F9, F4 и Shift+F2")
    func functionKeyClassification() {
        let f9String = String(UnicodeScalar(NSF9FunctionKey)!)
        let f4String = String(UnicodeScalar(NSF4FunctionKey)!)
        let f2String = String(UnicodeScalar(NSF2FunctionKey)!)

        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 101,
                charactersIgnoringModifiers: f9String,
                modifierFlags: [.function],
                isTextInputFocused: false
            ) == .toggleTerminal
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 101,
                charactersIgnoringModifiers: f9String,
                modifierFlags: [.function],
                isTextInputFocused: true
            ) == .toggleTerminal
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 118,
                charactersIgnoringModifiers: f4String,
                modifierFlags: [.function],
                isTextInputFocused: false
            ) == .editFile
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 118,
                charactersIgnoringModifiers: f4String,
                modifierFlags: [.function],
                isTextInputFocused: true
            ) == nil
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 120,
                charactersIgnoringModifiers: f2String,
                modifierFlags: [.shift, .function],
                isTextInputFocused: false
            ) == .compareDirectories
        )
        #expect(
            WorkspaceFunctionKeyMonitor.classify(
                keyCode: 101,
                charactersIgnoringModifiers: f9String,
                modifierFlags: [.command, .function],
                isTextInputFocused: false
            ) == nil
        )
    }

    @Test("RemoteConnectionsViewModel: синхронное выделение и сброс Bonjour-устройства")
    @MainActor
    func remoteConnectionsDiscoveredSelectionState() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let profilesURL = tmp.appendingPathComponent("profiles.json")
        let vm = RemoteConnectionsViewModel(
            profilesStore: ConnectionProfilesStore(fileURL: profilesURL),
            credentialsStore: InMemoryCredentialsStore()
        )

        let service = DiscoveredNetworkService(
            id: "smb::Keenetic-USB",
            displayName: "Keenetic-USB",
            protocolType: .smb,
            endpoint: NWEndpoint.service(name: "Keenetic-USB", type: "_smb._tcp", domain: "local.", interface: nil)
        )

        vm.markDiscoveredServiceSelected(service)
        #expect(vm.selectedProfileID == nil)
        #expect(vm.selectedDiscoveredServiceID == service.id)

        vm.applyDiscoveredService(service, host: "192.168.1.1", port: 445)
        #expect(vm.selectedProfileID == nil)
        #expect(vm.selectedDiscoveredServiceID == service.id)
        #expect(vm.draftHost == "192.168.1.1")

        let profile = RemoteConnectionProfile(name: "NAS", protocolType: .smb, host: "10.0.0.2")
        vm.selectProfile(profile)
        #expect(vm.selectedProfileID == profile.id)
        #expect(vm.selectedDiscoveredServiceID == nil)

        vm.markDiscoveredServiceSelected(service)
        #expect(vm.selectedDiscoveredServiceID == service.id)
        vm.startNewProfile()
        #expect(vm.selectedDiscoveredServiceID == nil)
        #expect(vm.selectedProfileID == nil)
    }

    @Test("WorkspaceViewModel.postNotification: обновление текста и инкремент токена")
    @MainActor
    func workspaceNotificationTokenIncrements() {
        let workspace = WorkspaceViewModel(defaults: UserDefaults(suiteName: "MC-UIFixes-\(UUID().uuidString)")!)
        #expect(workspace.notificationToken == 0)

        workspace.postNotification("Нет различий")
        #expect(workspace.lastNotification == "Нет различий")
        #expect(workspace.notificationToken == 1)

        workspace.postNotification("Нет различий")
        #expect(workspace.notificationToken == 2)
    }
}
