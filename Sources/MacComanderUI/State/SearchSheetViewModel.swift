import CoreModels
import CoreOperations
import Foundation

/// Единица измерения размера в окне расширенного поиска.
public enum SearchSizeUnit: String, CaseIterable, Sendable {
    case bytes = "B"
    case kilobytes = "KB"
    case megabytes = "MB"

    public var title: String {
        switch self {
        case .bytes: return L10n.t("unit.bytes", "Б")
        case .kilobytes: return L10n.t("unit.kb", "КБ")
        case .megabytes: return L10n.t("unit.mb", "МБ")
        }
    }

    public var multiplier: Int64 {
        switch self {
        case .bytes: return 1
        case .kilobytes: return 1_024
        case .megabytes: return 1_048_576
        }
    }
}

/// Модель состояния диалога расширенного поиска (`Alt+F7` / `Cmd+F`).
@MainActor
public final class SearchSheetViewModel: ObservableObject {
    @Published public var rootPath: String
    @Published public var namePattern: String = "*"
    @Published public var isRegexName: Bool = false
    @Published public var contentQuery: String = ""
    @Published public var contentEncoding: TextEncodingOption = .auto
    @Published public var isCaseSensitiveContent: Bool = false
    @Published public var useSizeFilter: Bool = false
    @Published public var sizeOperator: SizeComparisonOperator = .greaterThan
    @Published public var sizeValueText: String = "1"
    @Published public var sizeUnit: SearchSizeUnit = .kilobytes
    @Published public var useDateFrom: Bool = false
    @Published public var dateFrom: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @Published public var useDateTo: Bool = false
    @Published public var dateTo: Date = Date()
    @Published public var includeHidden: Bool = false
    @Published public var onlyDirectories: Bool = false
    @Published public var onlyExecutable: Bool = false

    @Published public private(set) var results: [FileItem] = []
    @Published public private(set) var isSearching: Bool = false
    @Published public var errorMessage: String?
    @Published public var selectedResultID: FileItem.ID?

    private let engine: FileSearchEngine
    private var searchTask: Task<Void, Never>?

    public init(initialRootURL: URL, engine: FileSearchEngine = FileSearchEngine()) {
        self.rootPath = initialRootURL.standardizedFileURL.path
        self.engine = engine
    }

    public func startSearch() {
        stopSearch()
        results.removeAll()
        selectedResultID = nil
        errorMessage = nil

        let expanded = (rootPath as NSString).expandingTildeInPath
        let rootURL = URL(fileURLWithPath: expanded).standardizedFileURL

        var sizeFilter: FileSizeFilter?
        if useSizeFilter, let parsed = Int64(sizeValueText.trimmingCharacters(in: .whitespaces)) {
            sizeFilter = FileSizeFilter(op: sizeOperator, bytes: parsed * sizeUnit.multiplier)
        }

        let query = FileSearchQuery(
            rootURL: rootURL,
            namePattern: namePattern,
            isRegexName: isRegexName,
            contentQuery: contentQuery.isEmpty ? nil : contentQuery,
            contentEncoding: contentEncoding,
            isCaseSensitiveContent: isCaseSensitiveContent,
            sizeFilter: sizeFilter,
            dateFrom: useDateFrom ? dateFrom : nil,
            dateTo: useDateTo ? dateTo : nil,
            includeHidden: includeHidden,
            includeDirectories: true,
            onlyDirectories: onlyDirectories,
            onlyExecutable: onlyExecutable
        )

        isSearching = true
        let searchEngine = engine
        searchTask = Task { [weak self] in
            do {
                for try await item in searchEngine.search(query) {
                    guard !Task.isCancelled, let self else { return }
                    self.results.append(item)
                    if self.selectedResultID == nil {
                        self.selectedResultID = item.id
                    }
                }
                self?.isSearching = false
            } catch is CancellationError {
                self?.isSearching = false
            } catch {
                guard let self else { return }
                self.isSearching = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func stopSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
    }

    /// Переход к выбранному файлу в активной панели.
    public func revealSelected(in pane: FilePaneViewModel) {
        guard let id = selectedResultID,
              let item = results.first(where: { $0.id == id }),
              case .local(let url) = item.location else {
            return
        }
        let parentURL = url.deletingLastPathComponent()
        _ = pane.navigate(to: parentURL)
        pane.cursorID = item.id
    }

    /// Выгрузка найденных файлов на панель (`Feed to listbox`).
    public func feedResults(to pane: FilePaneViewModel) {
        let trimmedPattern = namePattern.trimmingCharacters(in: .whitespaces)
        let title = trimmedPattern.isEmpty ? L10n.t("common.search", "Поиск") : L10n.f("search.tab_title", "Поиск: %@", namePattern)
        pane.feedSearchResults(results, title: title)
    }
}
