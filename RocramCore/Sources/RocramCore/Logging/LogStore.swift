import Foundation

public enum LogSeverity: String, Codable, CaseIterable, Sendable, Comparable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARNING"
    case error = "ERROR"
    case critical = "CRITICAL"

    public var rank: Int {
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warning: return 2
        case .error: return 3
        case .critical: return 4
        }
    }

    public static func < (lhs: LogSeverity, rhs: LogSeverity) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum LogCategory: String, Codable, CaseIterable, Sendable {
    case app
    case engine
    case jit
    case memory
    case performance
    case installation
    case input
    case network
    case compatibility
    case console

    public var displayName: String { rawValue.capitalized }
}

public struct LogEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let severity: LogSeverity
    public let category: LogCategory
    public let message: String
    public let metadata: [String: String]

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        severity: LogSeverity,
        category: LogCategory,
        message: String,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.severity = severity
        self.category = category
        self.message = message
        self.metadata = metadata
    }
}

public struct LogFilter: Equatable, Sendable {
    /// Case-insensitive search in message, category, and metadata values.
    public var searchText: String
    /// Empty means every severity.
    public var severities: Set<LogSeverity>
    /// Empty means every category.
    public var categories: Set<LogCategory>

    public init(
        searchText: String = "",
        severities: Set<LogSeverity> = [],
        categories: Set<LogCategory> = []
    ) {
        self.searchText = searchText
        self.severities = severities
        self.categories = categories
    }

    public func matches(_ entry: LogEntry) -> Bool {
        if !severities.isEmpty && !severities.contains(entry.severity) { return false }
        if !categories.isEmpty && !categories.contains(entry.category) { return false }
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return true }
        if entry.message.localizedCaseInsensitiveContains(needle) { return true }
        if entry.category.rawValue.localizedCaseInsensitiveContains(needle) { return true }
        if entry.severity.rawValue.localizedCaseInsensitiveContains(needle) { return true }
        for (key, value) in entry.metadata {
            if key.localizedCaseInsensitiveContains(needle) || value.localizedCaseInsensitiveContains(needle) {
                return true
            }
        }
        return false
    }
}

/// Thread-safe in-memory log store with a bounded size.
/// Oldest entries are dropped first when the limit is reached.
public final class LogStore {
    private let lock = NSLock()
    private var buffer: [LogEntry] = []
    private var maxEntries: Int

    /// Called after entries are added or the store is cleared.
    /// The callback runs on an arbitrary thread and must not block.
    public var onChange: (() -> Void)?

    public init(maxEntries: Int = 5000) {
        self.maxEntries = min(max(maxEntries, 200), 50_000)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return buffer.count
    }

    public var capacity: Int {
        lock.lock()
        defer { lock.unlock() }
        return maxEntries
    }

    public func setMaxEntries(_ newValue: Int) {
        let clamped = min(max(newValue, 200), 50_000)
        lock.lock()
        maxEntries = clamped
        if buffer.count > clamped {
            buffer.removeFirst(buffer.count - clamped)
        }
        lock.unlock()
        onChange?()
    }

    @discardableResult
    public func add(
        severity: LogSeverity,
        category: LogCategory,
        message: String,
        metadata: [String: String] = [:],
        timestamp: Date = Date()
    ) -> LogEntry {
        let entry = LogEntry(
            timestamp: timestamp,
            severity: severity,
            category: category,
            message: message,
            metadata: metadata
        )
        append(entry)
        return entry
    }

    public func append(_ entry: LogEntry) {
        lock.lock()
        buffer.append(entry)
        if buffer.count > maxEntries {
            buffer.removeFirst(buffer.count - maxEntries)
        }
        lock.unlock()
        onChange?()
    }

    public func snapshot(filter: LogFilter = LogFilter()) -> [LogEntry] {
        lock.lock()
        let copy = buffer
        lock.unlock()
        return copy.filter { filter.matches($0) }
    }

    @discardableResult
    public func clear() -> Int {
        lock.lock()
        let removed = buffer.count
        buffer.removeAll()
        lock.unlock()
        onChange?()
        return removed
    }

    /// Keeps only the newest `keep` entries. Returns the number removed.
    @discardableResult
    public func trim(keepingNewest keep: Int) -> Int {
        lock.lock()
        let keepCount = max(0, keep)
        let removed = max(0, buffer.count - keepCount)
        if removed > 0 {
            buffer.removeFirst(removed)
        }
        lock.unlock()
        if removed > 0 { onChange?() }
        return removed
    }

    /// Text export used by "Copy diagnostics" and "Export report".
    public func exportReport(
        filter: LogFilter = LogFilter(),
        context: [String: String] = [:],
        generatedAt: Date = Date()
    ) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let entries = snapshot(filter: filter)

        var lines: [String] = []
        lines.append("Rocram diagnostic report")
        lines.append("Generated: \(formatter.string(from: generatedAt))")
        lines.append("Entries: \(entries.count)")
        for key in context.keys.sorted() {
            lines.append("\(key): \(context[key] ?? "")")
        }
        lines.append(String(repeating: "-", count: 60))
        for entry in entries {
            var line = "\(formatter.string(from: entry.timestamp)) [\(entry.severity.rawValue)] [\(entry.category.rawValue)] \(entry.message)"
            if !entry.metadata.isEmpty {
                let pairs = entry.metadata.keys.sorted().map { "\($0)=\(entry.metadata[$0] ?? "")" }
                line += " {" + pairs.joined(separator: ", ") + "}"
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}

/// Convenience logging API so managers do not repeat the category.
public struct CategoryLogger {
    public let store: LogStore
    public let category: LogCategory

    public init(store: LogStore, category: LogCategory) {
        self.store = store
        self.category = category
    }

    public func debug(_ message: String, _ metadata: [String: String] = [:]) {
        store.add(severity: .debug, category: category, message: message, metadata: metadata)
    }

    public func info(_ message: String, _ metadata: [String: String] = [:]) {
        store.add(severity: .info, category: category, message: message, metadata: metadata)
    }

    public func warning(_ message: String, _ metadata: [String: String] = [:]) {
        store.add(severity: .warning, category: category, message: message, metadata: metadata)
    }

    public func error(_ message: String, _ metadata: [String: String] = [:]) {
        store.add(severity: .error, category: category, message: message, metadata: metadata)
    }

    public func critical(_ message: String, _ metadata: [String: String] = [:]) {
        store.add(severity: .critical, category: category, message: message, metadata: metadata)
    }
}
