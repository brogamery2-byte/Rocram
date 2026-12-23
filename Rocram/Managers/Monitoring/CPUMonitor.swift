import RocramCore
import Foundation
import Darwin

struct CPUSample: Equatable {
    /// CPU time used by this app's threads as a percentage of one core.
    /// Values above 100 mean more than one core was busy.
    let percentOfOneCore: Double
    /// The same load divided by the number of active cores.
    let percentOfAllCores: Double
    let threadCount: Int
    let sampledAt: Date
}

/// Measures CPU time used by Rocram's own threads with `thread_info`.
/// This is not system-wide CPU usage.
final class CPUMonitor {
    private let coreCount = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
    private var lastCPUTime: Double?
    private var lastWallTime: TimeInterval?

    func reset() {
        lastCPUTime = nil
        lastWallTime = nil
    }

    func sample(now: Date = Date()) -> CPUSample? {
        guard let (totalCPUTime, threadCount) = Self.totalThreadCPUTime() else { return nil }
        let wall = now.timeIntervalSince1970

        defer {
            lastCPUTime = totalCPUTime
            lastWallTime = wall
        }
        guard let lastCPUTime, let lastWallTime, wall > lastWallTime else {
            return CPUSample(percentOfOneCore: 0, percentOfAllCores: 0, threadCount: threadCount, sampledAt: now)
        }
        let cpuDelta = max(0, totalCPUTime - lastCPUTime)
        let wallDelta = wall - lastWallTime
        let percent = wallDelta > 0 ? (cpuDelta / wallDelta) * 100.0 : 0
        return CPUSample(
            percentOfOneCore: percent,
            percentOfAllCores: percent / coreCount,
            threadCount: threadCount,
            sampledAt: now
        )
    }

    private static func totalThreadCPUTime() -> (seconds: Double, threadCount: Int)? {
        var threadList: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threadList, &threadCount) == KERN_SUCCESS,
              let threads = threadList else {
            return nil
        }
        defer {
            for index in 0..<Int(threadCount) {
                mach_port_deallocate(mach_task_self_, threads[index])
            }
            let size = vm_size_t(threadCount) * vm_size_t(MemoryLayout<thread_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threads), size)
        }

        var total: Double = 0
        for index in 0..<Int(threadCount) {
            var info = thread_basic_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                    thread_info(threads[index], thread_flavor_t(THREAD_BASIC_INFO), rebound, &count)
                }
            }
            guard result == KERN_SUCCESS else { continue }
            total += Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1_000_000.0
            total += Double(info.system_time.seconds) + Double(info.system_time.microseconds) / 1_000_000.0
        }
        return (total, Int(threadCount))
    }
}
