import Foundation

public enum ByteFormatter {
    /// Formats byte counts using macOS decimal (base-1000) units for disks & files (Finder style).
    public static func formatBytes(_ bytes: UInt64) -> String {
        format(bytes, base: 1000.0)
    }

    /// Formats RAM & process memory using macOS binary (base-1024) units (Activity Monitor style).
    public static func formatMemoryBytes(_ bytes: UInt64) -> String {
        format(bytes, base: 1024.0)
    }

    private static func format(_ bytes: UInt64, base: Double) -> String {
        let kb = base
        let mb = kb * base
        let gb = mb * base
        let val = Double(bytes)

        if val >= gb {
            return String(format: "%.2f GB", val / gb)
        } else if val >= mb {
            return String(format: "%.0f MB", val / mb)
        } else if val >= kb {
            return String(format: "%.1f KB", val / kb)
        } else {
            return "\(bytes) B"
        }
    }

    public static func formatSpeed(_ bytesPerSec: Double) -> String {
        let kb = 1000.0
        let mb = kb * 1000.0
        if bytesPerSec >= mb {
            return String(format: "%.1f M/s", bytesPerSec / mb)
        } else if bytesPerSec >= kb {
            return String(format: "%.1f K/s", bytesPerSec / kb)
        } else {
            return String(format: "%.0f B/s", max(0, bytesPerSec))
        }
    }

    /// Returns the actual macOS boot volume name (e.g. "Macintosh HD" or custom renamed volume).
    public static var rootVolumeName: String {
        let url = URL(fileURLWithPath: "/")
        if let name = try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName, !name.isEmpty {
            return name
        }
        return "Macintosh HD"
    }

    /// Compact speed string designed for fixed-width menu bar columns (e.g. "232 K/s", "8.7 K/s", "1.2 M/s").
    public static func formatCompactSpeed(_ bytesPerSec: Double) -> String {
        let clamped = max(0, bytesPerSec)
        let kb = 1000.0
        let mb = kb * 1000.0
        let gb = mb * 1000.0

        if clamped >= gb {
            let v = clamped / gb
            return v >= 10 ? String(format: "%.0f G/s", v) : String(format: "%.1f G/s", v)
        } else if clamped >= mb {
            let v = clamped / mb
            return v >= 100 ? String(format: "%.0f M/s", v) : String(format: "%.1f M/s", v)
        } else if clamped >= kb {
            let v = clamped / kb
            return v >= 100 ? String(format: "%.0f K/s", v) : String(format: "%.1f K/s", v)
        } else {
            return String(format: "%.0f B/s", clamped)
        }
    }
}
