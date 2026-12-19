import AppKit
import Darwin
import Foundation
import IOKit
import IOKit.ps
import Metal

/// What this Mac is made of, for the hardware details page: model, macOS, chip, graphics,
/// displays, memory, the startup disk and the battery. Read once when the page opens; nothing
/// here changes from second to second except the battery charge.
public struct HardwareProfile: Sendable, Equatable {
    public struct Processor: Sendable, Equatable {
        /// For example "Apple M1 Max" or "Intel(R) Core(TM) i9-9980HK CPU @ 2.40GHz".
        public let name: String
        public let totalCores: Int
        /// Apple silicon only; nil on Intel Macs.
        public let performanceCores: Int?
        public let efficiencyCores: Int?
        public let threads: Int
    }

    public struct Graphics: Sendable, Equatable {
        public let name: String
        /// Apple silicon only.
        public let coreCount: Int?
    }

    public struct Display: Sendable, Equatable {
        public let name: String
        public let pixelWidth: Int
        public let pixelHeight: Int
        /// The size macOS lays things out at, which differs from the pixels on Retina displays.
        public let pointWidth: Int
        public let pointHeight: Int
        public let isMain: Bool
    }

    public struct Disk: Sendable, Equatable {
        public let volumeName: String
        public let totalBytes: UInt64
        public let availableBytes: UInt64
    }

    public struct Battery: Sendable, Equatable {
        /// Current charge, 0–100.
        public let chargePercent: Int?
        public let isCharging: Bool
        public let isOnACPower: Bool
        public let cycleCount: Int?
        /// Full-charge capacity as a share of the design capacity, 0–100 (can exceed 100 when new).
        public let healthPercent: Int?
    }

    /// For example "MacBook Pro (16-inch, 2021)", or "MacBook Pro" when only the family is known.
    public let modelName: String
    /// For example "MacBookPro18,2".
    public let modelIdentifier: String
    /// For example "macOS Sequoia 15.2" or "macOS 27.2.1".
    public let systemVersion: String
    /// For example "24C101".
    public let systemBuild: String
    public let processor: Processor
    public let graphics: [Graphics]
    public let displays: [Display]
    public let memoryBytes: UInt64
    public let disk: Disk
    /// Nil on Macs without a battery.
    public let battery: Battery?
}

public enum HardwareProfileReader {
    /// Reads the profile. Main actor because the display list comes from `NSScreen`.
    @MainActor
    public static func read() -> HardwareProfile {
        let identifier = sysctlString("hw.model") ?? "Mac"
        let modelName = deviceTreeProductName() ?? familyName(forModelIdentifier: identifier)

        return HardwareProfile(
            modelName: modelName,
            modelIdentifier: identifier,
            systemVersion: systemVersionText(ProcessInfo.processInfo.operatingSystemVersion),
            systemBuild: sysctlString("kern.osversion") ?? "",
            processor: readProcessor(),
            graphics: readGraphics(),
            displays: readDisplays(),
            memoryBytes: sysctlUInt64("hw.memsize") ?? ProcessInfo.processInfo.physicalMemory,
            disk: readDisk(),
            battery: readBattery()
        )
    }

    // MARK: - Pure helpers (unit tested)

    /// The product family for a model identifier, used when the exact marketing name is not
    /// available (Intel Macs). "MacBookPro16,1" → "MacBook Pro".
    public static func familyName(forModelIdentifier identifier: String) -> String {
        let families: [(prefix: String, name: String)] = [
            ("MacBookPro", "MacBook Pro"),
            ("MacBookAir", "MacBook Air"),
            ("MacBook", "MacBook"),
            ("Macmini", "Mac mini"),
            ("MacPro", "Mac Pro"),
            ("iMacPro", "iMac Pro"),
            ("iMac", "iMac"),
        ]
        for family in families where identifier.hasPrefix(family.prefix) {
            return family.name
        }
        return "Mac"
    }

