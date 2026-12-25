import Foundation

/// Storage used by `SettingsStore`. Implementations must be safe to call from any thread.
public protocol SettingsPersistence {
    func load() throws -> Data?
    func save(_ data: Data) throws
}

/// JSON file persistence. Writes are atomic.
public final class FileSettingsPersistence: SettingsPersistence {
    public let url: URL
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    public func save(_ data: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

/// In-memory persistence for tests and previews.
public final class MemorySettingsPersistence: SettingsPersistence {
    private let lock = NSLock()
    private var data: Data?

    public init(data: Data? = nil) {
        self.data = data
    }

    public func load() throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return data
    }

    public func save(_ data: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        self.data = data
    }
}

public enum SettingsStoreError: Error, LocalizedError, Equatable {
    case saveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .saveFailed(let reason): return "Could not save settings: \(reason)"
        }
    }
}

/// Holds the current settings and persists every change as JSON.
/// A corrupt or missing file falls back to defaults; the caller can read
/// `lastLoadIssue` to log why.
public final class SettingsStore {
    private let persistence: SettingsPersistence
    private let queue = DispatchQueue(label: "app.rocram.settings")
    private var _settings: RocramSettings

    /// Called after a change or reset. Not called for the initial load.
    public var onChange: ((RocramSettings) -> Void)?
    /// True when the stored file could not be decoded and defaults were used.
    public private(set) var usedDefaultFallback = false

    public var settings: RocramSettings {
        queue.sync { _settings }
    }

    public init(persistence: SettingsPersistence) {
        self.persistence = persistence
        var loaded = RocramSettings()
        do {
            if let data = try persistence.load() {
                let decoded = try JSONDecoder().decode(RocramSettings.self, from: data)
                loaded = decoded
                loaded.sanitize()
            }
        } catch {
            loaded = RocramSettings()
            usedDefaultFallback = true
        }
        _settings = loaded
    }

    @discardableResult
    public func update(_ mutate: (inout RocramSettings) -> Void) -> Result<RocramSettings, SettingsStoreError> {
        var (updated, snapshot) = queue.sync { () -> (RocramSettings, RocramSettings) in
            var copy = _settings
            mutate(&copy)
            copy.sanitize()
            _settings = copy
            return (copy, copy)
        }
        updated = snapshot
        let result: Result<RocramSettings, SettingsStoreError>
        do {
            let data = try JSONEncoder().encode(updated)
            try persistence.save(data)
            result = .success(updated)
        } catch {
            result = .failure(.saveFailed(error.localizedDescription))
        }
        onChange?(updated)
        return result
    }

    public func resetToDefaults() {
        update { settings in
            settings = RocramSettings()
        }
    }
}
