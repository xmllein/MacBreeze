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

    public init(
        name: String,
        bundleIdentifier: String?,
        version: String?,
        bundlePath: String,
        bundleSizeBytes: UInt64,
        isRunning: Bool = false,
        lastModifiedDate: Date? = nil
    ) {
        self.id = bundlePath
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.bundlePath = bundlePath
        self.bundleSizeBytes = bundleSizeBytes
        self.isRunning = isRunning
        self.lastModifiedDate = lastModifiedDate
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
            lastModifiedDate: lastModifiedDate
        )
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
