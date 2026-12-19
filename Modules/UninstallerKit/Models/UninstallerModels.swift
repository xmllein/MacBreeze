import CoreKit
import Foundation

public enum LeftoverKind: String, Sendable, CaseIterable, Hashable {
    case applicationSupport
    case caches
    case preferences
    case containers
    case groupContainers
    case savedState
    case logs
    case launchAgents
    case httpStorages
    case webKit
    case cookies
    case applicationScripts
    case other

    public var displayName: String {
        switch self {
        case .applicationSupport: return String(localized: "应用支持数据")
        case .caches: return String(localized: "应用缓存")
        case .preferences: return String(localized: "偏好设置")
        case .containers: return String(localized: "沙盒容器")
        case .groupContainers: return String(localized: "共享容器")
        case .savedState: return String(localized: "窗口状态")
        case .logs: return String(localized: "运行日志")
        case .launchAgents: return String(localized: "后台启动代理")
        case .httpStorages: return String(localized: "网络存储")
        case .webKit: return String(localized: "WebKit 缓存")
        case .cookies: return "Cookies"
        case .applicationScripts: return String(localized: "应用脚本")
        case .other: return String(localized: "其他残留")
        }
    }

    public var iconName: String {
        switch self {
        case .applicationSupport: return "folder.fill"
        case .caches: return "archivebox.fill"
        case .preferences: return "slider.horizontal.3"
        case .containers, .groupContainers: return "shippingbox.fill"
        case .savedState: return "macwindow"
        case .logs: return "doc.text.fill"
        case .launchAgents: return "power.circle.fill"
        case .httpStorages, .webKit, .cookies: return "globe"
        case .applicationScripts: return "applescript.fill"
        case .other: return "doc.fill"
        }
    }
}

public struct AppLeftoverItem: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let path: String
    public let name: String
    public let kind: LeftoverKind
    public let sizeBytes: UInt64
    public let requiresPrivileged: Bool
    public var isSelected: Bool

    public init(
        path: String,
        name: String? = nil,
        kind: LeftoverKind,
        sizeBytes: UInt64,
        requiresPrivileged: Bool = false,
        isSelected: Bool? = nil
    ) {
        self.id = path
        self.path = path
        self.name = name ?? (path as NSString).lastPathComponent
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.requiresPrivileged = requiresPrivileged
        self.isSelected = isSelected ?? !requiresPrivileged
    }
}

public struct InstalledApp: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let bundleIdentifier: String?
    public let version: String?
    public let bundlePath: String
    public let bundleSizeBytes: UInt64
    public let isRunning: Bool
    public let lastModifiedDate: Date?
    /// When the app was last opened, as macOS records it (Spotlight `kMDItemLastUsedDate`).
    /// nil when it has never been opened since it was installed, or when Spotlight does not know.
    public let lastUsedDate: Date?
    /// When the app was put in its folder, i.e. installed or last replaced by an update
    /// (Spotlight `kMDItemDateAdded`).
    public let dateAdded: Date?

    public init(
        name: String,
        bundleIdentifier: String?,
        version: String?,
        bundlePath: String,
        bundleSizeBytes: UInt64,
        isRunning: Bool = false,
        lastModifiedDate: Date? = nil,
        lastUsedDate: Date? = nil,
        dateAdded: Date? = nil
    ) {
        self.id = bundlePath
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.bundlePath = bundlePath
        self.bundleSizeBytes = bundleSizeBytes
        self.isRunning = isRunning
        self.lastModifiedDate = lastModifiedDate
        self.lastUsedDate = lastUsedDate
        self.dateAdded = dateAdded
    }

    /// A copy with `bundleSizeBytes` set, for sizes measured after the app was listed.
    public func withBundleSize(_ bytes: UInt64) -> InstalledApp {
        InstalledApp(
            name: name,
            bundleIdentifier: bundleIdentifier,
            version: version,
            bundlePath: bundlePath,
            bundleSizeBytes: bytes,
            isRunning: isRunning,
            lastModifiedDate: lastModifiedDate,
            lastUsedDate: lastUsedDate,
            dateAdded: dateAdded
        )
    }
}

