import Darwin
import Foundation

public struct MemoryStats: Sendable, Equatable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let freeBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64

    public var usagePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100.0, max(0.0, (Double(usedBytes) / Double(totalBytes)) * 100.0))
    }
}

/// Samples macOS physical memory usage via Mach host_statistics64.
public struct MemoryMonitor: Sendable {
    public init() {}

    public func sample() -> MemoryStats {
        let total = ProcessInfo.processInfo.physicalMemory
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let pageBytes = UInt64(pageSize)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return MemoryStats(totalBytes: total, usedBytes: 0, freeBytes: total, wiredBytes: 0, compressedBytes: 0)
        }

        let active = UInt64(stats.active_count) * pageBytes
        let wired = UInt64(stats.wire_count) * pageBytes
        let compressed = UInt64(stats.compressor_page_count) * pageBytes

        // Lemon-aligned used memory: Active + Wired + Compressed (excludes reclaimable inactive pages)
        let used = min(total, active + wired + compressed)
        let free = total > used ? total - used : 0

        return MemoryStats(
            totalBytes: total,
            usedBytes: used,
            freeBytes: free,
            wiredBytes: wired,
            compressedBytes: compressed
        )
    }
}
