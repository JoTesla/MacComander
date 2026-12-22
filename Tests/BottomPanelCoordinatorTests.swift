import CoreModels
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Bottom Panel Coordinator & Analyzer Display Mode Tests", .serialized)
struct BottomPanelCoordinatorTests {

    @MainActor
    private final class StopRecorder {
        var stoppedSessionIDs: [ObjectIdentifier] = []
    }

    @Test("Несколько вкладок терминала: нумерация, переключение и независимое закрытие")
    @MainActor
    func multipleTerminalTabsLifecycle() {
        let recorder = StopRecorder()
        let coordinator = BottomPanelCoordinator(
            sessionFactory: { PTYTerminalSession() },
            autoStartSessions: false,
            onStopSession: { recorder.stoppedSessionIDs.append(ObjectIdentifier($0)) }
        )

        #expect(!coordinator.isVisible)
        #expect(!coordinator.hasAnyTab)

        let tab1 = coordinator.openNewTerminalTab(syncURL: URL(fileURLWithPath: "/tmp"))
        #expect(tab1.number == 1)
        #expect(coordinator.isVisible)
        #expect(coordinator.isTerminalTabActive)
        #expect(coordinator.activeTab == .terminal(tab1.id))

        let tab2 = coordinator.openNewTerminalTab(syncURL: URL(fileURLWithPath: "/Users"))
        #expect(tab2.number == 2)
        #expect(coordinator.terminalTabs.count == 2)
        #expect(coordinator.activeTab == .terminal(tab2.id))
        #expect(recorder.stoppedSessionIDs.isEmpty)

        // Переключение между вкладками не останавливает PTY-сессии
        coordinator.selectTab(.terminal(tab1.id))
        #expect(coordinator.activeTab == .terminal(tab1.id))
        #expect(recorder.stoppedSessionIDs.isEmpty)

        // Скрытие панели через toggleTerminal сохраняет живые сессии
        coordinator.toggleTerminal(syncURL: nil)
        #expect(!coordinator.isVisible)
        #expect(coordinator.terminalTabs.count == 2)
        #expect(recorder.stoppedSessionIDs.isEmpty)

        // Повторный toggle восстанавливает последнюю активную вкладку
        coordinator.toggleTerminal(syncURL: nil)
        #expect(coordinator.isVisible)
        #expect(coordinator.activeTab == .terminal(tab1.id))

        // Закрытие первой вкладки останавливает только её сессию
        coordinator.closeTerminalTab(id: tab1.id)
        #expect(recorder.stoppedSessionIDs == [ObjectIdentifier(tab1.session)])
        #expect(coordinator.terminalTabs.count == 1)
        #expect(coordinator.activeTab == .terminal(tab2.id))
        #expect(coordinator.isVisible)

        // Закрытие последней вкладки скрывает панель
        coordinator.closeTerminalTab(id: tab2.id)
        #expect(recorder.stoppedSessionIDs.count == 2)
        #expect(!coordinator.isVisible)
        #expect(coordinator.activeTab == nil)
    }

    @Test("Вкладка Анализатора диска существует в единственном экземпляре рядом с терминалами")
    @MainActor
    func singletonAnalyzerTabAlongsideTerminals() {
        let recorder = StopRecorder()
        let coordinator = BottomPanelCoordinator(
            sessionFactory: { PTYTerminalSession() },
            autoStartSessions: false,
            onStopSession: { recorder.stoppedSessionIDs.append(ObjectIdentifier($0)) }
        )

        var openedRoots: [String] = []
        let term = coordinator.openNewTerminalTab(syncURL: URL(fileURLWithPath: "/tmp"))
        coordinator.openOrToggleDiskAnalyzer(
            syncURL: URL(fileURLWithPath: "/tmp/a"),
            currentScanRoot: nil,
            onOpenRoot: { openedRoots.append($0.path) }
        )
        #expect(coordinator.isDiskAnalyzerOpen)
        #expect(coordinator.isDiskAnalyzerTabActive)
        #expect(openedRoots == ["/tmp/a"])
        // Терминал не остановлен при переходе на вкладку анализатора
        #expect(recorder.stoppedSessionIDs.isEmpty)

        // Повторное открытие по той же папке скрывает панель, не создавая вторую вкладку
        coordinator.openOrToggleDiskAnalyzer(
            syncURL: URL(fileURLWithPath: "/tmp/a"),
            currentScanRoot: URL(fileURLWithPath: "/tmp/a"),
            onOpenRoot: { openedRoots.append($0.path) }
        )
        #expect(!coordinator.isVisible)
        #expect(coordinator.isDiskAnalyzerOpen)

        // Закрытие вкладки анализатора возвращает фокус на терминал
        coordinator.selectTab(.diskAnalyzer)
        #expect(coordinator.isVisible)
        coordinator.closeDiskAnalyzerTab()
        #expect(!coordinator.isDiskAnalyzerOpen)
        #expect(coordinator.activeTab == .terminal(term.id))
        #expect(coordinator.isVisible)
        #expect(recorder.stoppedSessionIDs.isEmpty)

        coordinator.stopAllSessions()
        #expect(recorder.stoppedSessionIDs == [ObjectIdentifier(term.session)])
        #expect(!coordinator.isVisible)
    }

    @Test("AppSettingsStore сохраняет diskAnalyzerDisplayMode и безопасно читает старый JSON")
    @MainActor
    func settingsPersistsAnalyzerDisplayMode() throws {
        let suite = "MC-BottomPanel-Settings-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(store.diskAnalyzerDisplayMode == .bottomPanel)

        store.diskAnalyzerDisplayMode = .separateWindow
        let reloaded = AppSettingsStore(defaults: defaults, storageKey: "test.settings")
        #expect(reloaded.diskAnalyzerDisplayMode == .separateWindow)

        // Старый JSON без поля diskAnalyzerDisplayMode должен безопасно откатиться к .bottomPanel
        let legacyJSON = #"{}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettingsPayload.self, from: legacyJSON)
        #expect(decoded.diskAnalyzerDisplayMode == .bottomPanel)
    }
}
