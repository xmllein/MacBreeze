import Darwin
import Foundation
import IOKit

public struct DiskStats: Sendable, Equatable {
    public let totalBytes: UInt64
    public let availableBytes: UInt64

    public var usedBytes: UInt64 {
        totalBytes > availableBytes ? totalBytes - availableBytes : 0
    }

    public var usagePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100.0, max(0.0, (Double(usedBytes) / Double(totalBytes)) * 100.0))
    }
}

public struct HardwareSensorStats: Sendable, Equatable {
    public let cpuTemperatureCelsius: Double?
    public let fanSpeedRPM: Int
}

public struct DiskMonitor: Sendable {
    public init() {}

    public func sampleRootVolume() -> DiskStats {
        let url = URL(fileURLWithPath: "/")
        if let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let total = values.volumeTotalCapacity,
           let avail = values.volumeAvailableCapacityForImportantUsage {
            return DiskStats(totalBytes: UInt64(max(0, total)), availableBytes: UInt64(max(0, avail)))
        }

        var st = statfs()
        guard statfs("/", &st) == 0 else {
            return DiskStats(totalBytes: 0, availableBytes: 0)
        }
        let blockSize = UInt64(st.f_bsize)
        let total = UInt64(st.f_blocks) * blockSize
        let avail = UInt64(st.f_bavail) * blockSize
        return DiskStats(totalBytes: total, availableBytes: avail)
    }
}

/// Lightweight SMC reader for CPU temperature and fan RPM.
/// Safely handles Apple Silicon Macs without fans (returns 0 RPM) and sandboxed environments.
public final class HardwareSensorMonitor: @unchecked Sendable {
    private var connection: io_connect_t = 0
    private var isOpen = false

    public init() {
        openSMC()
    }

    deinit {
        if isOpen {
            IOServiceClose(connection)
        }
    }

    public func sample() -> HardwareSensorStats {
        guard isOpen else {
            return HardwareSensorStats(cpuTemperatureCelsius: nil, fanSpeedRPM: 0)
        }

        // Common CPU proximity/die keys across Intel & Apple Silicon SMC
        let tempKeys = ["Tp09", "Tp0T", "Tp01", "Tp05", "TC0P", "TC0D", "TC0E"]
        var temp: Double?
        for key in tempKeys {
            if let val = readSMCFloat(key: key), val > 15.0 && val < 120.0 {
                temp = val
                break
            }
        }

        let fanRPM = Int(readSMCFloat(key: "F0Ac") ?? 0)
        return HardwareSensorStats(cpuTemperatureCelsius: temp, fanSpeedRPM: max(0, fanRPM))
    }

    private func openSMC() {
        let matching = IOServiceMatching("AppleSMC")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        isOpen = (result == kIOReturnSuccess)
    }

    // Minimal SMC struct matching AppleSMC kernel ABI (80 bytes)
    private struct SMCKeyData {
        struct Vers { var major: CUnsignedChar = 0; var minor: CUnsignedChar = 0; var build: CUnsignedChar = 0; var reserved: CUnsignedChar = 0; var release: CUnsignedShort = 0 }
        struct PLimitData { var version: UInt16 = 0; var length: UInt16 = 0; var cpuPLimit: UInt32 = 0; var gpuPLimit: UInt32 = 0; var memPLimit: UInt32 = 0 }
        struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0 }

        var key: UInt32 = 0
        var vers = Vers()
        var pLimitData = PLimitData()
        var keyInfo = KeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (
            0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,
            0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0
        )
    }

    private func fourCharCode(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in s.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    private func readSMCFloat(key: String) -> Double? {
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = fourCharCode(key)
        input.data8 = 9 // kSMCGetKeyInfo

        var outputSize = MemoryLayout<SMCKeyData>.stride
        let kr1 = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCKeyData>.stride, &output, &outputSize)
        guard kr1 == kIOReturnSuccess, output.keyInfo.dataSize > 0 else { return nil }

        input.keyInfo.dataSize = output.keyInfo.dataSize
        input.data8 = 5 // kSMCReadKey
        let dataType = output.keyInfo.dataType

        output = SMCKeyData()
        outputSize = MemoryLayout<SMCKeyData>.stride
        let kr2 = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCKeyData>.stride, &output, &outputSize)
        guard kr2 == kIOReturnSuccess else { return nil }

        let b0 = output.bytes.0
        let b1 = output.bytes.1
        let b2 = output.bytes.2
        let b3 = output.bytes.3

        if dataType == fourCharCode("flt ") {
            var bits: UInt32 = UInt32(b0) | (UInt32(b1) << 8) | (UInt32(b2) << 16) | (UInt32(b3) << 24)
            let value = withUnsafeBytes(of: &bits) { $0.load(as: Float.self) }
            return Double(value)
        } else if dataType == fourCharCode("sp78") {
            let raw = (Int16(b0) << 8) | Int16(b1)
            return Double(raw) / 256.0
        } else if dataType == fourCharCode("fpe2") {
            let raw = (UInt16(b0) << 8) | UInt16(b1)
            return Double(raw) / 4.0
        }
        return nil
    }
}
