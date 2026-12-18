import CoreKit
import Foundation

public struct SystemMetricsSnapshot: Sendable, Equatable {
    public let cpuPercent: Double
    public let memory: MemoryStats
    public let network: NetworkSpeed
    public let uploadHistory: [Double]
    public let downloadHistory: [Double]
    public let disk: DiskStats
    public let sensors: HardwareSensorStats
    public let topProcesses: [ProcessMemoryEntry]

    public static let empty = SystemMetricsSnapshot(
        cpuPercent: 0,
        memory: MemoryStats(totalBytes: 1, usedBytes: 0, freeBytes: 1, wiredBytes: 0, compressedBytes: 0),
        network: NetworkSpeed(uploadBytesPerSec: 0, downloadBytesPerSec: 0),
        uploadHistory: Array(repeating: 0, count: 60),
        downloadHistory: Array(repeating: 0, count: 60),
        disk: DiskStats(totalBytes: 1, availableBytes: 1),
        sensors: HardwareSensorStats(cpuTemperatureCelsius: nil, fanSpeedRPM: 0),
        topProcesses: []
    )
}

/// Unified low-overhead sampler driven by MonitorModuleConfig.
/// Only queries heavy process lists, disk stats, and SMC sensors when `includeDetailed` is true (Popover open).
public final class SystemMetricsSampler: @unchecked Sendable {
    public var config: MonitorModuleConfig
    private let cpu = CPUMonitor()
    private let memory = MemoryMonitor()
    private let network = NetworkMonitor()
    private let disk = DiskMonitor()
    private let sensors = HardwareSensorMonitor()
    private let processes = ProcessMonitor()

    public init(config: MonitorModuleConfig = .default) {
        self.config = config
    }

    public func sample(includeDetailed: Bool) -> SystemMetricsSnapshot {
        let cpuPct = config.enableCPU ? cpu.sampleUsagePercent() : 0
        let mem = config.enableMemory
            ? memory.sample()
            : MemoryStats(totalBytes: 1, usedBytes: 0, freeBytes: 1, wiredBytes: 0, compressedBytes: 0)
        let net = config.enableNetwork
            ? network.sample()
            : (NetworkSpeed(uploadBytesPerSec: 0, downloadBytesPerSec: 0), Array(repeating: 0.0, count: 60), Array(repeating: 0.0, count: 60))

        let diskStats = (includeDetailed && config.enableDisk)
            ? disk.sampleRootVolume()
            : DiskStats(totalBytes: 1, availableBytes: 1)
        let sensorStats = (includeDetailed && config.enableSensors)
            ? sensors.sample()
            : HardwareSensorStats(cpuTemperatureCelsius: nil, fanSpeedRPM: 0)
        let topProcs = (includeDetailed && config.enableProcesses)
            ? processes.topMemoryProcesses(limit: 50)
            : []

        return SystemMetricsSnapshot(
            cpuPercent: cpuPct,
            memory: mem,
            network: net.0,
            uploadHistory: net.1,
            downloadHistory: net.2,
            disk: diskStats,
            sensors: sensorStats,
            topProcesses: topProcs
        )
    }

    /// Refreshes detailed-only fields (disk, sensors, topProcesses) while preserving CPU & network delta windows.
    public func sampleDetailedOnly(base: SystemMetricsSnapshot) -> SystemMetricsSnapshot {
        let diskStats = config.enableDisk
            ? disk.sampleRootVolume()
            : DiskStats(totalBytes: 1, availableBytes: 1)
        let sensorStats = config.enableSensors
            ? sensors.sample()
            : HardwareSensorStats(cpuTemperatureCelsius: nil, fanSpeedRPM: 0)
        let topProcs = config.enableProcesses
            ? processes.topMemoryProcesses(limit: 50)
            : []

        return SystemMetricsSnapshot(
            cpuPercent: base.cpuPercent,
            memory: base.memory,
            network: base.network,
            uploadHistory: base.uploadHistory,
            downloadHistory: base.downloadHistory,
            disk: diskStats,
            sensors: sensorStats,
            topProcesses: topProcs
        )
    }
}
