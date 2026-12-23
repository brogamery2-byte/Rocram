import Foundation

/// Frame statistics for one emulation session. Values come from the engine's
/// present callback. When no session runs, no statistics exist.
public struct FrameStatistics: Equatable, Sendable {
    public let sampleCount: Int
    public let fps: Double
    public let averageFrameTimeMs: Double
    public let p95FrameTimeMs: Double
    public let worstFrameTimeMs: Double
    /// Frames whose time exceeded the frame budget for `targetFPS`.
    public let lateFrameCount: Int
    public let targetFPS: Int

    public init(
        sampleCount: Int,
        fps: Double,
        averageFrameTimeMs: Double,
        p95FrameTimeMs: Double,
        worstFrameTimeMs: Double,
        lateFrameCount: Int,
        targetFPS: Int
    ) {
        self.sampleCount = sampleCount
        self.fps = fps
        self.averageFrameTimeMs = averageFrameTimeMs
        self.p95FrameTimeMs = p95FrameTimeMs
        self.worstFrameTimeMs = worstFrameTimeMs
        self.lateFrameCount = lateFrameCount
        self.targetFPS = targetFPS
    }
}

/// Keeps the most recent frame durations and computes statistics over them.
public struct FrameTimeTracker: Sendable {
    public let capacity: Int
    public var targetFPS: Int
    private var samples: [Double] = []
    private var writeIndex = 0

    public init(capacity: Int = 240, targetFPS: Int = 40) {
        self.capacity = max(1, capacity)
        self.targetFPS = max(1, targetFPS)
    }

    public var sampleCount: Int { samples.count }

    /// Adds one frame duration in seconds. Values that are not finite or not
    /// positive are ignored, because they would corrupt the statistics.
    public mutating func record(frameDurationSeconds: Double) {
        guard frameDurationSeconds.isFinite, frameDurationSeconds > 0 else { return }
        if samples.count < capacity {
            samples.append(frameDurationSeconds)
        } else {
            samples[writeIndex] = frameDurationSeconds
            writeIndex = (writeIndex + 1) % capacity
        }
    }

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
        writeIndex = 0
    }

    public func snapshot() -> FrameStatistics? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        let total = samples.reduce(0, +)
        let mean = total / Double(samples.count)
        let p95Index = min(sorted.count - 1, Int((Double(sorted.count - 1) * 0.95).rounded(.down)))
        let budget = 1.0 / Double(targetFPS)
        let late = samples.reduce(0) { $0 + ($1 > budget ? 1 : 0) }
        return FrameStatistics(
            sampleCount: samples.count,
            fps: 1.0 / mean,
            averageFrameTimeMs: mean * 1000.0,
            p95FrameTimeMs: sorted[p95Index] * 1000.0,
            worstFrameTimeMs: sorted[sorted.count - 1] * 1000.0,
            lateFrameCount: late,
            targetFPS: targetFPS
        )
    }
}

/// Converts display-link timestamps into a refresh-rate estimate for the app's
/// own display link. This is not game FPS.
public struct DisplayRefreshTracker: Sendable {
    private var lastTimestamp: Double?
    private var intervals: [Double] = []
    private let capacity: Int

    public init(capacity: Int = 60) {
        self.capacity = max(1, capacity)
    }

    /// `timestamp` is in seconds (CADisplayLink.targetTimestamp or CACurrentMediaTime).
    public mutating func record(timestamp: Double) {
        defer { lastTimestamp = timestamp }
        guard let last = lastTimestamp, timestamp > last else { return }
        let delta = timestamp - last
        guard delta.isFinite, delta > 0, delta < 1 else { return }
        if intervals.count >= capacity {
            intervals.removeFirst(intervals.count - capacity + 1)
        }
        intervals.append(delta)
    }

    public func refreshRate() -> Double? {
        guard !intervals.isEmpty else { return nil }
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        guard mean > 0 else { return nil }
        return 1.0 / mean
    }

    public mutating func reset() {
        lastTimestamp = nil
        intervals.removeAll()
    }
}
