import RocramCore
import Foundation
import Combine

/// View-facing state for the developer console. Reads from the thread-safe
/// `LogStore` and applies the active filter and minimum level.
@MainActor
final class DeveloperConsoleModel: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []
    @Published private(set) var totalCount = 0
    @Published private(set) var matchingCount = 0

    @Published var searchText = "" {
        didSet { refresh() }
    }
    @Published var selectedSeverities: Set<LogSeverity> = [] {
        didSet { refresh() }
    }
    @Published var selectedCategory: LogCategory? = nil {
        didSet { refresh() }
    }

    private let store: LogStore
    private var minimumLevel: LogSeverity
    private let displayLimit = 1500

    init(store: LogStore, minimumLevel: LogSeverity) {
        self.store = store
        self.minimumLevel = minimumLevel
        store.onChange = { [weak self] in
            DispatchQueue.main.async {
                Task { @MainActor in self?.refresh() }
            }
        }
        refresh()
    }

    func setMinimumLevel(_ level: LogSeverity) {
        minimumLevel = level
        refresh()
    }

    var activeFilter: LogFilter {
        var filter = LogFilter(
            searchText: searchText,
            severities: selectedSeverities,
            categories: selectedCategory.map { [$0] } ?? []
        )
        if !filter.severities.isEmpty {
            filter.severities = filter.severities.filter { $0 >= minimumLevel }
        }
        return filter
    }

    func refresh() {
        let filter = activeFilter
        let all = store.snapshot(filter: filter).filter { $0.severity >= minimumLevel }
        matchingCount = all.count
        totalCount = store.count
        if all.count > displayLimit {
            entries = Array(all.suffix(displayLimit))
        } else {
            entries = all
        }
    }

    func clear() {
        store.clear()
    }

    func copyText() -> String {
        store.exportReport(filter: activeFilter)
    }
}
