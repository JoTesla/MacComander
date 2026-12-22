import CoreModels
import Foundation

/// Сторона файловой панели.
public enum PanelSide: String, CaseIterable, Codable, Sendable {
    case left
    case right

    public var title: String {
        switch self {
        case .left: return L10n.t("pane.side.left", "Левая панель")
        case .right: return L10n.t("pane.side.right", "Правая панель")
        }
    }

    public func toggled() -> PanelSide {
        self == .left ? .right : .left
    }
}

/// Состояние одной вкладки файловой панели с поддержкой `Locked Tabs` и истории путей.
public struct PaneTabState: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var currentURL: URL
    public var rootLockURL: URL?
    public var history: [URL]
    public var historyIndex: Int
    public var sortDescriptor: FileSortDescriptor
    public var searchResultsID: UUID?
    public var virtualLocation: VFSLocation?
    public var viewMode: PaneViewMode

    enum CodingKeys: String, CodingKey {
        case id, title, currentURL, rootLockURL, history, historyIndex, sortDescriptor, searchResultsID, viewMode
    }

    public var currentLocation: VFSLocation {
        virtualLocation ?? .local(currentURL)
    }

    public var isLocked: Bool {
        rootLockURL != nil
    }

    public var isSearchResults: Bool {
        searchResultsID != nil
    }

    public var canGoBack: Bool {
        historyIndex > 0
    }

    public var canGoForward: Bool {
        historyIndex < history.count - 1
    }

    public init(
        id: UUID = UUID(),
        currentURL: URL,
        title: String? = nil,
        rootLockURL: URL? = nil,
        history: [URL]? = nil,
        historyIndex: Int? = nil,
        sortDescriptor: FileSortDescriptor = FileSortDescriptor(),
        searchResultsID: UUID? = nil,
        viewMode: PaneViewMode = .table
    ) {
        let normalized = currentURL.standardizedFileURL
        self.id = id
        self.currentURL = normalized
        self.title = title ?? Self.displayTitle(for: normalized)
        self.rootLockURL = rootLockURL?.standardizedFileURL
        let resolvedHistory = (history ?? [normalized]).map(\.standardizedFileURL)
        self.history = resolvedHistory.isEmpty ? [normalized] : resolvedHistory
        let maxIndex = max(0, self.history.count - 1)
        self.historyIndex = min(max(0, historyIndex ?? maxIndex), maxIndex)
        self.sortDescriptor = sortDescriptor
        self.searchResultsID = searchResultsID
        self.viewMode = viewMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let url = try c.decode(URL.self, forKey: .currentURL)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            currentURL: url,
            title: try c.decodeIfPresent(String.self, forKey: .title),
            rootLockURL: try c.decodeIfPresent(URL.self, forKey: .rootLockURL),
            history: try c.decodeIfPresent([URL].self, forKey: .history),
            historyIndex: try c.decodeIfPresent(Int.self, forKey: .historyIndex),
            sortDescriptor: try c.decodeIfPresent(FileSortDescriptor.self, forKey: .sortDescriptor) ?? FileSortDescriptor(),
            searchResultsID: try c.decodeIfPresent(UUID.self, forKey: .searchResultsID),
            viewMode: try c.decodeIfPresent(PaneViewMode.self, forKey: .viewMode) ?? .table
        )
    }

    /// Проверяет, разрешён ли переход по `url` с учётом ограничения `rootLockURL`.
    public func isURLAllowed(_ url: URL) -> Bool {
        guard let lockRoot = rootLockURL?.standardizedFileURL else {
            return true
        }
        let targetPath = url.standardizedFileURL.path
        let lockPath = lockRoot.path
        if lockPath == "/" {
            return true
        }
        return targetPath == lockPath || targetPath.hasPrefix(lockPath + "/")
    }

    /// Выполняет переход по указанному пути, не позволяя выйти выше `rootLockURL`.
    @discardableResult
    public mutating func navigate(to url: URL) -> Bool {
        let target = url.standardizedFileURL
        guard isURLAllowed(target) else {
            return false
        }
        let wasSearchResults = isSearchResults
        searchResultsID = nil
        virtualLocation = nil
        if target == currentURL && !wasSearchResults {
            return true
        }
        if historyIndex < history.count - 1 {
            history.removeSubrange((historyIndex + 1)...)
        }
        if target != currentURL {
            history.append(target)
        }
        if history.count > 50 {
            history.removeFirst(history.count - 50)
        }
        historyIndex = history.count - 1
        currentURL = target
        title = Self.displayTitle(for: target)
        return true
    }

    /// Возврат к предыдущей директории в истории.
    @discardableResult
    public mutating func goBack() -> Bool {
        guard canGoBack else { return false }
        let candidate = history[historyIndex - 1]
        guard isURLAllowed(candidate) else { return false }
        searchResultsID = nil
        virtualLocation = nil
        historyIndex -= 1
        currentURL = candidate
        title = Self.displayTitle(for: candidate)
        return true
    }

    /// Переход вперёд по истории.
    @discardableResult
    public mutating func goForward() -> Bool {
        guard canGoForward else { return false }
        let candidate = history[historyIndex + 1]
        guard isURLAllowed(candidate) else { return false }
        searchResultsID = nil
        virtualLocation = nil
        historyIndex += 1
        currentURL = candidate
        title = Self.displayTitle(for: candidate)
        return true
    }

    /// Закрепляет или открепляет вкладку на текущей директории.
    public mutating func toggleLock() {
        if isLocked {
            rootLockURL = nil
        } else {
            rootLockURL = currentURL.standardizedFileURL
        }
    }

    /// Создаёт копию вкладки с новым идентификатором и текущим видом отображения.
    public func duplicated() -> PaneTabState {
        PaneTabState(
            currentURL: currentURL,
            title: title,
            rootLockURL: rootLockURL,
            history: history,
            historyIndex: historyIndex,
            sortDescriptor: sortDescriptor,
            viewMode: viewMode
        )
    }

    /// Короткое имя папки для заголовка вкладки.
    public static func displayTitle(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path == "/" {
            return "/"
        }
        let name = url.lastPathComponent
        return name.isEmpty ? path : name
    }
}

/// Сериализуемый снимок состояния вкладок обеих панелей.
public struct WorkspaceSessionSnapshot: Codable, Sendable {
    public var leftTabs: [PaneTabState]
    public var leftActiveIndex: Int
    public var rightTabs: [PaneTabState]
    public var rightActiveIndex: Int
    public var activePanel: PanelSide
    public var showHiddenFiles: Bool

    public static let defaultStorageKey = "com.maccomander.workspace-session.v1"
    private static let legacyStorageKey = "com.maccommander.workspace-session.v1"
    private static let legacyBundleSuite = "com.maccommander.app"

    public func save(to defaults: UserDefaults = .standard, key: String = defaultStorageKey) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: key)
        }
    }

    public static func load(
        from defaults: UserDefaults = .standard,
        key: String = defaultStorageKey
    ) -> WorkspaceSessionSnapshot? {
        let legacyData: Data? = if key == defaultStorageKey {
            defaults.data(forKey: legacyStorageKey)
                ?? (defaults === UserDefaults.standard
                    ? UserDefaults(suiteName: legacyBundleSuite)?.data(forKey: legacyStorageKey)
                    : nil)
        } else {
            nil
        }
        guard let data = defaults.data(forKey: key) ?? legacyData else {
            return nil
        }
        return try? JSONDecoder().decode(WorkspaceSessionSnapshot.self, from: data)
    }
}
