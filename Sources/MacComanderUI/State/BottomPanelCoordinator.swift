import CoreModels
import Foundation
import SwiftUI

/// Идентификатор вкладки общей нижней панели (несколько терминалов + 1 анализатор диска).
public enum BottomPanelTabID: Hashable, Sendable {
    case terminal(UUID)
    case diskAnalyzer
}

/// Одна вкладка встроенного терминала, владеющая живой PTY-сессией.
@MainActor
public struct BottomTerminalTab: Identifiable {
    public let id: UUID
    public let number: Int
    public let session: PTYTerminalSession

    public init(id: UUID = UUID(), number: Int, session: PTYTerminalSession) {
        self.id = id
        self.number = number
        self.session = session
    }
}

/// Координатор многовкладочной нижней панели (живые терминалы + единая вкладка анализатора).
@MainActor
public final class BottomPanelCoordinator: ObservableObject {
    @Published public private(set) var terminalTabs: [BottomTerminalTab] = []
    @Published public private(set) var isDiskAnalyzerOpen: Bool = false
    @Published public var activeTab: BottomPanelTabID?
    @Published public var isVisible: Bool = false

    private var nextTerminalNumber: Int = 1
    private var lastActiveTerminalID: UUID?
    private let sessionFactory: () -> PTYTerminalSession
    private let autoStartSessions: Bool
    private let onStopSession: (PTYTerminalSession) -> Void

    public init(
        sessionFactory: @escaping () -> PTYTerminalSession = { PTYTerminalSession() },
        autoStartSessions: Bool = true,
        onStopSession: @escaping (PTYTerminalSession) -> Void = { $0.stop() }
    ) {
        self.sessionFactory = sessionFactory
        self.autoStartSessions = autoStartSessions
        self.onStopSession = onStopSession
    }

    public var isTerminalTabActive: Bool {
        if case .terminal = activeTab { return true }
        return false
    }

    public var isDiskAnalyzerTabActive: Bool {
        activeTab == .diskAnalyzer
    }

    public var activeTerminalTab: BottomTerminalTab? {
        guard case .terminal(let id) = activeTab else { return nil }
        return terminalTabs.first(where: { $0.id == id })
    }

    public var hasAnyTab: Bool {
        !terminalTabs.isEmpty || isDiskAnalyzerOpen
    }

    /// Создаёт новую вкладку терминала и делает её активной в нижней панели.
    @discardableResult
    public func openNewTerminalTab(syncURL: URL?) -> BottomTerminalTab {
        let session = sessionFactory()
        let tab = BottomTerminalTab(number: nextTerminalNumber, session: session)
        nextTerminalNumber += 1
        terminalTabs.append(tab)
        if autoStartSessions {
            session.startIfNeeded(initialDirectory: syncURL)
            session.preloadCompletionData()
            session.requestInputFocus()
        }
        lastActiveTerminalID = tab.id
        activeTab = .terminal(tab.id)
        isVisible = true
        return tab
    }

    /// Переключает видимость терминала, сохраняя живые PTY-сессии при сворачивании.
    public func toggleTerminal(syncURL: URL?) {
        if isVisible && isTerminalTabActive {
            isVisible = false
            return
        }
        if terminalTabs.isEmpty {
            _ = openNewTerminalTab(syncURL: syncURL)
            return
        }
        let targetID = terminalTabs.first(where: { $0.id == lastActiveTerminalID })?.id ?? terminalTabs.last!.id
        lastActiveTerminalID = targetID
        activeTab = .terminal(targetID)
        isVisible = true
        syncActiveTerminalDirectory(to: syncURL)
        activeTerminalTab?.session.requestInputFocus()
    }

