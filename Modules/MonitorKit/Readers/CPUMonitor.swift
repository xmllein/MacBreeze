import Darwin
import Foundation

/// Lightweight CPU usage sampler using Mach host_processor_info (no subprocess spawning).
public final class CPUMonitor: @unchecked Sendable {
    private var prevUser: UInt64 = 0
    private var prevSystem: UInt64 = 0
    private var prevIdle: UInt64 = 0
    private var prevNice: UInt64 = 0
    private var initialized = false

    public init() {}

    /// Returns total CPU usage percentage in 0...100.
    public func sampleUsagePercent() -> Double {
        var cpuCount: natural_t = 0
        var cpuInfoPtr: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfoPtr,
            &numCPUInfo
        )
        guard result == KERN_SUCCESS, let cpuInfo = cpuInfoPtr else {
            return 0
        }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(cpuCount) {
            let base = i * stride
            user &+= UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            idle &+= UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_IDLE)]))
            nice &+= UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_NICE)]))
        }

        defer {
            prevUser = user
            prevSystem = system
            prevIdle = idle
            prevNice = nice
            initialized = true
        }

        guard initialized else { return 0 }

        let dUser = user &- prevUser
        let dSystem = system &- prevSystem
        let dIdle = idle &- prevIdle
        let dNice = nice &- prevNice
        let total = dUser &+ dSystem &+ dIdle &+ dNice
        guard total > 0 else { return 0 }

        let active = dUser &+ dSystem &+ dNice
        return min(100.0, max(0.0, (Double(active) / Double(total)) * 100.0))
    }
}
