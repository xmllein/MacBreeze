import CoreKit
import Darwin
import Foundation

/// Scans and safely manages macOS LaunchAgents & LaunchDaemons.
public struct StartupManager: Sendable {
    public let userAgentsDirectory: String
    public let systemAgentsDirectory: String
    public let systemDaemonsDirectory: String
    public let useLaunchctl: Bool

    public init(
        userAgentsDirectory: String? = nil,
        systemAgentsDirectory: String = "/Library/LaunchAgents",
        systemDaemonsDirectory: String = "/Library/LaunchDaemons",
        useLaunchctl: Bool = true
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.userAgentsDirectory = userAgentsDirectory ?? (home + "/Library/LaunchAgents")
        self.systemAgentsDirectory = systemAgentsDirectory
        self.systemDaemonsDirectory = systemDaemonsDirectory
        self.useLaunchctl = useLaunchctl
    }

    public func scanAll() -> [StartupItem] {
        let overrides = useLaunchctl ? loadLaunchctlDisabledOverrides() : [:]
        var items: [StartupItem] = []

        items.append(contentsOf: scanDirectory(userAgentsDirectory, scope: .userLaunchAgent, overrides: overrides))
        items.append(contentsOf: scanDirectory(systemAgentsDirectory, scope: .systemLaunchAgent, overrides: overrides))
        items.append(contentsOf: scanDirectory(systemDaemonsDirectory, scope: .systemLaunchDaemon, overrides: overrides))

        return items.sorted { lhs, rhs in
            if lhs.scope.isUserEditable != rhs.scope.isUserEditable {
                return lhs.scope.isUserEditable && !rhs.scope.isUserEditable
            }
            if lhs.isEnabled != rhs.isEnabled {
                return lhs.isEnabled && !rhs.isEnabled
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    /// Enables or disables a user-level LaunchAgent safely without deleting its plist.
    public func setEnabled(_ enabled: Bool, for item: StartupItem) throws -> StartupItem {
        guard item.isEditable else {
            throw NSError(
                domain: "StartupManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "系统级启动项需要管理员权限，暂支持在访达中查看")]
            )
        }
        guard PathSafetyGuard.isSafeUserPath(item.plistPath) else {
            throw NSError(
                domain: "StartupManager",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "安全拦截：路径不在用户目录内")]
            )
        }

        // 1. Update Disabled flag in plist cleanly
        let url = URL(fileURLWithPath: item.plistPath)
        let data = try Data(contentsOf: url)
        var format: PropertyListSerialization.PropertyListFormat = .xml
        guard var plist = try PropertyListSerialization.propertyList(
            from: data,
            options: .mutableContainersAndLeaves,
            format: &format
        ) as? [String: Any] else {
            throw NSError(
                domain: "StartupManager",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "无法解析启动项配置文件")]
            )
        }

        plist["Disabled"] = !enabled
        let updatedData = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try updatedData.write(to: url, options: .atomic)

        // 2. Sync launchd domain override state
        if useLaunchctl {
            let uid = getuid()
            let serviceTarget = "gui/\(uid)/\(item.label)"
            runLaunchctl(arguments: [enabled ? "enable" : "disable", serviceTarget])
            if !enabled {
                runLaunchctl(arguments: ["bootout", "gui/\(uid)", item.plistPath])
            }
        }

        var updated = item
        updated.isEnabled = enabled
        return updated
    }

    /// Moves a user-level LaunchAgent plist to Trash after unloading it from launchd.
    public func trashItem(_ item: StartupItem) throws {
        guard item.isEditable, PathSafetyGuard.isSafeUserPath(item.plistPath) else {
            throw NSError(
                domain: "StartupManager",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "仅允许移除用户级启动代理")]
            )
        }

        if useLaunchctl {
            let uid = getuid()
            runLaunchctl(arguments: ["bootout", "gui/\(uid)", item.plistPath])
        }

        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: item.plistPath), resultingItemURL: &resultingURL)
    }

    private func scanDirectory(
        _ directoryPath: String,
        scope: StartupScope,
        overrides: [String: Bool]
    ) -> [StartupItem] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: directoryPath) else {
            return []
        }

        var result: [StartupItem] = []
        for file in files where file.hasSuffix(".plist") {
            let fullPath = (directoryPath as NSString).appendingPathComponent(file)
            guard let data = fm.contents(atPath: fullPath),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
            else {
                continue
            }

            let label = (plist["Label"] as? String) ?? (file as NSString).deletingPathExtension
            let program = plist["Program"] as? String
            let programArgs = plist["ProgramArguments"] as? [String]
            let executablePath = program ?? programArgs?.first

            let runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
            let keepAlive: Bool
            if let boolVal = plist["KeepAlive"] as? Bool {
                keepAlive = boolVal
            } else if plist["KeepAlive"] is [String: Any] {
                keepAlive = true
            } else {
                keepAlive = false
            }

            let plistDisabled = (plist["Disabled"] as? Bool) ?? false
            let isDisabled: Bool
            if let overrideDisabled = overrides[label] {
                isDisabled = overrideDisabled
            } else {
                isDisabled = plistDisabled
            }

            let displayName = Self.deriveDisplayName(label: label, executablePath: executablePath)
            result.append(
                StartupItem(
                    label: label,
                    displayName: displayName,
                    plistPath: fullPath,
                    executablePath: executablePath,
                    scope: scope,
                    isEnabled: !isDisabled,
                    runAtLoad: runAtLoad,
                    keepAlive: keepAlive
                )
            )
        }

        return result
    }

    private static func deriveDisplayName(label: String, executablePath: String?) -> String {
        if let exe = executablePath {
            if let range = exe.range(of: ".app/") {
                let appBundle = String(exe[..<range.lowerBound])
                let appName = (appBundle as NSString).lastPathComponent
                if !appName.isEmpty {
                    return appName
                }
            }
            let last = (exe as NSString).lastPathComponent
            if !last.isEmpty && last != "sh" && last != "bash" && last != "zsh" && last != "osascript" {
                return last
            }
        }

        let parts = label.split(separator: ".").map(String.init)
        if parts.count >= 2 {
            return parts.dropFirst().joined(separator: " ")
        }
        return label
    }

    private func loadLaunchctlDisabledOverrides() -> [String: Bool] {
        let uid = getuid()
        let output = runLaunchctl(arguments: ["print-disabled", "gui/\(uid)"])
        var map: [String: Bool] = [:]
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\""), let arrow = trimmed.range(of: " => ") else { continue }
            let keyPart = trimmed[trimmed.index(after: trimmed.startIndex)..<arrow.lowerBound]
            let key = keyPart.hasSuffix("\"") ? String(keyPart.dropLast()) : String(keyPart)
            let valuePart = trimmed[arrow.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if valuePart == "disabled" || valuePart == "true" {
                map[key] = true
            } else if valuePart == "enabled" || valuePart == "false" {
                map[key] = false
            }
        }
        return map
    }

    @discardableResult
    private func runLaunchctl(arguments: [String]) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