    /// Открывает/фокусирует единственную вкладку анализатора в нижней панели или скрывает панель при повторном нажатии.
    public func openOrToggleDiskAnalyzer(
        syncURL: URL?,
        currentScanRoot: URL?,
        hasLoadedContent: Bool = true,
        onOpenRoot: (URL) -> Void
    ) {
        if !isDiskAnalyzerOpen {
            isDiskAnalyzerOpen = true
            activeTab = .diskAnalyzer
            isVisible = true
            if let syncURL { onOpenRoot(syncURL) }
            return
        }
        if !isVisible || !isDiskAnalyzerTabActive {
            activeTab = .diskAnalyzer
            isVisible = true
            if !hasLoadedContent, let syncURL { onOpenRoot(syncURL) }
            return
        }
        if let syncURL, currentScanRoot?.standardizedFileURL != syncURL.standardizedFileURL || !hasLoadedContent {
            onOpenRoot(syncURL)
        } else {
            isVisible = false
        }
    }

    /// Открывает или активирует вкладку анализатора из таббара нижней панели.
    public func openDiskAnalyzerTab(
        syncURL: URL?,
        hasLoadedContent: Bool = true,
        onOpenRoot: (URL) -> Void
    ) {
        let wasOpen = isDiskAnalyzerOpen
        isDiskAnalyzerOpen = true
        activeTab = .diskAnalyzer
        isVisible = true
        if (!wasOpen || !hasLoadedContent), let syncURL {
            onOpenRoot(syncURL)
        }
    }

    /// Выбирает существующую вкладку нижней панели и показывает панель.
    public func selectTab(_ tab: BottomPanelTabID) {
        switch tab {
        case .terminal(let id):
            guard let target = terminalTabs.first(where: { $0.id == id }) else { return }
            lastActiveTerminalID = target.id
            activeTab = .terminal(target.id)
            isVisible = true
            target.session.requestInputFocus()
        case .diskAnalyzer:
            guard isDiskAnalyzerOpen else { return }
            activeTab = .diskAnalyzer
            isVisible = true
        }
    }

    /// Закрывает вкладку терминала, останавливая только её PTY-сессию.
    public func closeTerminalTab(id: UUID) {
        guard let index = terminalTabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = terminalTabs.remove(at: index)
        onStopSession(removed.session)

        if lastActiveTerminalID == id {
            lastActiveTerminalID = terminalTabs.last?.id
        }
        guard activeTab == .terminal(id) else { return }

        if !terminalTabs.isEmpty {
            let nextIndex = min(index, terminalTabs.count - 1)
            let nextID = terminalTabs[nextIndex].id
            lastActiveTerminalID = nextID
            activeTab = .terminal(nextID)
        } else if isDiskAnalyzerOpen {
            activeTab = .diskAnalyzer
        } else {
            activeTab = nil
            isVisible = false
        }
    }

    /// Закрывает вкладку анализатора; если вкладок больше нет, скрывает нижнюю панель.
    public func closeDiskAnalyzerTab() {
        isDiskAnalyzerOpen = false
        guard activeTab == .diskAnalyzer else { return }
        if let fallback = terminalTabs.first(where: { $0.id == lastActiveTerminalID }) ?? terminalTabs.last {
            lastActiveTerminalID = fallback.id
            activeTab = .terminal(fallback.id)
        } else {
            activeTab = nil
            isVisible = false
        }
    }

    /// Синхронизирует `cd` только для активной терминальной вкладки, пока панель видна.
    public func syncActiveTerminalDirectory(to url: URL?) {
        guard isVisible, let url, let tab = activeTerminalTab else { return }
        tab.session.syncDirectory(to: url)
    }

    /// Скрывает нижнюю панель без завершения процессов в открытых терминалах.
    public func hide() {
        isVisible = false
    }

    /// Останавливает все открытые PTY-сессии (вызывается при завершении приложения).
    public func stopAllSessions() {
        for tab in terminalTabs {
            onStopSession(tab.session)
        }
        terminalTabs.removeAll()
        lastActiveTerminalID = nil
        if isDiskAnalyzerOpen {
            activeTab = .diskAnalyzer
        } else {
            activeTab = nil
            isVisible = false
        }
    }
}
