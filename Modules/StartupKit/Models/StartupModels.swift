import Foundation

public enum StartupScope: String, Sendable, CaseIterable, Hashable {
    case userLaunchAgent
    case systemLaunchAgent
    case systemLaunchDaemon

    public var displayName: String {
        switch self {
        case .userLaunchAgent: return String(localized: "用户启动代理")
        case .systemLaunchAgent: return String(localized: "全局启动代理")
        case .systemLaunchDaemon: return String(localized: "系统守护进程")
        }
    }

    public var isUserEditable: Bool {
        self == .userLaunchAgent
    }
}

public struct StartupItem: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let label: String
    public let displayName: String
    public let plistPath: String
    public let executablePath: String?
    public let scope: StartupScope
    public var isEnabled: Bool
    public let runAtLoad: Bool
    public let keepAlive: Bool

    public var isEditable: Bool {
        scope.isUserEditable
    }

    public init(
        label: String,
        displayName: String,
        plistPath: String,
        executablePath: String?,
        scope: StartupScope,
        isEnabled: Bool,
        runAtLoad: Bool,
        keepAlive: Bool
    ) {
        self.id = plistPath
        self.label = label
        self.displayName = displayName
        self.plistPath = plistPath
        self.executablePath = executablePath
        self.scope = scope
        self.isEnabled = isEnabled
        self.runAtLoad = runAtLoad
        self.keepAlive = keepAlive
    }
}
