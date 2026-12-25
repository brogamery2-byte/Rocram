import Foundation

public enum MemoryLevel: String, Codable, CaseIterable, Sendable {
    case normal
    case warning
    case critical
    case emergency

    public var displayName: String { rawValue.capitalized }
}

public enum MemoryPressureSignal: String, Sendable {
    case none
    case warning
    case critical
}

/// Raw memory readings. `availableBytes` comes from `os_proc_available_memory()`
/// and may change at any time.
public struct MemorySnapshot: Equatable, Sendable {
    public let footprintBytes: UInt64
    public let compressedBytes: UInt64
    public let availableBytes: UInt64
    public let physicalBytes: UInt64
    public let level: MemoryLevel
    public let capturedAt: Date

    public init(
        footprintBytes: UInt64,
        compressedBytes: UInt64,
        availableBytes: UInt64,
        physicalBytes: UInt64,
        level: MemoryLevel,
        capturedAt: Date = Date()
    ) {
        self.footprintBytes = footprintBytes
        self.compressedBytes = compressedBytes
        self.availableBytes = availableBytes
        self.physicalBytes = physicalBytes
        self.level = level
        self.capturedAt = capturedAt
    }

    /// Available memory as a fraction of physical RAM, 0 ... 1.
    public var availableFraction: Double {
        guard physicalBytes > 0 else { return 0 }
        return min(1.0, Double(availableBytes) / Double(physicalBytes))
    }
}

/// Pure rules for Memory+ levels and trim targets. See docs/memory-plus.md.
public enum MemoryPolicy {
    public static let warningFraction = 0.25
    public static let criticalFraction = 0.10
    public static let emergencyFraction = 0.05

    public static func level(
        availableBytes: UInt64,
        physicalBytes: UInt64,
        pressure: MemoryPressureSignal = .none,
        memoryWarning: Bool = false
    ) -> MemoryLevel {
        let fraction: Double
        if physicalBytes > 0 {
            fraction = Double(availableBytes) / Double(physicalBytes)
        } else {
            fraction = 1.0
        }

        if fraction <= emergencyFraction {
            return .emergency
        }
        if pressure == .critical || memoryWarning || fraction <= criticalFraction {
            return .critical
        }
        if pressure == .warning || fraction <= warningFraction {
            return .warning
        }
        return .normal
    }

    /// Fraction of each cache's budget that may stay after a trim.
    public static func trimFraction(for level: MemoryLevel) -> Double {
        switch level {
        case .normal: return 1.0
        case .warning: return 0.7
        case .critical: return 0.4
        case .emergency: return 0.1
        }
    }

    /// At critical and emergency levels, decoded image/icon caches are dropped.
    public static func dropsDecodedCaches(at level: MemoryLevel) -> Bool {
        level == .critical || level == .emergency
    }

    /// At emergency level, the log buffer is cut to the newest 500 entries.
    public static func logRetention(at level: MemoryLevel, normalCapacity: Int) -> Int {
        switch level {
        case .normal, .warning, .critical:
            return normalCapacity
        case .emergency:
            return min(normalCapacity, 500)
        }
    }

    /// One step down for thermal pressure: used when the device is `serious`
    /// or `critical` and the active profile allows stepping down.
    public static func steppedDownLevel(_ level: MemoryLevel) -> MemoryLevel {
        switch level {
        case .normal: return .warning
        case .warning: return .critical
        case .critical, .emergency: return .emergency
        }
    }
}
