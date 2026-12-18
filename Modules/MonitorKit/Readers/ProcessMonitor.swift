import AppKit
import Darwin
import Foundation

public struct ProcessMemoryEntry: Identifiable, Sendable, Equatable {
    public let id: String
    public let pid: pid_t
    public let name: String
    public let bundleIdentifier: String?
    public let appPath: String?
    public let memoryBytes: UInt64

    public init(
        id: String,
        pid: pid_t,
        name: String,
        bundleIdentifier: String?,
        appPath: String? = nil,
        memoryBytes: UInt64
    ) {
        self.id = id
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.appPath = appPath
        self.memoryBytes = memoryBytes
    }
}

/// Samples top memory-consuming user applications without retaining NSImage icons in background.
public struct ProcessMonitor: Sendable {
    public init() {}

    /// Aggregates resident memory by running user-facing GUI app (including its helper/renderer sub-processes)
    /// and excludes macOS system-level apps, background daemons, and CLI binaries.
    /// Call ONLY when the popover is visible to keep idle memory near zero.
    public func topMemoryProcesses(limit: Int = 50) -> [ProcessMemoryEntry] {
        // 1. Collect regular user-facing GUI applications from NSWorkspace
        struct AppDescriptor {
            let pid: pid_t
            let name: String
            let bundleID: String
            let bundlePath: String
        }

        let runningRegularApps = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && !app.isTerminated
        }

        func makeDescriptors(excludeSystemApps: Bool) -> (byPID: [pid_t: AppDescriptor], byBundlePath: [String: AppDescriptor]) {
            var byPID: [pid_t: AppDescriptor] = [:]
            var byBundlePath: [String: AppDescriptor] = [:]

            for app in runningRegularApps {
                guard let bundleURL = app.bundleURL else { continue }
                let path = bundleURL.path

                if excludeSystemApps && isSystemLevelApp(bundlePath: path, bundleID: app.bundleIdentifier) {
                    continue
                }

                let name = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
                let bundleID = app.bundleIdentifier ?? path
                let desc = AppDescriptor(
                    pid: app.processIdentifier,
                    name: name,
                    bundleID: bundleID,
                    bundlePath: path
                )
                byPID[app.processIdentifier] = desc
                byBundlePath[path] = desc
            }
            return (byPID, byBundlePath)
        }

        var (appByPID, appByBundlePath) = makeDescriptors(excludeSystemApps: true)
        // Fallback for headless/minimal environments where only system apps are open
        if appByPID.isEmpty {
            (appByPID, appByBundlePath) = makeDescriptors(excludeSystemApps: false)
        }

        guard !appByPID.isEmpty else { return [] }

        // 2. Enumerate all PIDs using libproc and roll helper/renderer memory into their parent .app bundle
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }

        var pids = [pid_t](repeating: 0, count: Int(estimatedCount) + 64)
        // proc_listallpids returns the number of PIDs written (not byte count).
        let pidCount = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard pidCount > 0 else { return [] }
        let actualCount = min(Int(pidCount), pids.count)

        var grouped: [String: (desc: AppDescriptor, bytes: UInt64)] = [:]
        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let bsdInfoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        // Build parent-PID map so helper/CLI/XPC child processes outside `.app/` still roll up to their parent app.
        var ppidByPID: [pid_t: pid_t] = [:]
        ppidByPID.reserveCapacity(actualCount)
        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var bsdInfo = proc_bsdinfo()
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdInfoSize) == bsdInfoSize {
                ppidByPID[pid] = pid_t(bsdInfo.pbi_ppid)
            }
        }

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }

            // Prefer ri_phys_footprint (matches Activity Monitor / Lemon), fallback to resident size.
            let mem = physicalFootprintBytes(for: pid, taskInfoSize: taskInfoSize)
            guard mem > 256 * 1024 else { continue }

            var matchedApp: AppDescriptor? = appByPID[pid]
            if matchedApp == nil {
                let pathLen = pathBuffer.withUnsafeMutableBufferPointer { buf -> Int32 in
                    proc_pidpath(pid, buf.baseAddress, UInt32(buf.count))
                }
                if pathLen > 0 {
                    let execPath = pathBuffer.withUnsafeBufferPointer { buf -> String in
                        String(cString: buf.baseAddress!)
                    }
                    if let outerAppPath = outermostAppBundlePath(from: execPath) {
                        matchedApp = appByBundlePath[outerAppPath]
                    }
                }
            }

            if matchedApp == nil {
                var current = ppidByPID[pid] ?? 0
                var hops = 0
                while current > 1, hops < 8 {
                    if let ancestorApp = appByPID[current] {
                        matchedApp = ancestorApp
                        break
                    }
                    guard let next = ppidByPID[current], next != current else { break }
                    current = next
                    hops += 1
                }
            }

            guard let app = matchedApp else { continue }

            if var existing = grouped[app.bundleID] {
                existing.bytes &+= mem
                grouped[app.bundleID] = existing
            } else {
                grouped[app.bundleID] = (app, mem)
            }
        }

        return grouped
            .map { key, val in
                ProcessMemoryEntry(
                    id: key,
                    pid: val.desc.pid,
                    name: val.desc.name,
                    bundleIdentifier: val.desc.bundleID,
                    appPath: val.desc.bundlePath,
                    memoryBytes: val.bytes
                )
            }
            .sorted { $0.memoryBytes > $1.memoryBytes }
            .prefix(limit)
            .map { $0 }
    }

    private func physicalFootprintBytes(for pid: pid_t, taskInfoSize: Int32) -> UInt64 {
        var rusage = rusage_info_v4()
        let rusageResult: Int32 = withUnsafeMutablePointer(to: &rusage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rusagePtr)
            }
        }
        if rusageResult == 0, rusage.ri_phys_footprint > 0 {
            return rusage.ri_phys_footprint
        }

        var taskInfo = proc_taskinfo()
        if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize) == taskInfoSize {
            return taskInfo.pti_resident_size
        }
        return 0
    }

    private func isSystemLevelApp(bundlePath: String, bundleID: String?) -> Bool {
        if bundlePath.hasPrefix("/System/Library/") || bundlePath.hasPrefix("/System/Applications/") {
            return true
        }
        if let bundleID {
            let coreSystemIDs: Set<String> = [
                "com.apple.finder",
                "com.apple.systempreferences",
                "com.apple.ActivityMonitor",
                "com.apple.dock",
                "com.apple.Spotlight",
                "com.apple.SystemUIServer",
                "com.apple.loginwindow",
                "com.apple.controlcenter",
                "com.apple.notificationcenterui",
                "com.apple.WindowManager",
                "com.apple.SecurityAgent",
                "com.apple.UserNotificationCenter",
                "com.apple.screencaptureui",
            ]
            if coreSystemIDs.contains(bundleID) {
                return true
            }
        }
        return false
    }

    /// Extracts the outermost `.app` bundle path from an executable path.
    /// Example: `/Applications/Google Chrome.app/Contents/Frameworks/.../Google Chrome Helper.app/...`
    /// -> `/Applications/Google Chrome.app`
    private func outermostAppBundlePath(from executablePath: String) -> String? {
        guard let range = executablePath.range(of: ".app/") else {
            return executablePath.hasSuffix(".app") ? executablePath : nil
        }
        return String(executablePath[..<range.upperBound].dropLast())
    }
}
