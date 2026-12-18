import Foundation

/// Plugin-style configuration for MonitorKit (inspired by exelban/stats's modular readers).
/// Users can disable unused sensors to further reduce background CPU and memory usage.
public struct MonitorModuleConfig: Sendable, Equatable {
    public var enableCPU: Bool
    public var enableMemory: Bool
    public var enableNetwork: Bool
    public var enableDisk: Bool
    public var enableSensors: Bool
    public var enableProcesses: Bool

    public init(
        enableCPU: Bool = true,
        enableMemory: Bool = true,
        enableNetwork: Bool = true,
        enableDisk: Bool = true,
        enableSensors: Bool = true,
        enableProcesses: Bool = true
    ) {
        self.enableCPU = enableCPU
        self.enableMemory = enableMemory
        self.enableNetwork = enableNetwork
        self.enableDisk = enableDisk
        self.enableSensors = enableSensors
        self.enableProcesses = enableProcesses
    }

    public static let `default` = MonitorModuleConfig()
}

/// Unified reader contract for pluggable hardware/system metric readers.
public protocol MetricReader: AnyObject, Sendable {
    associatedtype Output: Sendable
    var id: String { get }
    func read() -> Output
}
