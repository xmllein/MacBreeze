import Foundation

/// Cross-process menu bar layout preferences shared between MainApp and MenuBarAgent.
public struct MenuBarDisplaySettings: Codable, Sendable, Equatable {
    public var showCPU: Bool
    public var showMemory: Bool
    public var showNetworkSpeed: Bool
    public var showPrivacyIndicator: Bool
    public var compactMode: Bool

    public init(
        showCPU: Bool = true,
        showMemory: Bool = true,
        showNetworkSpeed: Bool = true,
        showPrivacyIndicator: Bool = true,
        compactMode: Bool = false
    ) {
        self.showCPU = showCPU
        self.showMemory = showMemory
        self.showNetworkSpeed = showNetworkSpeed
        self.showPrivacyIndicator = showPrivacyIndicator
        self.compactMode = compactMode
    }

    private enum CodingKeys: String, CodingKey {
        case showCPU, showMemory, showNetworkSpeed, showPrivacyIndicator, compactMode
    }

    /// A key missing from the stored JSON (saved by a version that did not have that setting
    /// yet) takes its default, so adding a setting never resets the ones the user already chose.
    public init(from decoder: Decoder) throws {
        let defaults = MenuBarDisplaySettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showCPU = try container.decodeIfPresent(Bool.self, forKey: .showCPU) ?? defaults.showCPU
        showMemory = try container.decodeIfPresent(Bool.self, forKey: .showMemory) ?? defaults.showMemory
        showNetworkSpeed = try container.decodeIfPresent(Bool.self, forKey: .showNetworkSpeed) ?? defaults.showNetworkSpeed
        showPrivacyIndicator = try container.decodeIfPresent(Bool.self, forKey: .showPrivacyIndicator) ?? defaults.showPrivacyIndicator
        compactMode = try container.decodeIfPresent(Bool.self, forKey: .compactMode) ?? defaults.compactMode
    }

    /// Computes the exact fixed width required in the macOS menu bar (prevents horizontal jitter
    /// and lets notch MacBook users reclaim space by hiding unused columns or enabling compact mode).
    public var estimatedStatusItemWidth: CGFloat {
        let metricWidth = metricColumnWidth
        let speedWidth = speedColumnWidth
        let dividerGap = Self.dividerGap

        var columns: [CGFloat] = []
        if showCPU { columns.append(metricWidth) }
        if showMemory { columns.append(metricWidth) }
        if showNetworkSpeed { columns.append(speedWidth) }

        guard !columns.isEmpty else {
            return 28 // Minimal icon fallback when all numeric indicators are hidden
        }

        let totalColumns = columns.reduce(0, +)
        let totalDividers = CGFloat(max(0, columns.count - 1)) * dividerGap
        return totalColumns + totalDividers + 4
    }

    // MARK: - Type and column sizes
    //
    // One place for the menu bar readout's sizes, so the status item and the preview in
    // Settings look the same. Larger, lighter figures read better in the menu bar than small
    // semibold ones.

    /// CPU and memory percentages.
    public var valuePointSize: CGFloat { compactMode ? 11 : 12 }
    /// The small "CPU" and "MEM" captions under the percentages (hidden in compact mode).
    public static let captionPointSize: CGFloat = 8
    /// Upload and download speeds, stacked.
    public var speedPointSize: CGFloat { compactMode ? 9 : 10 }

    /// Width of the CPU or memory column; fits "100%".
    public var metricColumnWidth: CGFloat { compactMode ? 31 : 38 }
    /// Width of the network column; fits "↑ 999 K/s".
    public var speedColumnWidth: CGFloat { compactMode ? 60 : 68 }
    /// Space taken by a divider between two columns.
    public static let dividerGap: CGFloat = 5

    public static let changedNotification = Notification.Name("com.macbreeze.menuBarSettingsChanged")
    private static let suiteName = "com.macbreeze.shared"
    private static let storageKey = "menu_bar_display_settings_v1"

    public static func load(suiteName: String? = nil) -> MenuBarDisplaySettings {
        let defaults = UserDefaults(suiteName: suiteName ?? Self.suiteName) ?? .standard
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(MenuBarDisplaySettings.self, from: data)
        else {
            return MenuBarDisplaySettings()
        }
        return decoded
    }

    public func save(suiteName: String? = nil, broadcast: Bool = true) {
        let defaults = UserDefaults(suiteName: suiteName ?? Self.suiteName) ?? .standard
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
        if broadcast {
            DistributedNotificationCenter.default().postNotificationName(
                Self.changedNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }
}

/// Non-invasive macOS system permission probes for the Preferences & Permissions Center.
public enum SystemPermissionChecker {
    /// Checks whether the current process has Full Disk Access (FDA) by testing read access
    /// to standard TCC-protected paths without modifying any files or spawning subprocesses.
    public static func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let probeDirs = [
            home + "/Library/Safari",
            home + "/Library/Mail",
            home + "/Library/Messages",
        ]
        for dir in probeDirs where fm.fileExists(atPath: dir) {
            if (try? fm.contentsOfDirectory(atPath: dir)) != nil {
                return true
            }
        }
        let tccPath = "/Library/Application Support/com.apple.TCC/TCC.db"
        if fm.fileExists(atPath: tccPath), fm.isReadableFile(atPath: tccPath) {
            return true
        }
        return false
    }

    public static let fullDiskAccessSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )
}
