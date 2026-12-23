import RocramCore
import Foundation
import UIKit
import QuartzCore
import Combine

/// Live performance readings. Sources:
/// - CPU: this process's threads (CPUMonitor)
/// - Thermal: ProcessInfo.thermalState
/// - Display refresh: CADisplayLink timestamps of the app's own UI
/// - Session FPS: engine frame callbacks only; "—" when no session runs
@MainActor
final class PerformanceMonitor: ObservableObject {
    @Published private(set) var cpu: CPUSample?
    @Published private(set) var thermalState: ProcessInfo.ThermalState
    @Published private(set) var displayRefreshRate: Double?
    @Published private(set) var frameStatistics: FrameStatistics?
    @Published private(set) var isSessionActive = false
    @Published private(set) var lastThermalChange: Date?

    /// Called when the thermal state changes to `serious` or `critical`.
    var onThermalPressure: ((ProcessInfo.ThermalState) -> Void)?

    private let cpuMonitor = CPUMonitor()
    private let log: CategoryLogger
    private var cpuTimer: Timer?
    private var thermalObserver: NSObjectProtocol?
    private var refreshTracker = DisplayRefreshTracker()
    private var frameTracker = FrameTimeTracker(capacity: 240, targetFPS: 40)
    private var lastFrameTimestamp: TimeInterval?
    private var framesSincePublish = 0

    private let displayLinkProxy = DisplayLinkProxy()
    private var displayLink: CADisplayLink?

    init(log: CategoryLogger) {
        self.log = log
        self.thermalState = ProcessInfo.processInfo.thermalState

        displayLinkProxy.owner = self
        let link = CADisplayLink(target: displayLinkProxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleThermalChange() }
        }

        cpuTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleCPU() }
        }
        sampleCPU()
    }

    deinit {
        cpuTimer?.invalidate()
        displayLink?.invalidate()
        if let thermalObserver {
            NotificationCenter.default.removeObserver(thermalObserver)
        }
    }

    private func sampleCPU() {
        cpu = cpuMonitor.sample()
    }

    private func handleThermalChange() {
        let newState = ProcessInfo.processInfo.thermalState
        guard newState != thermalState else { return }
        let previous = thermalState
        thermalState = newState
        lastThermalChange = Date()
        let name = Self.name(for: newState)
        if newState == .serious || newState == .critical {
            log.warning("Thermal state changed", ["from": Self.name(for: previous), "to": name])
            onThermalPressure?(newState)
        } else {
            log.info("Thermal state changed", ["from": Self.name(for: previous), "to": name])
        }
    }

    static func name(for state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    // MARK: Display link (app refresh, not game FPS)

    fileprivate func handleDisplayTick(timestamp: CFTimeInterval) {
        refreshTracker.record(timestamp: timestamp)
        displayRefreshRate = refreshTracker.refreshRate()
    }

    // MARK: Session frames (from the engine)

    /// Starts frame statistics for an engine session.
    func beginSession(targetFPS: Int) {
        frameTracker = FrameTimeTracker(capacity: 240, targetFPS: max(1, targetFPS))
        lastFrameTimestamp = nil
        framesSincePublish = 0
        frameStatistics = nil
        isSessionActive = true
    }

    func endSession() {
        isSessionActive = false
        frameStatistics = nil
        lastFrameTimestamp = nil
        frameTracker.reset()
    }

    /// Called by the engine for every presented frame. `timestamp` is a
    /// monotonic time in seconds (for example CACurrentMediaTime).
    func recordEngineFrame(timestamp: TimeInterval) {
        guard isSessionActive else { return }
        if let last = lastFrameTimestamp, timestamp > last {
            frameTracker.record(frameDurationSeconds: timestamp - last)
        }
        lastFrameTimestamp = timestamp
        framesSincePublish += 1
        if framesSincePublish >= 15 {
            framesSincePublish = 0
            frameStatistics = frameTracker.snapshot()
        }
    }
}

/// CADisplayLink retains its target; the proxy keeps a weak reference to the
/// monitor so there is no retain cycle.
@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: PerformanceMonitor?

    @objc func tick(_ link: CADisplayLink) {
        owner?.handleDisplayTick(timestamp: link.timestamp)
    }
}