/// How much an installed app is actually used, judged from the dates macOS keeps.
public enum AppUsageStatus: Sendable, Equatable, Hashable {
    /// Installed at least `AppUsageClassifier.installGracePeriod` ago and never opened since.
    case neverOpened(installedOn: Date)
    /// Last opened at least `AppUsageClassifier.dormantAfter` ago.
    case dormant(lastUsed: Date)
    /// Installed only recently and not opened yet: too early to call it unused.
    case recentlyInstalled
    /// Running now, or opened recently.
    case active
    /// macOS has no usable record for this app.
    case unknown

    /// Installed but hardly used: the apps worth suggesting for removal.
    public var isIdle: Bool {
        switch self {
        case .neverOpened, .dormant: return true
        case .recentlyInstalled, .active, .unknown: return false
        }
    }
}

public enum AppUsageClassifier {
    /// An app that has not been opened is only called unused once it has been installed this long,
    /// so something downloaded yesterday is not flagged.
    public static let installGracePeriod: TimeInterval = 7 * 86_400
    /// An app not opened for this long counts as idle.
    public static let dormantAfter: TimeInterval = 90 * 86_400

    public static func status(for app: InstalledApp, now: Date = Date()) -> AppUsageStatus {
        if app.isRunning { return .active }
        if let lastUsed = app.lastUsedDate {
            return now.timeIntervalSince(lastUsed) >= dormantAfter ? .dormant(lastUsed: lastUsed) : .active
        }
        // Without an install date there is nothing to measure "never opened" against.
        guard let added = app.dateAdded else { return .unknown }
        return now.timeIntervalSince(added) >= installGracePeriod ? .neverOpened(installedOn: added) : .recentlyInstalled
    }

    /// Whether the usage dates can be trusted at all. When Spotlight is off for the disk, no app
    /// has a last-opened date, and every app would wrongly look never opened.
    public static func hasUsageRecords(_ apps: [InstalledApp]) -> Bool {
        apps.contains { $0.lastUsedDate != nil }
    }

    /// The status of every app, keyed by `InstalledApp.id`; all `.unknown` when the records
    /// cannot be trusted.
    public static func statuses(for apps: [InstalledApp], now: Date = Date()) -> [String: AppUsageStatus] {
        let trusted = hasUsageRecords(apps)
        var result: [String: AppUsageStatus] = [:]
        result.reserveCapacity(apps.count)
        for app in apps {
            result[app.id] = trusted ? status(for: app, now: now) : .unknown
        }
        return result
    }
}

public struct TrashedAppAlert: Identifiable, Sendable, Equatable {
    public let id: String
    public let appName: String
    public let bundleIdentifier: String?
    public let trashedAppPath: String
    public var leftovers: [AppLeftoverItem]
    public let detectedAt: Date

    public var totalLeftoverBytes: UInt64 {
        leftovers.reduce(0) { $0 &+ $1.sizeBytes }
    }

    public init(
        appName: String,
        bundleIdentifier: String?,
        trashedAppPath: String,
        leftovers: [AppLeftoverItem],
        detectedAt: Date = Date()
    ) {
        self.id = trashedAppPath
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.trashedAppPath = trashedAppPath
        self.leftovers = leftovers
        self.detectedAt = detectedAt
    }
}

public struct UninstallSummary: Sendable, Equatable {
    public let appName: String
    public let removedCount: Int
    public let freedBytes: UInt64
    public let failedPaths: [String]
    public let movedToTrash: Bool
    /// Items moved to the Trash, so they can be put back. Items the privileged helper removed
    /// are deleted outright and are not listed.
    public let trashedItems: [TrashedItem]

    public init(
        appName: String,
        removedCount: Int,
        freedBytes: UInt64,
        failedPaths: [String],
        movedToTrash: Bool,
        trashedItems: [TrashedItem] = []
    ) {
        self.appName = appName
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.failedPaths = failedPaths
        self.movedToTrash = movedToTrash
        self.trashedItems = trashedItems
    }
}
