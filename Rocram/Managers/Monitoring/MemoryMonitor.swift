import RocramCore
import Foundation
import UIKit
import Darwin
import Combine

/// Reads memory numbers from the kernel and turns them into Memory+ levels.
/// Nothing here changes the amount of RAM.
@MainActor
final class MemoryMonitor: ObservableObject {
    @Published private(set) var snapshot: MemorySnapshot?
    @Published private(set) var lastPressure: MemoryPressureSignal = .none
    @Published private(set) var memoryWarningCount = 0
    /// True when `os_proc_available_memory()` returned a value.
    @Published private(set) var availableMemoryIsAuthoritative = true

    /// Called when the computed level changes or on every emergency sample.
    var onLevelChange: ((MemoryLevel, MemorySnapshot) -> Void)?

    private let physicalBytes = ProcessInfo.processInfo.physicalMemory
    private var timer: Timer?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var observers: [NSObjectProtocol] = []
    private var warningPending = false
    private var lastLevel: MemoryLevel?

    private static let availableMemoryFunction: (@convention(c) () -> UInt)? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "os_proc_available_memory") else {
            return nil
        }
        return unsafeBitCast(symbol, to: (@convention(c) () -> UInt).self)
    }()

    init() {
        start()
    }

    deinit {
        timer?.invalidate()
        pressureSource?.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func start() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.handlePressureEvent() }
        }
        source.activate()
        pressureSource = source

        let warningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.warningPending = true
                self?.memoryWarningCount += 1
                self?.sample()
            }
        }
        observers.append(warningObserver)

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        sample()
    }

    private func handlePressureEvent() {
        guard let source = pressureSource else { return }
        if source.data.contains(.critical) {
            lastPressure = .critical
            sample()
            lastPressure = .none
        } else if source.data.contains(.warning) {
            lastPressure = .warning
            sample()
            lastPressure = .none
        }
    }

    /// Reads task_vm_info and available memory, computes the level, publishes.
    func sample() {
        let footprint = Self.footprintBytes()
        let compressed = Self.compressedBytes()
        var available: UInt64
        if let function = Self.availableMemoryFunction {
            available = UInt64(function())
            availableMemoryIsAuthoritative = available > 0
            if available == 0 {
                // Apple: zero means the process cannot allocate more memory.
                available = 0
            }
        } else {
            availableMemoryIsAuthoritative = false
            available = physicalBytes > footprint ? physicalBytes - footprint : 0
        }

        let level = MemoryPolicy.level(
            availableBytes: available,
            physicalBytes: physicalBytes,
            pressure: lastPressure,
            memoryWarning: warningPending
        )
        warningPending = false

        let snapshot = MemorySnapshot(
            footprintBytes: footprint,
            compressedBytes: compressed,
            availableBytes: available,
            physicalBytes: physicalBytes,
            level: level
        )
        self.snapshot = snapshot

        if level != lastLevel || level == .emergency {
            lastLevel = level
            onLevelChange?(level, snapshot)
        }
    }

    private static func taskVMInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? info : nil
    }

    static func footprintBytes() -> UInt64 {
        taskVMInfo().map { UInt64($0.phys_footprint) } ?? 0
    }

    static func compressedBytes() -> UInt64 {
        taskVMInfo().map { UInt64($0.compressed) } ?? 0
    }
}
