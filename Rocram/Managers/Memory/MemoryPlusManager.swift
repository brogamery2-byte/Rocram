import RocramCore
import Foundation
import Combine

// MARK: - Caches

struct CacheTrimResult: Identifiable, Equatable {
    let id = UUID()
    let cacheName: String
    let bytesBefore: Int
    let bytesAfter: Int
    var bytesFreed: Int { max(0, bytesBefore - bytesAfter) }
}

/// A cache that Memory+ can shrink. `trim(toFraction:)` keeps at most the given
/// fraction of the cache's current content and returns the bytes freed (estimated).
@MainActor
protocol TrimmableCache: AnyObject {
    var name: String { get }
    func bytesUsed() -> Int
    @discardableResult
    func trim(toFraction: Double) -> Int
}

/// The Developer Console log buffer. Each entry is counted as 256 bytes.
@MainActor
final class LogBufferCache: TrimmableCache {
    let name = "Log buffer"
    private let store: LogStore
    private let estimatedBytesPerEntry = 256

    init(store: LogStore) {
        self.store = store
    }

    func bytesUsed() -> Int {
        store.count * estimatedBytesPerEntry
    }

    @discardableResult
    func trim(toFraction: Double) -> Int {
        let before = bytesUsed()
        let current = store.count
        let target = max(0, Int(Double(current) * min(max(toFraction, 0), 1)))
        store.trim(keepingNewest: target)
        return max(0, before - bytesUsed())
    }
}

/// Manifests downloaded for the version browser. Small, but kept in memory so
/// repeated views do not hit the network.
@MainActor
final class ManifestMemoryCache: TrimmableCache {
    let name = "Roblox manifests"
    private var entries: [(key: String, manifest: PackageManifest)] = []
    private let estimatedOverheadPerEntry = 2_048
    private let maxEntries = 24

    func store(_ manifest: PackageManifest, for key: String) {
        entries.removeAll { $0.key == key }
        entries.append((key, manifest))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    func manifest(for key: String) -> PackageManifest? {
        entries.first { $0.key == key }?.manifest
    }

    func removeAll() {
        entries.removeAll()
    }

    func bytesUsed() -> Int {
        entries.reduce(0) { total, entry in
            total + estimatedOverheadPerEntry + entry.manifest.packages.count * 180
        }
    }

    @discardableResult
    func trim(toFraction: Double) -> Int {
        let before = bytesUsed()
        let keep = max(0, Int(Double(entries.count) * min(max(toFraction, 0), 1)))
        if entries.count > keep {
            entries.removeFirst(entries.count - keep)
        }
        return max(0, before - bytesUsed())
    }
}

// MARK: - Coordinator

@MainActor
final class CacheCoordinator {
    private var caches: [TrimmableCache] = []

    func register(_ cache: TrimmableCache) {
        guard !caches.contains(where: { $0 === cache }) else { return }
        caches.append(cache)
    }

    func snapshot() -> [(name: String, bytes: Int)] {
        caches.map { ($0.name, $0.bytesUsed()) }
    }

    func trim(toFraction fraction: Double) -> [CacheTrimResult] {
        caches.map { cache in
            let before = cache.bytesUsed()
            _ = cache.trim(toFraction: fraction)
            let after = cache.bytesUsed()
            return CacheTrimResult(cacheName: cache.name, bytesBefore: before, bytesAfter: after)
        }
    }
}

// MARK: - Memory+

/// Optional memory management. Memory+ lowers Rocram's footprint and reacts to
/// memory pressure before iOS terminates the app. It does not add RAM and does
/// not bypass jetsam. See docs/memory-plus.md.
@MainActor
final class MemoryPlusManager: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var level: MemoryLevel = .normal
    @Published private(set) var lastTrims: [CacheTrimResult] = []
    @Published private(set) var lastAction: String?
    @Published private(set) var lastActionDate: Date?
    @Published private(set) var totalFreedBytes: Int = 0
    @Published private(set) var trimCount = 0

    let coordinator: CacheCoordinator
    private let log: CategoryLogger

    init(coordinator: CacheCoordinator, log: CategoryLogger) {
        self.coordinator = coordinator
        self.log = log
    }

    func configure(enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        log.info("Memory+ \(enabled ? "enabled" : "disabled")")
        lastAction = enabled ? "Memory+ enabled" : "Memory+ disabled"
        lastActionDate = Date()
    }

    func cacheSnapshot() -> [(name: String, bytes: Int)] {
        coordinator.snapshot()
    }

    /// Called by AppModel when MemoryMonitor reports a new level.
    func handle(level newLevel: MemoryLevel, snapshot: MemorySnapshot) {
        level = newLevel
        guard isEnabled else { return }
        guard newLevel != .normal else { return }
        performTrim(for: newLevel, reason: "memory level \(newLevel.rawValue)", snapshot: snapshot)
    }

    /// Manual trim from the Memory+ screen.
    func trimNow() {
        let current = level == .normal ? .warning : level
        performTrim(for: current, reason: "manual trim")
    }

    private func performTrim(for targetLevel: MemoryLevel, reason: String, snapshot: MemorySnapshot? = nil) {
        let fraction = MemoryPolicy.trimFraction(for: targetLevel)
        let results = coordinator.trim(toFraction: fraction)
        let freed = results.reduce(0) { $0 + $1.bytesFreed }

        if MemoryPolicy.dropsDecodedCaches(at: targetLevel) {
            URLCache.shared.removeAllCachedResponses()
        }
        lastTrims = results
        totalFreedBytes += freed
        trimCount += 1
        lastActionDate = Date()
        lastAction = "Trimmed caches to \(Int(fraction * 100))% (\(reason))"

        var metadata: [String: String] = [
            "level": targetLevel.rawValue,
            "keepFraction": String(format: "%.2f", fraction),
            "freedBytes": String(freed)
        ]
        if let snapshot {
            metadata["footprintMB"] = String(format: "%.1f", Double(snapshot.footprintBytes) / 1_048_576.0)
            metadata["availableMB"] = String(format: "%.1f", Double(snapshot.availableBytes) / 1_048_576.0)
        }
        for result in results where result.bytesBefore > 0 {
            metadata[result.cacheName] = "\(result.bytesBefore)->\(result.bytesAfter) bytes"
        }
        log.info("Memory+ trim", metadata)
    }
}