    /// "macOS Sequoia 15.2" for releases with a known name, "macOS 27.2.1" otherwise.
    public static func systemVersionText(_ version: OperatingSystemVersion) -> String {
        var number = "\(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion > 0 {
            number += ".\(version.patchVersion)"
        }
        let names: [Int: String] = [
            13: "Ventura",
            14: "Sonoma",
            15: "Sequoia",
            26: "Tahoe",
        ]
        if let name = names[version.majorVersion] {
            return "macOS \(name) \(number)"
        }
        return "macOS \(number)"
    }

    /// Full-charge capacity as a share of design capacity, rounded; nil when either is unknown.
    public static func batteryHealthPercent(fullChargeCapacity: Int?, designCapacity: Int?) -> Int? {
        guard let full = fullChargeCapacity, let design = designCapacity, full > 0, design > 0 else {
            return nil
        }
        return Int((Double(full) / Double(design) * 100).rounded())
    }

    // MARK: - Readers

    private static func readProcessor() -> HardwareProfile.Processor {
        let name = sysctlString("machdep.cpu.brand_string") ?? "Unknown"
        let cores = sysctlInt("hw.physicalcpu") ?? ProcessInfo.processInfo.processorCount
        return HardwareProfile.Processor(
            name: name.trimmingCharacters(in: .whitespaces),
            totalCores: cores,
            performanceCores: sysctlInt("hw.perflevel0.physicalcpu"),
            efficiencyCores: sysctlInt("hw.perflevel1.physicalcpu"),
            threads: sysctlInt("hw.logicalcpu") ?? cores
        )
    }

    private static func readGraphics() -> [HardwareProfile.Graphics] {
        let coreCount = registryInt(serviceClass: "AGXAccelerator", key: "gpu-core-count")
        var seen = Set<String>()
        var result: [HardwareProfile.Graphics] = []
        for device in MTLCopyAllDevices() where seen.insert(device.name).inserted {
            result.append(HardwareProfile.Graphics(name: device.name, coreCount: coreCount))
        }
        return result
    }

    @MainActor
    private static func readDisplays() -> [HardwareProfile.Display] {
        let main = NSScreen.main
        return NSScreen.screens.map { screen in
            let scale = screen.backingScaleFactor
            let size = screen.frame.size
            return HardwareProfile.Display(
                name: screen.localizedName,
                pixelWidth: Int((size.width * scale).rounded()),
                pixelHeight: Int((size.height * scale).rounded()),
                pointWidth: Int(size.width.rounded()),
                pointHeight: Int(size.height.rounded()),
                isMain: screen == main
            )
        }
    }

    private static func readDisk() -> HardwareProfile.Disk {
        let stats = DiskMonitor().sampleRootVolume()
        let name = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeLocalizedNameKey]))?
            .volumeLocalizedName ?? "Macintosh HD"
        return HardwareProfile.Disk(volumeName: name, totalBytes: stats.totalBytes, availableBytes: stats.availableBytes)
    }

    private static func readBattery() -> HardwareProfile.Battery? {
        // Charge and power state from the power-source API, which reports percentages on
        // every Mac.
        var chargePercent: Int?
        var isCharging = false
        var isOnAC = false
        var hasBattery = false
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        {
            for source in sources {
                guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      description["Type"] as? String == "InternalBattery"
                else { continue }
                hasBattery = true
                if let current = description["Current Capacity"] as? Int,
                   let capacity = description["Max Capacity"] as? Int, capacity > 0
                {
                    chargePercent = Int((Double(current) / Double(capacity) * 100).rounded())
                }
                isCharging = description["Is Charging"] as? Bool ?? false
                isOnAC = description["Power Source State"] as? String == "AC Power"
            }
        }
        guard hasBattery else { return nil }

        // Cycles and wear from the battery controller.
        let props = registryProperties(serviceClass: "AppleSmartBattery") ?? [:]
        let cycles = props["CycleCount"] as? Int
        let design = props["DesignCapacity"] as? Int
        // Apple silicon reports MaxCapacity as a percentage and the mAh value as AppleRawMaxCapacity.
        let fullCharge = (props["AppleRawMaxCapacity"] as? Int) ?? (props["MaxCapacity"] as? Int)

        return HardwareProfile.Battery(
            chargePercent: chargePercent,
            isCharging: isCharging,
            isOnACPower: isOnAC,
            cycleCount: cycles,
            healthPercent: batteryHealthPercent(fullChargeCapacity: fullCharge, designCapacity: design)
        )
    }

    // MARK: - IORegistry

    /// The exact marketing name ("MacBook Pro (16-inch, 2021)"), which Apple silicon Macs
    /// keep in the device tree.
    private static func deviceTreeProductName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data
        else { return nil }
        let name = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private static func registryProperties(serviceClass: String) -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(serviceClass))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any]
        else { return nil }
        return dict
    }

    private static func registryInt(serviceClass: String, key: String) -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(serviceClass))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Int
    }

    // MARK: - sysctl

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let value = String(decoding: bytes, as: UTF8.self)
        return value.isEmpty ? nil : value
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }
}
